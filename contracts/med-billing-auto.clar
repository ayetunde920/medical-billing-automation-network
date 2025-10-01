;; Medical Billing Automation Network Smart Contract
;; Automates medical coding, insurance claims, and payment processing
;; Built for healthcare providers to reduce administrative overhead

;; ===== CONSTANTS =====

(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u401))
(define-constant ERR-NOT-FOUND (err u404))
(define-constant ERR-INVALID-AMOUNT (err u400))
(define-constant ERR-CLAIM-EXISTS (err u409))
(define-constant ERR-PROVIDER-NOT-REGISTERED (err u403))
(define-constant ERR-INVALID-STATUS (err u406))

;; Processing fees (in basis points: 50 = 0.5%)
(define-constant PROCESSING-FEE-RATE u50)
(define-constant MIN-CLAIM-AMOUNT u1000) ;; $10.00 minimum
(define-constant MAX-CLAIM-AMOUNT u10000000) ;; $100,000 maximum

;; ===== DATA VARIABLES =====

(define-data-var contract-active bool true)
(define-data-var total-providers uint u0)
(define-data-var total-procedures uint u0)
(define-data-var total-claims uint u0)
(define-data-var total-revenue uint u0)
(define-data-var next-procedure-id uint u1)
(define-data-var next-claim-id uint u1)

;; ===== DATA MAPS =====

;; Healthcare Provider Registry
(define-map providers
  { provider-id: principal }
  {
    name: (string-ascii 100),
    license-number: (string-ascii 50),
    registration-date: uint,
    active: bool,
    total-procedures: uint,
    total-claims: uint
  }
)

;; Medical Procedures Database
(define-map procedures
  { procedure-id: uint }
  {
    provider-id: principal,
    patient-id: (string-ascii 50),
    procedure-code: (string-ascii 20),
    diagnosis-code: (string-ascii 20),
    description: (string-ascii 200),
    amount: uint,
    timestamp: uint,
    coded: bool
  }
)

;; Insurance Claims Management
(define-map claims
  { claim-id: uint }
  {
    procedure-id: uint,
    provider-id: principal,
    insurance-provider: (string-ascii 50),
    claim-amount: uint,
    processing-fee: uint,
    status: (string-ascii 20),
    submission-date: uint,
    approval-date: (optional uint),
    denial-reason: (optional (string-ascii 200))
  }
)

;; Payment Processing Records
(define-map payments
  { payment-id: uint }
  {
    claim-id: uint,
    provider-id: principal,
    amount-paid: uint,
    payment-date: uint,
    transaction-hash: (string-ascii 64)
  }
)

;; Provider Statistics
(define-map provider-stats
  { provider-id: principal }
  {
    total-billed: uint,
    total-paid: uint,
    claims-approved: uint,
    claims-denied: uint,
    average-processing-time: uint
  }
)

;; ===== PRIVATE FUNCTIONS =====

;; Calculate processing fee
(define-private (calculate-fee (amount uint))
  (/ (* amount PROCESSING-FEE-RATE) u10000)
)

;; Validate claim amount
(define-private (is-valid-amount (amount uint))
  (and (>= amount MIN-CLAIM-AMOUNT)
       (<= amount MAX-CLAIM-AMOUNT))
)

;; Update provider statistics
(define-private (update-provider-stats (provider-id principal) (amount uint) (approved bool))
  (let (
    (current-stats (default-to
      { total-billed: u0, total-paid: u0, claims-approved: u0, claims-denied: u0, average-processing-time: u0 }
      (map-get? provider-stats { provider-id: provider-id })))
  )
    (map-set provider-stats
      { provider-id: provider-id }
      {
        total-billed: (+ (get total-billed current-stats) amount),
        total-paid: (if approved (+ (get total-paid current-stats) amount) (get total-paid current-stats)),
        claims-approved: (if approved (+ (get claims-approved current-stats) u1) (get claims-approved current-stats)),
        claims-denied: (if approved (get claims-denied current-stats) (+ (get claims-denied current-stats) u1)),
        average-processing-time: (get average-processing-time current-stats)
      }
    )
  )
)

;; ===== PUBLIC FUNCTIONS =====

;; Register Healthcare Provider
(define-public (register-provider (name (string-ascii 100)) (license-number (string-ascii 50)))
  (let (
    (provider-id tx-sender)
  )
    (asserts! (var-get contract-active) ERR-UNAUTHORIZED)
    (asserts! (is-none (map-get? providers { provider-id: provider-id })) (err u409))
    
    (map-set providers
      { provider-id: provider-id }
      {
        name: name,
        license-number: license-number,
        registration-date: block-height,
        active: true,
        total-procedures: u0,
        total-claims: u0
      }
    )
    
    (var-set total-providers (+ (var-get total-providers) u1))
    (ok provider-id)
  )
)

;; Submit Medical Procedure for Coding
(define-public (submit-procedure
  (patient-id (string-ascii 50))
  (procedure-code (string-ascii 20))
  (diagnosis-code (string-ascii 20))
  (description (string-ascii 200))
  (amount uint)
)
  (let (
    (provider-id tx-sender)
    (procedure-id (var-get next-procedure-id))
  )
    (asserts! (var-get contract-active) ERR-UNAUTHORIZED)
    (asserts! (is-some (map-get? providers { provider-id: provider-id })) ERR-PROVIDER-NOT-REGISTERED)
    (asserts! (is-valid-amount amount) ERR-INVALID-AMOUNT)
    
    (map-set procedures
      { procedure-id: procedure-id }
      {
        provider-id: provider-id,
        patient-id: patient-id,
        procedure-code: procedure-code,
        diagnosis-code: diagnosis-code,
        description: description,
        amount: amount,
        timestamp: block-height,
        coded: true
      }
    )
    
    ;; Update provider stats
    (match (map-get? providers { provider-id: provider-id })
      provider-data
      (map-set providers
        { provider-id: provider-id }
        (merge provider-data { total-procedures: (+ (get total-procedures provider-data) u1) })
      )
      false
    )
    
    (var-set next-procedure-id (+ procedure-id u1))
    (var-set total-procedures (+ (var-get total-procedures) u1))
    (ok procedure-id)
  )
)

