;; Green Producer Rewards Contract
;; Token rewards for consistent renewable energy production and grid stability

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u500))
(define-constant ERR-INSUFFICIENT-BALANCE (err u501))
(define-constant ERR-INVALID-AMOUNT (err u502))
(define-constant ERR-PRODUCER-NOT-FOUND (err u503))
(define-constant ERR-REWARD-ALREADY-CLAIMED (err u504))
(define-constant ERR-INVALID-PERIOD (err u505))
(define-constant ERR-TRANSFER-FAILED (err u506))

;; Token Constants
(define-constant TOKEN-NAME "GreenReward")
(define-constant TOKEN-SYMBOL "GRW")
(define-constant TOKEN-DECIMALS u6)
(define-constant TOKEN-SUPPLY u1000000000000) ;; 1 million tokens with 6 decimals

;; Reward Constants
(define-constant BASE-REWARD-PER-KWH u100) ;; Base reward per kWh
(define-constant CONSISTENCY-BONUS-MULTIPLIER u150) ;; 50% bonus for consistency
(define-constant GRID-STABILITY-BONUS u200) ;; Extra reward for grid stability

;; Data Variables
(define-data-var total-supply uint TOKEN-SUPPLY)
(define-data-var reward-pool uint (* TOKEN-SUPPLY u8)) ;; 80% of supply for rewards
(define-data-var total-rewards-distributed uint u0)
(define-data-var reward-period-counter uint u0)

;; Data Maps
(define-map token-balances
    { owner: principal }
    { balance: uint }
)

(define-map producer-profiles
    { producer: principal }
    {
        facility-ids: (list 10 uint),
        total-production-kwh: uint,
        total-rewards-earned: uint,
        consistency-score: uint, ;; 0-100 scale
        registration-date: uint,
        last-reward-claim: uint,
        active: bool
    }
)

(define-map reward-periods
    { period-id: uint }
    {
        start-block: uint,
        end-block: uint,
        total-production: uint,
        total-rewards: uint,
        participants: uint,
        active: bool
    }
)

(define-map producer-period-rewards
    { producer: principal, period-id: uint }
    {
        production-kwh: uint,
        base-reward: uint,
        consistency-bonus: uint,
        grid-stability-bonus: uint,
        total-reward: uint,
        claimed: bool
    }
)

(define-map grid-stability-contributions
    { producer: principal, contribution-id: uint }
    {
        timestamp: uint,
        stability-value: uint,
        reward-multiplier: uint
    }
)

;; Authorization Functions
(define-private (is-contract-owner)
    (is-eq tx-sender CONTRACT-OWNER)
)

;; Helper Functions
(define-private (min (a uint) (b uint))
    (if (<= a b) a b)
)

;; Token Functions
(define-read-only (get-token-balance (owner principal))
    (default-to u0 (get balance (map-get? token-balances { owner: owner })))
)

(define-read-only (get-total-supply)
    (var-get total-supply)
)

(define-private (mint-tokens (recipient principal) (amount uint))
    (let (
        (current-balance (get-token-balance recipient))
        (new-balance (+ current-balance amount))
    )
        (map-set token-balances
            { owner: recipient }
            { balance: new-balance }
        )
        (var-set total-supply (+ (var-get total-supply) amount))
        (ok true)
    )
)

(define-public (transfer-tokens (recipient principal) (amount uint))
    (let (
        (sender-balance (get-token-balance tx-sender))
        (recipient-balance (get-token-balance recipient))
    )
        (asserts! (>= sender-balance amount) ERR-INSUFFICIENT-BALANCE)
        (asserts! (> amount u0) ERR-INVALID-AMOUNT)
        
        (map-set token-balances
            { owner: tx-sender }
            { balance: (- sender-balance amount) }
        )
        (map-set token-balances
            { owner: recipient }
            { balance: (+ recipient-balance amount) }
        )
        
        (ok true)
    )
)

;; Read-only Functions
(define-read-only (get-producer-profile (producer principal))
    (map-get? producer-profiles { producer: producer })
)

(define-read-only (get-reward-period (period-id uint))
    (map-get? reward-periods { period-id: period-id })
)

(define-read-only (get-producer-period-reward (producer principal) (period-id uint))
    (map-get? producer-period-rewards { producer: producer, period-id: period-id })
)

