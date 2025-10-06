;; Grid Contribution Tracker Contract
;; Track renewable energy contributions to electrical grid with smart meter integration

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u400))
(define-constant ERR-FACILITY-NOT-FOUND (err u401))
(define-constant ERR-INVALID-CONTRIBUTION (err u402))
(define-constant ERR-METER-NOT-REGISTERED (err u403))
(define-constant ERR-INVALID-TIMESTAMP (err u404))
(define-constant ERR-DUPLICATE-READING (err u405))
(define-constant ERR-METER-ALREADY-EXISTS (err u406))

;; Data Variables
(define-data-var total-grid-contributions uint u0)
(define-data-var total-registered-meters uint u0)
(define-data-var reading-counter uint u0)

;; Data Maps
(define-map smart-meters
    { meter-id: (string-ascii 50) }
    {
        facility-id: uint,
        owner: principal,
        location: (string-ascii 200),
        installation-date: uint,
        last-reading-timestamp: uint,
        total-contributed-kwh: uint,
        active: bool,
        verified: bool
    }
)

(define-map grid-contributions
    { contribution-id: uint }
    {
        meter-id: (string-ascii 50),
        facility-id: uint,
        contributor: principal,
        energy-kwh: uint,
        timestamp: uint,
        grid-demand-at-time: uint,
        price-per-kwh: uint,
        contribution-value: uint,
        peak-hour: bool,
        verified: bool
    }
)

(define-map daily-contributions
    { date: uint, facility-id: uint }
    {
        total-kwh: uint,
        peak-hour-kwh: uint,
        off-peak-kwh: uint,
        contribution-count: uint
    }
)

(define-map meter-readings
    { meter-id: (string-ascii 50), reading-id: uint }
    {
        energy-reading: uint,
        timestamp: uint,
        voltage: uint,
        frequency: uint,
        power-factor: uint,
        recorded-by: principal
    }
)

(define-map facility-meters
    { facility-id: uint }
    { meter-ids: (list 10 (string-ascii 50)) }
)

;; Authorization Functions
(define-private (is-contract-owner)
    (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-meter-owner (meter-id (string-ascii 50)))
    (match (map-get? smart-meters { meter-id: meter-id })
        meter (is-eq tx-sender (get owner meter))
        false
    )
)

;; Read-only Functions
(define-read-only (get-smart-meter (meter-id (string-ascii 50)))
    (map-get? smart-meters { meter-id: meter-id })
)

(define-read-only (get-grid-contribution (contribution-id uint))
    (map-get? grid-contributions { contribution-id: contribution-id })
)

(define-read-only (get-daily-contributions (date uint) (facility-id uint))
    (map-get? daily-contributions { date: date, facility-id: facility-id })
)

(define-read-only (get-meter-reading (meter-id (string-ascii 50)) (reading-id uint))
    (map-get? meter-readings { meter-id: meter-id, reading-id: reading-id })
)

(define-read-only (get-facility-meters (facility-id uint))
    (default-to (list) (get meter-ids (map-get? facility-meters { facility-id: facility-id })))
)

(define-read-only (get-total-grid-contributions)
    (var-get total-grid-contributions)
)

(define-read-only (get-total-registered-meters)
    (var-get total-registered-meters)
)

(define-read-only (calculate-contribution-value (energy-kwh uint) (price-per-kwh uint) (peak-hour bool))
    (let (
        (base-value (* energy-kwh price-per-kwh))
        (multiplier (if peak-hour u150 u100)) ;; 50% premium for peak hours
    )
        (/ (* base-value multiplier) u100)
    )
)

(define-read-only (is-peak-hour (timestamp uint))
    ;; Simple peak hour calculation (blocks 1000-2000 and 4000-5000 in a cycle)
    (let (
        (hour-block (mod timestamp u6000)) ;; 6000 blocks per day cycle
    )
        (or (and (>= hour-block u1000) (<= hour-block u2000))
            (and (>= hour-block u4000) (<= hour-block u5000)))
    )
)

;; Public Functions
(define-public (register-smart-meter
    (meter-id (string-ascii 50))
    (facility-id uint)
    (location (string-ascii 200))
)
    (let (
        (facility-meter-list (get-facility-meters facility-id))
    )
        (asserts! (is-none (map-get? smart-meters { meter-id: meter-id })) ERR-METER-ALREADY-EXISTS)
        
        ;; Register the smart meter
        (map-set smart-meters
            { meter-id: meter-id }
            {
                facility-id: facility-id,
                owner: tx-sender,
                location: location,
                installation-date: burn-block-height,
                last-reading-timestamp: u0,
                total-contributed-kwh: u0,
                active: false,
                verified: false
            }
        )
        
        ;; Update facility's meter list
        (map-set facility-meters
            { facility-id: facility-id }
            { meter-ids: (unwrap! (as-max-len? (append facility-meter-list meter-id) u10) ERR-METER-ALREADY-EXISTS) }
        )
        
        ;; Update counter
        (var-set total-registered-meters (+ (var-get total-registered-meters) u1))
        
        (ok true)
    )
)

(define-public (verify-smart-meter (meter-id (string-ascii 50)))
    (begin
        (asserts! (is-contract-owner) ERR-UNAUTHORIZED)
        
        (match (map-get? smart-meters { meter-id: meter-id })
            meter
            (begin
                (map-set smart-meters
                    { meter-id: meter-id }
                    (merge meter {
                        verified: true,
                        active: true
                    })
                )
                (ok true)
            )
            ERR-METER-NOT-REGISTERED
        )
    )
)