;; Create Insurance Claim
(define-public (create-claim
  (procedure-id uint)
  (insurance-provider (string-ascii 50))
)
  (let (
    (provider-id tx-sender)
    (claim-id (var-get next-claim-id))
    (procedure-data (unwrap! (map-get? procedures { procedure-id: procedure-id }) ERR-NOT-FOUND))
    (claim-amount (get amount procedure-data))
    (processing-fee (calculate-fee claim-amount))
  )
    (asserts! (var-get contract-active) ERR-UNAUTHORIZED)
    (asserts! (is-eq provider-id (get provider-id procedure-data)) ERR-UNAUTHORIZED)
    (asserts! (is-none (map-get? claims { claim-id: claim-id })) ERR-CLAIM-EXISTS)
    
    (map-set claims
      { claim-id: claim-id }
      {
        procedure-id: procedure-id,
        provider-id: provider-id,
        insurance-provider: insurance-provider,
        claim-amount: claim-amount,
        processing-fee: processing-fee,
        status: "submitted",
        submission-date: block-height,
        approval-date: none,
        denial-reason: none
      }
    )
    
    ;; Update provider claims count
    (match (map-get? providers { provider-id: provider-id })
      provider-data
      (map-set providers
        { provider-id: provider-id }
        (merge provider-data { total-claims: (+ (get total-claims provider-data) u1) })
      )
      false
    )
    
    (var-set next-claim-id (+ claim-id u1))
    (var-set total-claims (+ (var-get total-claims) u1))
    (ok claim-id)
  )
)

;; Update Claim Status (Admin Only)
(define-public (update-claim-status
  (claim-id uint)
  (new-status (string-ascii 20))
  (denial-reason (optional (string-ascii 200)))
)
  (let (
    (claim-data (unwrap! (map-get? claims { claim-id: claim-id }) ERR-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    
    (map-set claims
      { claim-id: claim-id }
      (merge claim-data
        {
          status: new-status,
          approval-date: (if (is-eq new-status "approved") (some block-height) none),
          denial-reason: denial-reason
        }
      )
    )
    
    ;; Update provider statistics
    (update-provider-stats
      (get provider-id claim-data)
      (get claim-amount claim-data)
      (is-eq new-status "approved")
    )
    
    (ok true)
  )
)

;; Process Payment (Admin Only)
(define-public (process-payment
  (claim-id uint)
  (transaction-hash (string-ascii 64))
)
  (let (
    (claim-data (unwrap! (map-get? claims { claim-id: claim-id }) ERR-NOT-FOUND))
    (payment-amount (- (get claim-amount claim-data) (get processing-fee claim-data)))
  )
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (asserts! (is-eq (get status claim-data) "approved") ERR-INVALID-STATUS)
    
    (map-set payments
      { payment-id: claim-id }
      {
        claim-id: claim-id,
        provider-id: (get provider-id claim-data),
        amount-paid: payment-amount,
        payment-date: block-height,
        transaction-hash: transaction-hash
      }
    )
    
    (var-set total-revenue (+ (var-get total-revenue) (get processing-fee claim-data)))
    (ok payment-amount)
  )
)

;; ===== READ-ONLY FUNCTIONS =====

;; Get Provider Information
(define-read-only (get-provider-info (provider-id principal))
  (map-get? providers { provider-id: provider-id })
)

;; Get Procedure Details
(define-read-only (get-procedure (procedure-id uint))
  (map-get? procedures { procedure-id: procedure-id })
)

;; Get Claim Status
(define-read-only (get-claim-status (claim-id uint))
  (map-get? claims { claim-id: claim-id })
)

;; Get Payment Information
(define-read-only (get-payment-info (payment-id uint))
  (map-get? payments { payment-id: payment-id })
)

;; Get Provider Statistics
(define-read-only (get-provider-stats (provider-id principal))
  (map-get? provider-stats { provider-id: provider-id })
)

;; Calculate Processing Fee
(define-read-only (calculate-processing-fee (amount uint))
  (calculate-fee amount)
)

;; Get Contract Statistics
(define-read-only (get-contract-stats)
  {
    total-providers: (var-get total-providers),
    total-procedures: (var-get total-procedures),
    total-claims: (var-get total-claims),
    total-revenue: (var-get total-revenue),
    contract-active: (var-get contract-active)
  }
)

;; Get Provider Procedures Count
(define-read-only (get-provider-procedures-count (provider-id principal))
  (match (map-get? providers { provider-id: provider-id })
    provider-data (get total-procedures provider-data)
    u0
  )
)

;; Verify Provider Registration
(define-read-only (is-provider-registered (provider-id principal))
  (match (map-get? providers { provider-id: provider-id })
    provider-data (get active provider-data)
    false
  )
)

;; Get Claim History for Provider
(define-read-only (get-provider-claims (provider-id principal))
  (let (
    (provider-data (map-get? providers { provider-id: provider-id }))
  )
    (match provider-data
      data (get total-claims data)
      u0
    )
  )
)

;; ===== ADMIN FUNCTIONS =====

;; Emergency Stop (Admin Only)
(define-public (emergency-stop)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (var-set contract-active false)
    (ok true)
  )
)

;; Resume Contract (Admin Only)
(define-public (resume-contract)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (var-set contract-active true)
    (ok true)
  )
)
