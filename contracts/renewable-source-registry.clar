;; Renewable Source Registry Contract
;; Verify and register solar, wind, and hydro energy production facilities

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u100))
(define-constant ERR-FACILITY-NOT-FOUND (err u101))
(define-constant ERR-FACILITY-ALREADY-EXISTS (err u102))
(define-constant ERR-INVALID-CAPACITY (err u103))
(define-constant ERR-INVALID-SOURCE-TYPE (err u104))
(define-constant ERR-FACILITY-NOT-ACTIVE (err u105))

;; Data Variables
(define-data-var facility-counter uint u0)
(define-data-var total-registered-capacity uint u0)

;; Data Maps
(define-map facilities 
    { facility-id: uint }
    {
        owner: principal,
        name: (string-ascii 100),
        location: (string-ascii 200),
        source-type: (string-ascii 20), ;; solar, wind, hydro
        capacity-kw: uint,
        installation-date: uint,
        verified: bool,
        active: bool,
        total-production: uint,
        verification-date: uint
    }
)

(define-map facility-owners
    { owner: principal }
    { facility-ids: (list 50 uint) }
)

(define-map production-records
    { facility-id: uint, record-id: uint }
    {
        production-kwh: uint,
        timestamp: uint,
        verified: bool,
        verifier: (optional principal)
    }
)

(define-map facility-production-counter
    { facility-id: uint }
    { counter: uint }
)

;; Authorization Functions
(define-private (is-contract-owner)
    (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-facility-owner (facility-id uint))
    (match (map-get? facilities { facility-id: facility-id })
        facility (is-eq tx-sender (get owner facility))
        false
    )
)

;; Read-only Functions
(define-read-only (get-facility (facility-id uint))
    (map-get? facilities { facility-id: facility-id })
)

(define-read-only (get-facilities-by-owner (owner principal))
    (default-to (list) (get facility-ids (map-get? facility-owners { owner: owner })))
)

(define-read-only (get-total-facilities)
    (var-get facility-counter)
)

(define-read-only (get-total-capacity)
    (var-get total-registered-capacity)
)

(define-read-only (get-production-record (facility-id uint) (record-id uint))
    (map-get? production-records { facility-id: facility-id, record-id: record-id })
)

(define-read-only (get-facility-production-count (facility-id uint))
    (default-to u0 (get counter (map-get? facility-production-counter { facility-id: facility-id })))
)

(define-read-only (is-valid-source-type (source-type (string-ascii 20)))
    (or (is-eq source-type "solar")
        (or (is-eq source-type "wind")
            (is-eq source-type "hydro")))
)

;; Public Functions
(define-public (register-facility 
    (name (string-ascii 100))
    (location (string-ascii 200))
    (source-type (string-ascii 20))
    (capacity-kw uint)
)
    (let (
        (facility-id (+ (var-get facility-counter) u1))
        (current-facilities (get-facilities-by-owner tx-sender))
    )
        (asserts! (> capacity-kw u0) ERR-INVALID-CAPACITY)
        (asserts! (is-valid-source-type source-type) ERR-INVALID-SOURCE-TYPE)
        (asserts! (is-none (index-of current-facilities facility-id)) ERR-FACILITY-ALREADY-EXISTS)
        
        ;; Register the facility
        (map-set facilities
            { facility-id: facility-id }
            {
                owner: tx-sender,
                name: name,
                location: location,
                source-type: source-type,
                capacity-kw: capacity-kw,
                installation-date: burn-block-height,
                verified: false,
                active: false,
                total-production: u0,
                verification-date: u0
            }
        )
        
        ;; Update owner's facility list
        (map-set facility-owners
            { owner: tx-sender }
            { facility-ids: (unwrap! (as-max-len? (append current-facilities facility-id) u50) ERR-FACILITY-ALREADY-EXISTS) }
        )
        
        ;; Initialize production counter
        (map-set facility-production-counter
            { facility-id: facility-id }
            { counter: u0 }
        )
        
        ;; Update counters
        (var-set facility-counter facility-id)
        (var-set total-registered-capacity (+ (var-get total-registered-capacity) capacity-kw))
        
        (ok facility-id)
    )
)

(define-public (verify-facility (facility-id uint))
    (begin
        (asserts! (is-contract-owner) ERR-UNAUTHORIZED)
        (match (map-get? facilities { facility-id: facility-id })
            facility
            (begin
                (map-set facilities
                    { facility-id: facility-id }
                    (merge facility {
                        verified: true,
                        active: true,
                        verification-date: burn-block-height
                    })
                )
                (ok true)
            )
            ERR-FACILITY-NOT-FOUND
        )
    )
)

(define-public (record-production (facility-id uint) (production-kwh uint))
    (let (
        (record-id (+ (get-facility-production-count facility-id) u1))
    )
        (asserts! (is-facility-owner facility-id) ERR-UNAUTHORIZED)
        (asserts! (> production-kwh u0) ERR-INVALID-CAPACITY)
        
        (match (map-get? facilities { facility-id: facility-id })
            facility
            (begin
                (asserts! (get active facility) ERR-FACILITY-NOT-ACTIVE)
                
                ;; Record production
                (map-set production-records
                    { facility-id: facility-id, record-id: record-id }
                    {
                        production-kwh: production-kwh,
                        timestamp: burn-block-height,
                        verified: false,
                        verifier: none
                    }
                )
                
                ;; Update facility total production
                (map-set facilities
                    { facility-id: facility-id }
                    (merge facility {
                        total-production: (+ (get total-production facility) production-kwh)
                    })
                )
                
                ;; Update production counter
                (map-set facility-production-counter
                    { facility-id: facility-id }
                    { counter: record-id }
                )
                
                (ok record-id)
            )
            ERR-FACILITY-NOT-FOUND
        )
    )
)

(define-public (verify-production (facility-id uint) (record-id uint))
    (begin
        (asserts! (is-contract-owner) ERR-UNAUTHORIZED)
        
        (match (map-get? production-records { facility-id: facility-id, record-id: record-id })
            record
            (begin
                (map-set production-records
                    { facility-id: facility-id, record-id: record-id }
                    (merge record {
                        verified: true,
                        verifier: (some tx-sender)
                    })
                )
                (ok true)
            )
            ERR-FACILITY-NOT-FOUND
        )
    )
)

(define-public (deactivate-facility (facility-id uint))
    (begin
        (asserts! (or (is-contract-owner) (is-facility-owner facility-id)) ERR-UNAUTHORIZED)
        
        (match (map-get? facilities { facility-id: facility-id })
            facility
            (begin
                (map-set facilities
                    { facility-id: facility-id }
                    (merge facility { active: false })
                )
                (ok true)
            )
            ERR-FACILITY-NOT-FOUND
        )
    )
)

;; title: renewable-source-registry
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
