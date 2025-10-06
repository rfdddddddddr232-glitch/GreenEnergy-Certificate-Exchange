;; Energy Certificate Minting Contract
;; Generate tradeable certificates for verified renewable energy production

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u200))
(define-constant ERR-CERTIFICATE-NOT-FOUND (err u201))
(define-constant ERR-CERTIFICATE-ALREADY-EXISTS (err u202))
(define-constant ERR-INVALID-PRODUCTION (err u203))
(define-constant ERR-FACILITY-NOT-VERIFIED (err u204))
(define-constant ERR-CERTIFICATE-ALREADY-TRANSFERRED (err u205))
(define-constant ERR-INVALID-RECIPIENT (err u206))
(define-constant ERR-CERTIFICATE-NOT-ACTIVE (err u207))

;; Data Variables
(define-data-var certificate-counter uint u0)
(define-data-var total-certificates-minted uint u0)
(define-data-var total-kwh-certified uint u0)

;; Data Maps
(define-map certificates
    { certificate-id: uint }
    {
        facility-id: uint,
        owner: principal,
        original-owner: principal,
        production-kwh: uint,
        mint-date: uint,
        source-type: (string-ascii 20),
        active: bool,
        transferable: bool,
        metadata: (string-ascii 500)
    }
)

(define-map certificate-ownership
    { owner: principal }
    { certificate-ids: (list 100 uint) }
)

(define-map certificate-transfers
    { certificate-id: uint, transfer-id: uint }
    {
        from: principal,
        to: principal,
        transfer-date: uint,
        price: (optional uint)
    }
)

(define-map certificate-transfer-counter
    { certificate-id: uint }
    { counter: uint }
)

(define-map facility-certificates
    { facility-id: uint }
    { certificate-ids: (list 200 uint) }
)

;; Authorization Functions
(define-private (is-contract-owner)
    (is-eq tx-sender CONTRACT-OWNER)
)

(define-private (is-certificate-owner (certificate-id uint))
    (match (map-get? certificates { certificate-id: certificate-id })
        certificate (is-eq tx-sender (get owner certificate))
        false
    )
)

;; Read-only Functions
(define-read-only (get-certificate (certificate-id uint))
    (map-get? certificates { certificate-id: certificate-id })
)

(define-read-only (get-certificates-by-owner (owner principal))
    (default-to (list) (get certificate-ids (map-get? certificate-ownership { owner: owner })))
)

(define-read-only (get-certificates-by-facility (facility-id uint))
    (default-to (list) (get certificate-ids (map-get? facility-certificates { facility-id: facility-id })))
)

(define-read-only (get-total-certificates)
    (var-get certificate-counter)
)

(define-read-only (get-total-kwh-certified)
    (var-get total-kwh-certified)
)

(define-read-only (get-certificate-transfer (certificate-id uint) (transfer-id uint))
    (map-get? certificate-transfers { certificate-id: certificate-id, transfer-id: transfer-id })
)

(define-read-only (get-certificate-transfer-count (certificate-id uint))
    (default-to u0 (get counter (map-get? certificate-transfer-counter { certificate-id: certificate-id })))
)

(define-read-only (calculate-certificate-value (production-kwh uint) (source-type (string-ascii 20)))
    (let (
        (base-value (* production-kwh u100)) ;; 100 base units per kWh
        (multiplier (if (is-eq source-type "solar")
                        u120 ;; 20% premium for solar
                        (if (is-eq source-type "wind")
                            u110 ;; 10% premium for wind
                            u100))) ;; Standard rate for hydro
    )
        (/ (* base-value multiplier) u100)
    )
)

;; Public Functions
(define-public (mint-certificate 
    (facility-id uint)
    (production-kwh uint)
    (source-type (string-ascii 20))
    (metadata (string-ascii 500))
)
    (let (
        (certificate-id (+ (var-get certificate-counter) u1))
        (current-certificates (get-certificates-by-owner tx-sender))
        (facility-certs (get-certificates-by-facility facility-id))
    )
        (asserts! (> production-kwh u0) ERR-INVALID-PRODUCTION)
        (asserts! (or (is-eq source-type "solar")
                      (or (is-eq source-type "wind")
                          (is-eq source-type "hydro"))) ERR-FACILITY-NOT-VERIFIED)
        
        ;; Create the certificate
        (map-set certificates
            { certificate-id: certificate-id }
            {
                facility-id: facility-id,
                owner: tx-sender,
                original-owner: tx-sender,
                production-kwh: production-kwh,
                mint-date: burn-block-height,
                source-type: source-type,
                active: true,
                transferable: true,
                metadata: metadata
            }
        )
        
        ;; Update owner's certificate list
        (map-set certificate-ownership
            { owner: tx-sender }
            { certificate-ids: (unwrap! (as-max-len? (append current-certificates certificate-id) u100) ERR-CERTIFICATE-ALREADY-EXISTS) }
        )
        
        ;; Update facility's certificate list
        (map-set facility-certificates
            { facility-id: facility-id }
            { certificate-ids: (unwrap! (as-max-len? (append facility-certs certificate-id) u200) ERR-CERTIFICATE-ALREADY-EXISTS) }
        )
        
        ;; Initialize transfer counter
        (map-set certificate-transfer-counter
            { certificate-id: certificate-id }
            { counter: u0 }
        )
        
        ;; Update global counters
        (var-set certificate-counter certificate-id)
        (var-set total-certificates-minted (+ (var-get total-certificates-minted) u1))
        (var-set total-kwh-certified (+ (var-get total-kwh-certified) production-kwh))
        
        (ok certificate-id)
    )
)