(define-public (record-grid-contribution
    (meter-id (string-ascii 50))
    (energy-kwh uint)
    (grid-demand uint)
    (price-per-kwh uint)
)
    (let (
        (contribution-id (+ (var-get reading-counter) u1))
        (current-timestamp burn-block-height)
        (peak-hour (is-peak-hour current-timestamp))
        (contribution-value (calculate-contribution-value energy-kwh price-per-kwh peak-hour))
    )
        (asserts! (> energy-kwh u0) ERR-INVALID-CONTRIBUTION)
        (asserts! (> price-per-kwh u0) ERR-INVALID-CONTRIBUTION)
        
        (match (map-get? smart-meters { meter-id: meter-id })
            meter
            (begin
                (asserts! (get active meter) ERR-METER-NOT-REGISTERED)
                (asserts! (get verified meter) ERR-METER-NOT-REGISTERED)
                (asserts! (or (is-contract-owner) (is-meter-owner meter-id)) ERR-UNAUTHORIZED)
                
                ;; Record the contribution
                (map-set grid-contributions
                    { contribution-id: contribution-id }
                    {
                        meter-id: meter-id,
                        facility-id: (get facility-id meter),
                        contributor: (get owner meter),
                        energy-kwh: energy-kwh,
                        timestamp: current-timestamp,
                        grid-demand-at-time: grid-demand,
                        price-per-kwh: price-per-kwh,
                        contribution-value: contribution-value,
                        peak-hour: peak-hour,
                        verified: false
                    }
                )
                
                ;; Update meter totals
                (map-set smart-meters
                    { meter-id: meter-id }
                    (merge meter {
                        last-reading-timestamp: current-timestamp,
                        total-contributed-kwh: (+ (get total-contributed-kwh meter) energy-kwh)
                    })
                )
                
                ;; Update daily contributions
                (let (
                    (current-date (/ current-timestamp u6000)) ;; Daily blocks
                    (existing-daily (default-to 
                        { total-kwh: u0, peak-hour-kwh: u0, off-peak-kwh: u0, contribution-count: u0 }
                        (map-get? daily-contributions { date: current-date, facility-id: (get facility-id meter) })))
                )
                    (map-set daily-contributions
                        { date: current-date, facility-id: (get facility-id meter) }
                        {
                            total-kwh: (+ (get total-kwh existing-daily) energy-kwh),
                            peak-hour-kwh: (if peak-hour 
                                              (+ (get peak-hour-kwh existing-daily) energy-kwh)
                                              (get peak-hour-kwh existing-daily)),
                            off-peak-kwh: (if (not peak-hour)
                                             (+ (get off-peak-kwh existing-daily) energy-kwh)
                                             (get off-peak-kwh existing-daily)),
                            contribution-count: (+ (get contribution-count existing-daily) u1)
                        }
                    )
                )
                
                ;; Update global counters
                (var-set reading-counter contribution-id)
                (var-set total-grid-contributions (+ (var-get total-grid-contributions) energy-kwh))
                
                (ok contribution-id)
            )
            ERR-METER-NOT-REGISTERED
        )
    )
)

(define-public (record-meter-reading
    (meter-id (string-ascii 50))
    (energy-reading uint)
    (voltage uint)
    (frequency uint)
    (power-factor uint)
)
    (let (
        (reading-id (+ (var-get reading-counter) u1))
    )
        (asserts! (or (is-contract-owner) (is-meter-owner meter-id)) ERR-UNAUTHORIZED)
        (asserts! (> energy-reading u0) ERR-INVALID-CONTRIBUTION)
        
        (match (map-get? smart-meters { meter-id: meter-id })
            meter
            (begin
                (asserts! (get active meter) ERR-METER-NOT-REGISTERED)
                
                ;; Record the meter reading
                (map-set meter-readings
                    { meter-id: meter-id, reading-id: reading-id }
                    {
                        energy-reading: energy-reading,
                        timestamp: burn-block-height,
                        voltage: voltage,
                        frequency: frequency,
                        power-factor: power-factor,
                        recorded-by: tx-sender
                    }
                )
                
                (var-set reading-counter reading-id)
                (ok reading-id)
            )
            ERR-METER-NOT-REGISTERED
        )
    )
)

(define-public (verify-contribution (contribution-id uint))
    (begin
        (asserts! (is-contract-owner) ERR-UNAUTHORIZED)
        
        (match (map-get? grid-contributions { contribution-id: contribution-id })
            contribution
            (begin
                (map-set grid-contributions
                    { contribution-id: contribution-id }
                    (merge contribution { verified: true })
                )
                (ok true)
            )
            ERR-FACILITY-NOT-FOUND
        )
    )
)

(define-public (deactivate-meter (meter-id (string-ascii 50)))
    (begin
        (asserts! (or (is-contract-owner) (is-meter-owner meter-id)) ERR-UNAUTHORIZED)
        
        (match (map-get? smart-meters { meter-id: meter-id })
            meter
            (begin
                (map-set smart-meters
                    { meter-id: meter-id }
                    (merge meter { active: false })
                )
                (ok true)
            )
            ERR-METER-NOT-REGISTERED
        )
    )
)

(define-public (batch-record-contributions
    (contributions (list 20 { meter-id: (string-ascii 50), energy-kwh: uint, grid-demand: uint, price-per-kwh: uint }))
)
    (let (
        (results (map record-single-contribution contributions))
    )
        (ok results)
    )
)

;; Private helper function
(define-private (record-single-contribution (contribution { meter-id: (string-ascii 50), energy-kwh: uint, grid-demand: uint, price-per-kwh: uint }))
    (record-grid-contribution
        (get meter-id contribution)
        (get energy-kwh contribution)
        (get grid-demand contribution)
        (get price-per-kwh contribution)
    )
)

;; title: grid-contribution-tracker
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
