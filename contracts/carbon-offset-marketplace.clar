;; Carbon Offset Marketplace Contract
;; Trade carbon credits with verified environmental impact measurements

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u300))
(define-constant ERR-CREDIT-NOT-FOUND (err u301))
(define-constant ERR-LISTING-NOT-FOUND (err u302))
(define-constant ERR-INSUFFICIENT-CREDITS (err u303))
(define-constant ERR-INVALID-PRICE (err u304))
(define-constant ERR-SELF-PURCHASE (err u305))
(define-constant ERR-LISTING-INACTIVE (err u306))
(define-constant ERR-INVALID-AMOUNT (err u307))

;; Data Variables
(define-data-var credit-counter uint u0)
(define-data-var listing-counter uint u0)
(define-data-var total-credits-issued uint u0)
(define-data-var total-credits-traded uint u0)

;; Data Maps
(define-map carbon-credits
    { credit-id: uint }
    {
        issuer: principal,
        owner: principal,
        co2-offset-tons: uint,
        verification-standard: (string-ascii 50),
        project-type: (string-ascii 100),
        issue-date: uint,
        expiry-date: uint,
        active: bool,
        metadata: (string-ascii 500)
    }
)

(define-map credit-ownership
    { owner: principal }
    { credit-balances: (list 100 { credit-id: uint, amount: uint }) }
)

(define-map marketplace-listings
    { listing-id: uint }
    {
        seller: principal,
        credit-id: uint,
        amount: uint,
        price-per-ton: uint,
        total-price: uint,
        listed-date: uint,
        active: bool,
        reserved: bool
    }
)

(define-map completed-trades
    { trade-id: uint }
    {
        seller: principal,
        buyer: principal,
        credit-id: uint,
        amount: uint,
        price-per-ton: uint,
        total-price: uint,
        trade-date: uint
    }
)

(define-data-var trade-counter uint u0)

;; Authorization Functions
(define-private (is-contract-owner)
    (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-credit-owner (credit-id uint) (amount uint))
    (let (
        (balances (get-credit-balances tx-sender))
        (balance (get-balance-for-credit balances credit-id))
    )
        (>= balance amount)
    )
)

;; Helper Functions
(define-private (get-balance-for-credit (balances (list 100 { credit-id: uint, amount: uint })) (target-credit uint))
    (fold check-balance balances u0)
)

(define-private (check-balance (balance { credit-id: uint, amount: uint }) (accumulator uint))
    (if (is-eq (get credit-id balance) (var-get credit-counter))
        (+ accumulator (get amount balance))
        accumulator
    )
)

;; Read-only Functions
(define-read-only (get-carbon-credit (credit-id uint))
    (map-get? carbon-credits { credit-id: credit-id })
)

(define-read-only (get-credit-balances (owner principal))
    (default-to (list) (get credit-balances (map-get? credit-ownership { owner: owner })))
)

(define-read-only (get-marketplace-listing (listing-id uint))
    (map-get? marketplace-listings { listing-id: listing-id })
)

(define-read-only (get-completed-trade (trade-id uint))
    (map-get? completed-trades { trade-id: trade-id })
)

(define-read-only (get-total-credits)
    (var-get credit-counter)
)

(define-read-only (get-total-listings)
    (var-get listing-counter)
)

(define-read-only (get-total-trades)
    (var-get trade-counter)
)

(define-read-only (calculate-trading-fee (trade-amount uint))
    ;; 1% trading fee
    (/ trade-amount u100)
)

;; Public Functions
(define-public (issue-carbon-credit
    (co2-offset-tons uint)
    (verification-standard (string-ascii 50))
    (project-type (string-ascii 100))
    (validity-years uint)
    (metadata (string-ascii 500))
)
    (let (
        (credit-id (+ (var-get credit-counter) u1))
        (current-balances (get-credit-balances tx-sender))
        (expiry-date (+ burn-block-height (* validity-years u52560))) ;; Approx blocks per year
    )
        (asserts! (> co2-offset-tons u0) ERR-INVALID-AMOUNT)
        (asserts! (> validity-years u0) ERR-INVALID-AMOUNT)
        
        ;; Create the carbon credit
        (map-set carbon-credits
            { credit-id: credit-id }
            {
                issuer: tx-sender,
                owner: tx-sender,
                co2-offset-tons: co2-offset-tons,
                verification-standard: verification-standard,
                project-type: project-type,
                issue-date: burn-block-height,
                expiry-date: expiry-date,
                active: true,
                metadata: metadata
            }
        )
        
        ;; Update owner's balance
        (map-set credit-ownership
            { owner: tx-sender }
            { credit-balances: (unwrap! (as-max-len? 
                (append current-balances { credit-id: credit-id, amount: co2-offset-tons })
                u100) ERR-INSUFFICIENT-CREDITS) }
        )
        
        ;; Update counters
        (var-set credit-counter credit-id)
        (var-set total-credits-issued (+ (var-get total-credits-issued) co2-offset-tons))
        
        (ok credit-id)
    )
)