(define-read-only (get-total-rewards-distributed)
    (var-get total-rewards-distributed)
)

(define-read-only (get-reward-pool-balance)
    (var-get reward-pool)
)

(define-read-only (calculate-production-reward (production-kwh uint) (consistency-score uint) (stability-bonus bool))
    (let (
        (base-reward (* production-kwh BASE-REWARD-PER-KWH))
        (consistency-bonus (if (>= consistency-score u80)
                              (/ (* base-reward CONSISTENCY-BONUS-MULTIPLIER) u100)
                              base-reward))
        (final-reward (if stability-bonus
                         (+ consistency-bonus GRID-STABILITY-BONUS)
                         consistency-bonus))
    )
        final-reward
    )
)

(define-read-only (calculate-consistency-score (producer principal))
    ;; Simplified consistency calculation based on production history
    (match (map-get? producer-profiles { producer: producer })
        profile
        (let (
            (blocks-since-registration (- burn-block-height (get registration-date profile)))
            (expected-claims (/ blocks-since-registration u1000)) ;; Expected claims per 1000 blocks
            (actual-claims (if (> (get last-reward-claim profile) u0) u1 u0))
        )
            (if (> expected-claims u0)
                (min u100 (* (/ actual-claims expected-claims) u100))
                u50) ;; Default score for new producers
        )
        u0
    )
)

;; Public Functions
(define-public (register-producer (facility-ids (list 10 uint)))
    (begin
        (asserts! (is-none (map-get? producer-profiles { producer: tx-sender })) ERR-PRODUCER-NOT-FOUND)
        
        (map-set producer-profiles
            { producer: tx-sender }
            {
                facility-ids: facility-ids,
                total-production-kwh: u0,
                total-rewards-earned: u0,
                consistency-score: u50, ;; Starting score
                registration-date: burn-block-height,
                last-reward-claim: u0,
                active: true
            }
        )
        
        ;; Give initial token balance
        (mint-tokens tx-sender u1000000) ;; 1 token with 6 decimals
        
        (ok true)
    )
)

(define-public (start-reward-period (duration-blocks uint))
    (let (
        (period-id (+ (var-get reward-period-counter) u1))
        (start-block burn-block-height)
        (end-block (+ burn-block-height duration-blocks))
    )
        (asserts! (is-contract-owner) ERR-UNAUTHORIZED)
        (asserts! (> duration-blocks u0) ERR-INVALID-PERIOD)
        
        (map-set reward-periods
            { period-id: period-id }
            {
                start-block: start-block,
                end-block: end-block,
                total-production: u0,
                total-rewards: u0,
                participants: u0,
                active: true
            }
        )
        
        (var-set reward-period-counter period-id)
        (ok period-id)
    )
)

(define-public (record-production-for-rewards
    (period-id uint)
    (production-kwh uint)
    (grid-stability-contribution bool)
)
    (let (
        (producer-profile (unwrap! (map-get? producer-profiles { producer: tx-sender }) ERR-PRODUCER-NOT-FOUND))
        (reward-period (unwrap! (map-get? reward-periods { period-id: period-id }) ERR-INVALID-PERIOD))
        (consistency-score (calculate-consistency-score tx-sender))
        (total-reward (calculate-production-reward production-kwh consistency-score grid-stability-contribution))
        (base-reward (* production-kwh BASE-REWARD-PER-KWH))
        (consistency-bonus (- total-reward base-reward (if grid-stability-contribution GRID-STABILITY-BONUS u0)))
        (stability-bonus (if grid-stability-contribution GRID-STABILITY-BONUS u0))
    )
        (asserts! (get active producer-profile) ERR-PRODUCER-NOT-FOUND)
        (asserts! (get active reward-period) ERR-INVALID-PERIOD)
        (asserts! (>= burn-block-height (get start-block reward-period)) ERR-INVALID-PERIOD)
        (asserts! (<= burn-block-height (get end-block reward-period)) ERR-INVALID-PERIOD)
        (asserts! (> production-kwh u0) ERR-INVALID-AMOUNT)
        
        ;; Record the production and reward for this period
        (map-set producer-period-rewards
            { producer: tx-sender, period-id: period-id }
            {
                production-kwh: production-kwh,
                base-reward: base-reward,
                consistency-bonus: consistency-bonus,
                grid-stability-bonus: stability-bonus,
                total-reward: total-reward,
                claimed: false
            }
        )
        
        ;; Update producer profile
        (map-set producer-profiles
            { producer: tx-sender }
            (merge producer-profile {
                total-production-kwh: (+ (get total-production-kwh producer-profile) production-kwh),
                consistency-score: consistency-score
            })
        )
        
        ;; Update reward period statistics
        (map-set reward-periods
            { period-id: period-id }
            (merge reward-period {
                total-production: (+ (get total-production reward-period) production-kwh),
                total-rewards: (+ (get total-rewards reward-period) total-reward)
            })
        )
        
        (ok total-reward)
    )
)

