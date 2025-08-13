;; SME Payment Dashboard Smart Contract
;; A comprehensive payment management system for Small and Medium Enterprises

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-unauthorized (err u102))
(define-constant err-insufficient-funds (err u103))
(define-constant err-invalid-amount (err u104))
(define-constant err-payment-already-processed (err u105))
(define-constant err-invalid-status (err u106))

;; Data Variables
(define-data-var contract-balance uint u0)
(define-data-var total-payments uint u0)
(define-data-var payment-counter uint u0)

;; Data Maps
(define-map sme-profiles
  { sme-id: uint }
  {
    name: (string-utf8 100),
    owner: principal,
    balance: uint,
    total-received: uint,
    total-sent: uint,
    status: (string-ascii 20),
    created-at: uint
  }
)

(define-map payments
  { payment-id: uint }
  {
    from-sme: uint,
    to-sme: uint,
    amount: uint,
    description: (string-utf8 200),
    status: (string-ascii 20),
    created-at: uint,
    processed-at: (optional uint),
    tx-hash: (optional (buff 32))
  }
)

(define-map invoices
  { invoice-id: uint }
  {
    sme-id: uint,
    amount: uint,
    description: (string-utf8 200),
    due-date: uint,
    status: (string-ascii 20),
    created-at: uint,
    paid-at: (optional uint)
  }
)

(define-map sme-counter
  { counter: (string-ascii 10) }
  { value: uint }
)

(define-map invoice-counter
  { counter: (string-ascii 10) }
  { value: uint }
)

;; Initialize counters
(map-set sme-counter { counter: "sme" } { value: u0 })
(map-set invoice-counter { counter: "invoice" } { value: u0 })

;; Private Functions
(define-private (get-next-sme-id)
  (let ((current-id (default-to u0 (get value (map-get? sme-counter { counter: "sme" })))))
    (map-set sme-counter { counter: "sme" } { value: (+ current-id u1) })
    (+ current-id u1)
  )
)

(define-private (get-next-invoice-id)
  (let ((current-id (default-to u0 (get value (map-get? invoice-counter { counter: "invoice" })))))
    (map-set invoice-counter { counter: "invoice" } { value: (+ current-id u1) })
    (+ current-id u1)
  )
)

(define-private (get-next-payment-id)
  (let ((current-id (var-get payment-counter)))
    (var-set payment-counter (+ current-id u1))
    (+ current-id u1)
  )
)

;; Public Functions

;; Register a new SME
(define-public (register-sme (name (string-utf8 100)))
  (let ((sme-id (get-next-sme-id)))
    (map-set sme-profiles
      { sme-id: sme-id }
      {
        name: name,
        owner: tx-sender,
        balance: u0,
        total-received: u0,
        total-sent: u0,
        status: "active",
        created-at: burn-block-height
      }
    )
    (ok sme-id)
  )
)

;; Get SME profile
(define-read-only (get-sme-profile (sme-id uint))
  (map-get? sme-profiles { sme-id: sme-id })
)

;; Update SME profile (only by owner)
(define-public (update-sme-profile (sme-id uint) (name (string-utf8 100)))
  (let ((sme-data (unwrap! (map-get? sme-profiles { sme-id: sme-id }) err-not-found)))
    (asserts! (is-eq tx-sender (get owner sme-data)) err-unauthorized)
    (map-set sme-profiles
      { sme-id: sme-id }
      (merge sme-data { name: name })
    )
    (ok true)
  )
)

;; Add funds to SME balance
(define-public (add-funds (sme-id uint) (amount uint))
  (let ((sme-data (unwrap! (map-get? sme-profiles { sme-id: sme-id }) err-not-found)))
    (asserts! (is-eq tx-sender (get owner sme-data)) err-unauthorized)
    (asserts! (> amount u0) err-invalid-amount)
    
    (map-set sme-profiles
      { sme-id: sme-id }
      (merge sme-data 
        { 
          balance: (+ (get balance sme-data) amount),
          total-received: (+ (get total-received sme-data) amount)
        }
      )
    )
    (var-set contract-balance (+ (var-get contract-balance) amount))
    (ok true)
  )
)

;; Create a payment
(define-public (create-payment (from-sme uint) (to-sme uint) (amount uint) (description (string-utf8 200)))
  (let (
    (payment-id (get-next-payment-id))
    (from-sme-data (unwrap! (map-get? sme-profiles { sme-id: from-sme }) err-not-found))
    (to-sme-data (unwrap! (map-get? sme-profiles { sme-id: to-sme }) err-not-found))
  )
    (asserts! (is-eq tx-sender (get owner from-sme-data)) err-unauthorized)
    (asserts! (>= (get balance from-sme-data) amount) err-insufficient-funds)
    (asserts! (> amount u0) err-invalid-amount)
    
    ;; Create payment record
    (map-set payments
      { payment-id: payment-id }
      {
        from-sme: from-sme,
        to-sme: to-sme,
        amount: amount,
        description: description,
        status: "pending",
        created-at: burn-block-height,
        processed-at: none,
        tx-hash: none
      }
    )
    
    (var-set total-payments (+ (var-get total-payments) u1))
    (ok payment-id)
  )
)