(define-public (list-credits-for-sale
    (credit-id uint)
    (amount uint)
    (price-per-ton uint)
)
    (let (
        (listing-id (+ (var-get listing-counter) u1))
        (total-price (* amount price-per-ton))
    )
        (asserts! (> amount u0) ERR-INVALID-AMOUNT)
        (asserts! (> price-per-ton u0) ERR-INVALID-PRICE)
        (asserts! (is-credit-owner credit-id amount) ERR-INSUFFICIENT-CREDITS)
        
        (match (map-get? carbon-credits { credit-id: credit-id })
            credit
            (begin
                (asserts! (get active credit) ERR-CREDIT-NOT-FOUND)
                
                ;; Create marketplace listing
                (map-set marketplace-listings
                    { listing-id: listing-id }
                    {
                        seller: tx-sender,
                        credit-id: credit-id,
                        amount: amount,
                        price-per-ton: price-per-ton,
                        total-price: total-price,
                        listed-date: burn-block-height,
                        active: true,
                        reserved: false
                    }
                )
                
                ;; Update counter
                (var-set listing-counter listing-id)
                
                (ok listing-id)
            )
            ERR-CREDIT-NOT-FOUND
        )
    )
)

(define-public (purchase-credits (listing-id uint) (amount uint))
    (match (map-get? marketplace-listings { listing-id: listing-id })
        listing
        (let (
            (trade-id (+ (var-get trade-counter) u1))
            (total-cost (* amount (get price-per-ton listing)))
            (trading-fee (calculate-trading-fee total-cost))
            (seller-balances (get-credit-balances (get seller listing)))
            (buyer-balances (get-credit-balances tx-sender))
        )
            (asserts! (get active listing) ERR-LISTING-INACTIVE)
            (asserts! (not (get reserved listing)) ERR-LISTING-INACTIVE)
            (asserts! (not (is-eq tx-sender (get seller listing))) ERR-SELF-PURCHASE)
            (asserts! (<= amount (get amount listing)) ERR-INSUFFICIENT-CREDITS)
            (asserts! (> amount u0) ERR-INVALID-AMOUNT)
            
            ;; Record the trade
            (map-set completed-trades
                { trade-id: trade-id }
                {
                    seller: (get seller listing),
                    buyer: tx-sender,
                    credit-id: (get credit-id listing),
                    amount: amount,
                    price-per-ton: (get price-per-ton listing),
                    total-price: total-cost,
                    trade-date: burn-block-height
                }
            )
            
            ;; Update credit ownership
            (map-set carbon-credits
                { credit-id: (get credit-id listing) }
                (merge (unwrap-panic (map-get? carbon-credits { credit-id: (get credit-id listing) }))
                       { owner: tx-sender })
            )
            
            ;; Update listing (reduce amount or deactivate)
            (if (is-eq amount (get amount listing))
                ;; Complete sale - deactivate listing
                (map-set marketplace-listings
                    { listing-id: listing-id }
                    (merge listing { active: false })
                )
                ;; Partial sale - update amount
                (map-set marketplace-listings
                    { listing-id: listing-id }
                    (merge listing { 
                        amount: (- (get amount listing) amount),
                        total-price: (* (- (get amount listing) amount) (get price-per-ton listing))
                    })
                )
            )
            
            ;; Update counters
            (var-set trade-counter trade-id)
            (var-set total-credits-traded (+ (var-get total-credits-traded) amount))
            
            (ok trade-id)
        )
        ERR-LISTING-NOT-FOUND
    )
)

(define-public (cancel-listing (listing-id uint))
    (match (map-get? marketplace-listings { listing-id: listing-id })
        listing
        (begin
            (asserts! (is-eq tx-sender (get seller listing)) ERR-UNAUTHORIZED)
            (asserts! (get active listing) ERR-LISTING-INACTIVE)
            
            (map-set marketplace-listings
                { listing-id: listing-id }
                (merge listing { active: false })
            )
            
            (ok true)
        )
        ERR-LISTING-NOT-FOUND
    )
)

(define-public (retire-credits (credit-id uint) (amount uint))
    (begin
        (asserts! (is-credit-owner credit-id amount) ERR-INSUFFICIENT-CREDITS)
        
        (match (map-get? carbon-credits { credit-id: credit-id })
            credit
            (begin
                (asserts! (get active credit) ERR-CREDIT-NOT-FOUND)
                
                ;; For simplicity, we'll mark the entire credit as inactive
                ;; In a full implementation, we'd track partial retirement
                (map-set carbon-credits
                    { credit-id: credit-id }
                    (merge credit { active: false })
                )
                
                (ok true)
            )
            ERR-CREDIT-NOT-FOUND
        )
    )
)

(define-public (verify-credit-authenticity (credit-id uint))
    (begin
        (asserts! (is-contract-owner) ERR-UNAUTHORIZED)
        
        (match (map-get? carbon-credits { credit-id: credit-id })
            credit
            (begin
                ;; In a real implementation, this would involve complex verification logic
                ;; For now, we'll just confirm the credit exists and is active
                (ok (and (get active credit) (< burn-block-height (get expiry-date credit))))
            )
            ERR-CREDIT-NOT-FOUND
        )
    )
)

;; title: carbon-offset-marketplace
;; version:
;; summary:
;; description:

;; traits
;;

;; token definitions
;;

;; constants
;;

;; data vars
;;

;; data maps
;;

;; public functions
;;

;; read only functions
;;

;; private functions
;;