(define-public (claim-period-rewards (period-id uint))
    (let (
        (producer-reward (unwrap! (map-get? producer-period-rewards { producer: tx-sender, period-id: period-id }) ERR-PRODUCER-NOT-FOUND))
        (reward-period (unwrap! (map-get? reward-periods { period-id: period-id }) ERR-INVALID-PERIOD))
        (producer-profile (unwrap! (map-get? producer-profiles { producer: tx-sender }) ERR-PRODUCER-NOT-FOUND))
        (reward-amount (get total-reward producer-reward))
    )
        (asserts! (not (get claimed producer-reward)) ERR-REWARD-ALREADY-CLAIMED)
        (asserts! (> burn-block-height (get end-block reward-period)) ERR-INVALID-PERIOD)
        (asserts! (>= (var-get reward-pool) reward-amount) ERR-INSUFFICIENT-BALANCE)
        
        ;; Mark reward as claimed
        (map-set producer-period-rewards
            { producer: tx-sender, period-id: period-id }
            (merge producer-reward { claimed: true })
        )
        
        ;; Transfer tokens from reward pool
        (mint-tokens tx-sender reward-amount)
        (var-set reward-pool (- (var-get reward-pool) reward-amount))
        (var-set total-rewards-distributed (+ (var-get total-rewards-distributed) reward-amount))
        
        ;; Update producer profile
        (map-set producer-profiles
            { producer: tx-sender }
            (merge producer-profile {
                total-rewards-earned: (+ (get total-rewards-earned producer-profile) reward-amount),
                last-reward-claim: burn-block-height
            })
        )
        
        (ok reward-amount)
    )
)

(define-public (update-consistency-score (producer principal) (new-score uint))
    (begin
        (asserts! (is-contract-owner) ERR-UNAUTHORIZED)
        (asserts! (<= new-score u100) ERR-INVALID-AMOUNT)
        
        (match (map-get? producer-profiles { producer: producer })
            profile
            (begin
                (map-set producer-profiles
                    { producer: producer }
                    (merge profile { consistency-score: new-score })
                )
                (ok true)
            )
            ERR-PRODUCER-NOT-FOUND
        )
    )
)

(define-public (end-reward-period (period-id uint))
    (begin
        (asserts! (is-contract-owner) ERR-UNAUTHORIZED)
        
        (match (map-get? reward-periods { period-id: period-id })
            period
            (begin
                (asserts! (get active period) ERR-INVALID-PERIOD)
                
                (map-set reward-periods
                    { period-id: period-id }
                    (merge period { active: false })
                )
                
                (ok true)
            )
            ERR-INVALID-PERIOD
        )
    )
)

(define-public (deactivate-producer (producer principal))
    (begin
        (asserts! (or (is-contract-owner) (is-eq tx-sender producer)) ERR-UNAUTHORIZED)
        
        (match (map-get? producer-profiles { producer: producer })
            profile
            (begin
                (map-set producer-profiles
                    { producer: producer }
                    (merge profile { active: false })
                )
                (ok true)
            )
            ERR-PRODUCER-NOT-FOUND
        )
    )
)

(define-public (emergency-withdraw-rewards (amount uint))
    (begin
        (asserts! (is-contract-owner) ERR-UNAUTHORIZED)
        (asserts! (<= amount (var-get reward-pool)) ERR-INSUFFICIENT-BALANCE)
        
        (mint-tokens CONTRACT-OWNER amount)
        (var-set reward-pool (- (var-get reward-pool) amount))
        
        (ok amount)
    )
)

;; title: green-producer-rewards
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