;; Process a payment
(define-public (process-payment (payment-id uint))
  (let ((payment-data (unwrap! (map-get? payments { payment-id: payment-id }) err-not-found)))
    (asserts! (is-eq (get status payment-data) "pending") err-payment-already-processed)
    
    (let (
      (from-sme-data (unwrap! (map-get? sme-profiles { sme-id: (get from-sme payment-data) }) err-not-found))
      (to-sme-data (unwrap! (map-get? sme-profiles { sme-id: (get to-sme payment-data) }) err-not-found))
      (amount (get amount payment-data))
    )
      (asserts! (>= (get balance from-sme-data) amount) err-insufficient-funds)
      
      ;; Update sender balance
      (map-set sme-profiles
        { sme-id: (get from-sme payment-data) }
        (merge from-sme-data 
          { 
            balance: (- (get balance from-sme-data) amount),
            total-sent: (+ (get total-sent from-sme-data) amount)
          }
        )
      )
      
      ;; Update receiver balance
      (map-set sme-profiles
        { sme-id: (get to-sme payment-data) }
        (merge to-sme-data 
          { 
            balance: (+ (get balance to-sme-data) amount),
            total-received: (+ (get total-received to-sme-data) amount)
          }
        )
      )
      
      ;; Update payment status
      (map-set payments
        { payment-id: payment-id }
        (merge payment-data 
          { 
            status: "completed",
            processed-at: (some burn-block-height)
          }
        )
      )
      
      (ok true)
    )
  )
)

;; Get payment details
(define-read-only (get-payment (payment-id uint))
  (map-get? payments { payment-id: payment-id })
)

;; Create an invoice
(define-public (create-invoice (sme-id uint) (amount uint) (description (string-utf8 200)) (due-date uint))
  (let (
    (invoice-id (get-next-invoice-id))
    (sme-data (unwrap! (map-get? sme-profiles { sme-id: sme-id }) err-not-found))
  )
    (asserts! (is-eq tx-sender (get owner sme-data)) err-unauthorized)
    (asserts! (> amount u0) err-invalid-amount)
    
    (map-set invoices
      { invoice-id: invoice-id }
      {
        sme-id: sme-id,
        amount: amount,
        description: description,
        due-date: due-date,
        status: "unpaid",
        created-at: burn-block-height,
        paid-at: none
      }
    )
    
    (ok invoice-id)
  )
)

;; Pay an invoice
(define-public (pay-invoice (invoice-id uint) (payer-sme-id uint))
  (let (
    (invoice-data (unwrap! (map-get? invoices { invoice-id: invoice-id }) err-not-found))
    (payer-data (unwrap! (map-get? sme-profiles { sme-id: payer-sme-id }) err-not-found))
    (payee-data (unwrap! (map-get? sme-profiles { sme-id: (get sme-id invoice-data) }) err-not-found))
  )
    (asserts! (is-eq tx-sender (get owner payer-data)) err-unauthorized)
    (asserts! (is-eq (get status invoice-data) "unpaid") err-payment-already-processed)
    (asserts! (>= (get balance payer-data) (get amount invoice-data)) err-insufficient-funds)
    
    ;; Update payer balance
    (map-set sme-profiles
      { sme-id: payer-sme-id }
      (merge payer-data 
        { 
          balance: (- (get balance payer-data) (get amount invoice-data)),
          total-sent: (+ (get total-sent payer-data) (get amount invoice-data))
        }
      )
    )
    
    ;; Update payee balance
    (map-set sme-profiles
      { sme-id: (get sme-id invoice-data) }
      (merge payee-data 
        { 
          balance: (+ (get balance payee-data) (get amount invoice-data)),
          total-received: (+ (get total-received payee-data) (get amount invoice-data))
        }
      )
    )
    
    ;; Update invoice status
    (map-set invoices
      { invoice-id: invoice-id }
      (merge invoice-data 
        { 
          status: "paid",
          paid-at: (some burn-block-height)
        }
      )
    )
    
    (ok true)
  )
)

;; Get invoice details
(define-read-only (get-invoice (invoice-id uint))
  (map-get? invoices { invoice-id: invoice-id })
)

;; Get contract statistics
(define-read-only (get-dashboard-stats)
  {
    total-smes: (default-to u0 (get value (map-get? sme-counter { counter: "sme" }))),
    total-payments: (var-get total-payments),
    total-invoices: (default-to u0 (get value (map-get? invoice-counter { counter: "invoice" }))),
    contract-balance: (var-get contract-balance)
  }
)

;; Emergency functions (owner only)
(define-public (emergency-pause-sme (sme-id uint))
  (let ((sme-data (unwrap! (map-get? sme-profiles { sme-id: sme-id }) err-not-found)))
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set sme-profiles
      { sme-id: sme-id }
      (merge sme-data 
        { 
          name: (get name sme-data),
          owner: (get owner sme-data),
          balance: (get balance sme-data),
          total-received: (get total-received sme-data),
          total-sent: (get total-sent sme-data),
          status: "paused",
          created-at: (get created-at sme-data)
        }
      )
    )
    (ok true)
  )
)

(define-public (emergency-unpause-sme (sme-id uint))
  (let ((sme-data (unwrap! (map-get? sme-profiles { sme-id: sme-id }) err-not-found)))
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    
    (map-set sme-profiles
      { sme-id: sme-id }
      (merge sme-data 
        { 
          name: (get name sme-data),
          owner: (get owner sme-data),
          balance: (get balance sme-data),
          total-received: (get total-received sme-data),
          total-sent: (get total-sent sme-data),
          status: "active",
          created-at: (get created-at sme-data)
        }
      )
    )
    (ok true)
  )
)