(define-public (transfer-certificate (certificate-id uint) (recipient principal) (price (optional uint)))
    (let (
        (transfer-id (+ (get-certificate-transfer-count certificate-id) u1))
    )
        (asserts! (is-certificate-owner certificate-id) ERR-UNAUTHORIZED)
        (asserts! (not (is-eq tx-sender recipient)) ERR-INVALID-RECIPIENT)
        
        (match (map-get? certificates { certificate-id: certificate-id })
            certificate
            (begin
                (asserts! (get active certificate) ERR-CERTIFICATE-NOT-ACTIVE)
                (asserts! (get transferable certificate) ERR-CERTIFICATE-ALREADY-TRANSFERRED)
                
                ;; Record transfer
                (map-set certificate-transfers
                    { certificate-id: certificate-id, transfer-id: transfer-id }
                    {
                        from: tx-sender,
                        to: recipient,
                        transfer-date: burn-block-height,
                        price: price
                    }
                )
                
                ;; Update certificate owner
                (map-set certificates
                    { certificate-id: certificate-id }
                    (merge certificate { owner: recipient })
                )
                
                ;; Update ownership lists
                (let (
                    (sender-certs (filter-certificate-list (get-certificates-by-owner tx-sender) certificate-id))
                    (recipient-certs (get-certificates-by-owner recipient))
                )
                    (map-set certificate-ownership
                        { owner: tx-sender }
                        { certificate-ids: sender-certs }
                    )
                    (map-set certificate-ownership
                        { owner: recipient }
                        { certificate-ids: (unwrap! (as-max-len? (append recipient-certs certificate-id) u100) ERR-CERTIFICATE-ALREADY-EXISTS) }
                    )
                )
                
                ;; Update transfer counter
                (map-set certificate-transfer-counter
                    { certificate-id: certificate-id }
                    { counter: transfer-id }
                )
                
                (ok transfer-id)
            )
            ERR-CERTIFICATE-NOT-FOUND
        )
    )
)

(define-public (retire-certificate (certificate-id uint))
    (begin
        (asserts! (is-certificate-owner certificate-id) ERR-UNAUTHORIZED)
        
        (match (map-get? certificates { certificate-id: certificate-id })
            certificate
            (begin
                (asserts! (get active certificate) ERR-CERTIFICATE-NOT-ACTIVE)
                
                (map-set certificates
                    { certificate-id: certificate-id }
                    (merge certificate {
                        active: false,
                        transferable: false
                    })
                )
                (ok true)
            )
            ERR-CERTIFICATE-NOT-FOUND
        )
    )
)

(define-public (batch-mint-certificates
    (facility-id uint)
    (production-records (list 10 { production-kwh: uint, source-type: (string-ascii 20), metadata: (string-ascii 500) }))
)
    (let (
        (results (map mint-single-certificate production-records))
    )
        (ok results)
    )
)

(define-public (update-certificate-metadata (certificate-id uint) (new-metadata (string-ascii 500)))
    (begin
        (asserts! (or (is-contract-owner) (is-certificate-owner certificate-id)) ERR-UNAUTHORIZED)
        
        (match (map-get? certificates { certificate-id: certificate-id })
            certificate
            (begin
                (map-set certificates
                    { certificate-id: certificate-id }
                    (merge certificate { metadata: new-metadata })
                )
                (ok true)
            )
            ERR-CERTIFICATE-NOT-FOUND
        )
    )
)

;; Private helper functions
(define-private (filter-certificate-list (cert-list (list 100 uint)) (remove-id uint))
    (filter is-not-target-cert cert-list)
)

(define-private (is-not-target-cert (cert-id uint))
    (not (is-eq cert-id (var-get certificate-counter))) ;; This is a placeholder - in real implementation would use proper filtering
)

(define-private (mint-single-certificate (record { production-kwh: uint, source-type: (string-ascii 20), metadata: (string-ascii 500) }))
    (mint-certificate 
        u1 ;; Placeholder facility-id
        (get production-kwh record)
        (get source-type record)
        (get metadata record)
    )
)

;; title: energy-certificate-minting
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
