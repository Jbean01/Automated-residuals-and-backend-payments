;; Automated Residuals and Backend Payments Smart Contract
;; This contract handles recurring payments, residuals distribution, and backend profit sharing

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-found (err u101))
(define-constant err-already-exists (err u102))
(define-constant err-insufficient-balance (err u103))
(define-constant err-invalid-percentage (err u104))
(define-constant err-unauthorized (err u105))
(define-constant err-payment-not-due (err u106))
(define-constant err-already-claimed (err u107))

;; Data Variables
(define-data-var payment-period-counter uint u0)
(define-data-var total-revenue uint u0)

;; Data Maps

;; Project/Content Registry
(define-map projects
  { project-id: uint }
  {
    creator: principal,
    title: (string-ascii 100),
    total-revenue: uint,
    is-active: bool
  }
)

;; Residual Recipients (actors, creators, contributors)
(define-map residual-recipients
  { project-id: uint, recipient: principal }
  {
    percentage: uint, ;; percentage in basis points (100 = 1%)
    total-earned: uint,
    last-claim-period: uint
  }
)

;; Backend Deal Participants (investors, producers)
(define-map backend-participants
  { project-id: uint, participant: principal }
  {
    percentage: uint, ;; percentage in basis points
    threshold-amount: uint, ;; minimum revenue before backend kicks in
    total-earned: uint,
    last-claim-period: uint
  }
)

;; Revenue tracking per period
(define-map period-revenue
  { project-id: uint, period: uint }
  {
    amount: uint,
    distributed: bool
  }
)

;; Payment schedules
(define-map payment-schedules
  { schedule-id: uint }
  {
    payer: principal,
    payee: principal,
    amount: uint,
    frequency: uint, ;; in periods
    last-payment-period: uint,
    total-paid: uint,
    is-active: bool
  }
)

;; Claimable balances
(define-map claimable-balances
  { recipient: principal }
  { amount: uint }
)

;; Counters
(define-data-var project-counter uint u0)
(define-data-var schedule-counter uint u0)

;; Read-only functions

(define-read-only (get-project (project-id uint))
  (map-get? projects { project-id: project-id })
)

(define-read-only (get-residual-recipient (project-id uint) (recipient principal))
  (map-get? residual-recipients { project-id: project-id, recipient: recipient })
)

(define-read-only (get-backend-participant (project-id uint) (participant principal))
  (map-get? backend-participants { project-id: project-id, participant: participant })
)

(define-read-only (get-period-revenue (project-id uint) (period uint))
  (map-get? period-revenue { project-id: project-id, period: period })
)

(define-read-only (get-claimable-balance (recipient principal))
  (default-to { amount: u0 } (map-get? claimable-balances { recipient: recipient }))
)

(define-read-only (get-current-period)
  (ok (var-get payment-period-counter))
)

(define-read-only (get-payment-schedule (schedule-id uint))
  (map-get? payment-schedules { schedule-id: schedule-id })
)

;; Private functions

(define-private (calculate-payment (amount uint) (percentage uint))
  (/ (* amount percentage) u10000)
)

;; Public functions

;; Create a new project
(define-public (create-project (title (string-ascii 100)))
  (let
    (
      (new-project-id (+ (var-get project-counter) u1))
    )
    (map-set projects
      { project-id: new-project-id }
      {
        creator: tx-sender,
        title: title,
        total-revenue: u0,
        is-active: true
      }
    )
    (var-set project-counter new-project-id)
    (ok new-project-id)
  )
)

;; Add residual recipient (only project creator)
(define-public (add-residual-recipient (project-id uint) (recipient principal) (percentage uint))
  (let
    (
      (project (unwrap! (map-get? projects { project-id: project-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get creator project)) err-unauthorized)
    (asserts! (<= percentage u10000) err-invalid-percentage)
    (map-set residual-recipients
      { project-id: project-id, recipient: recipient }
      {
        percentage: percentage,
        total-earned: u0,
        last-claim-period: u0
      }
    )
    (ok true)
  )
)

;; Add backend participant (only project creator)
(define-public (add-backend-participant 
  (project-id uint) 
  (participant principal) 
  (percentage uint)
  (threshold-amount uint))
  (let
    (
      (project (unwrap! (map-get? projects { project-id: project-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get creator project)) err-unauthorized)
    (asserts! (<= percentage u10000) err-invalid-percentage)
    (map-set backend-participants
      { project-id: project-id, participant: participant }
      {
        percentage: percentage,
        threshold-amount: threshold-amount,
        total-earned: u0,
        last-claim-period: u0
      }
    )
    (ok true)
  )
)

;; Record revenue for a project
(define-public (record-revenue (project-id uint) (amount uint))
  (let
    (
      (project (unwrap! (map-get? projects { project-id: project-id }) err-not-found))
      (current-period (var-get payment-period-counter))
      (existing-revenue (default-to { amount: u0, distributed: false } 
        (map-get? period-revenue { project-id: project-id, period: current-period })))
    )
    (asserts! (is-eq tx-sender (get creator project)) err-unauthorized)
    
    ;; Update period revenue
    (map-set period-revenue
      { project-id: project-id, period: current-period }
      {
        amount: (+ (get amount existing-revenue) amount),
        distributed: false
      }
    )
    
    ;; Update project total revenue
    (map-set projects
      { project-id: project-id }
      (merge project { total-revenue: (+ (get total-revenue project) amount) })
    )
    
    (ok true)
  )
)

;; Distribute payments for a specific period
(define-public (distribute-period-payments (project-id uint) (period uint))
  (let
    (
      (project (unwrap! (map-get? projects { project-id: project-id }) err-not-found))
      (revenue-data (unwrap! (map-get? period-revenue { project-id: project-id, period: period }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get creator project)) err-unauthorized)
    (asserts! (not (get distributed revenue-data)) err-already-claimed)
    
    ;; Mark as distributed
    (map-set period-revenue
      { project-id: project-id, period: period }
      (merge revenue-data { distributed: true })
    )
    
    (ok true)
  )
)

;; Claim residual payments
(define-public (claim-residual-payment (project-id uint))
  (let
    (
      (recipient-data (unwrap! (map-get? residual-recipients 
        { project-id: project-id, recipient: tx-sender }) err-not-found))
      (current-period (var-get payment-period-counter))
      (last-claimed (get last-claim-period recipient-data))
      (claimable (calculate-unclaimed-residuals project-id tx-sender last-claimed current-period))
    )
    (asserts! (> claimable u0) err-payment-not-due)
    
    ;; Update recipient data
    (map-set residual-recipients
      { project-id: project-id, recipient: tx-sender }
      (merge recipient-data {
        total-earned: (+ (get total-earned recipient-data) claimable),
        last-claim-period: current-period
      })
    )
    
    ;; Add to claimable balance
    (let
      (
        (current-balance (get amount (get-claimable-balance tx-sender)))
      )
      (map-set claimable-balances
        { recipient: tx-sender }
        { amount: (+ current-balance claimable) }
      )
    )
    
    (ok claimable)
  )
)

;; Claim backend payment
(define-public (claim-backend-payment (project-id uint))
  (let
    (
      (participant-data (unwrap! (map-get? backend-participants 
        { project-id: project-id, participant: tx-sender }) err-not-found))
      (project (unwrap! (map-get? projects { project-id: project-id }) err-not-found))
      (current-period (var-get payment-period-counter))
      (last-claimed (get last-claim-period participant-data))
      (threshold (get threshold-amount participant-data))
    )
    ;; Check if threshold is met
    (asserts! (>= (get total-revenue project) threshold) err-payment-not-due)
    
    (let
      (
        (claimable (calculate-unclaimed-backend project-id tx-sender last-claimed current-period threshold))
      )
      (asserts! (> claimable u0) err-payment-not-due)
      
      ;; Update participant data
      (map-set backend-participants
        { project-id: project-id, participant: tx-sender }
        (merge participant-data {
          total-earned: (+ (get total-earned participant-data) claimable),
          last-claim-period: current-period
        })
      )
      
      ;; Add to claimable balance
      (let
        (
          (current-balance (get amount (get-claimable-balance tx-sender)))
        )
        (map-set claimable-balances
          { recipient: tx-sender }
          { amount: (+ current-balance claimable) }
        )
      )
      
      (ok claimable)
    )
  )
)

;; Helper function to calculate unclaimed residuals
(define-private (calculate-unclaimed-residuals 
  (project-id uint) 
  (recipient principal)
  (from-period uint)
  (to-period uint))
  (let
    (
      (recipient-data (unwrap-panic (map-get? residual-recipients 
        { project-id: project-id, recipient: recipient })))
      (percentage (get percentage recipient-data))
    )
    ;; In a real implementation, this would iterate through periods
    ;; For simplicity, we'll use a basic calculation
    (if (<= to-period from-period)
      u0
      (let
        (
          (revenue-data (default-to { amount: u0, distributed: false }
            (map-get? period-revenue { project-id: project-id, period: to-period })))
        )
        (calculate-payment (get amount revenue-data) percentage)
      )
    )
  )
)

;; Helper function to calculate unclaimed backend payments
(define-private (calculate-unclaimed-backend
  (project-id uint)
  (participant principal)
  (from-period uint)
  (to-period uint)
  (threshold uint))
  (let
    (
      (participant-data (unwrap-panic (map-get? backend-participants
        { project-id: project-id, participant: participant })))
      (percentage (get percentage participant-data))
    )
    (if (<= to-period from-period)
      u0
      (let
        (
          (revenue-data (default-to { amount: u0, distributed: false }
            (map-get? period-revenue { project-id: project-id, period: to-period })))
          (revenue-amount (get amount revenue-data))
        )
        ;; Only calculate on revenue above threshold
        (if (> revenue-amount threshold)
          (calculate-payment (- revenue-amount threshold) percentage)
          u0
        )
      )
    )
  )
)

;; Withdraw claimable balance
(define-public (withdraw-balance)
  (let
    (
      (balance-data (get-claimable-balance tx-sender))
      (amount (get amount balance-data))
    )
    (asserts! (> amount u0) err-insufficient-balance)
    
    ;; Reset balance
    (map-set claimable-balances
      { recipient: tx-sender }
      { amount: u0 }
    )
    
    ;; Transfer STX (in production, implement actual transfer)
    (ok amount)
  )
)

;; Create recurring payment schedule
(define-public (create-payment-schedule 
  (payee principal) 
  (amount uint) 
  (frequency uint))
  (let
    (
      (new-schedule-id (+ (var-get schedule-counter) u1))
      (current-period (var-get payment-period-counter))
    )
    (map-set payment-schedules
      { schedule-id: new-schedule-id }
      {
        payer: tx-sender,
        payee: payee,
        amount: amount,
        frequency: frequency,
        last-payment-period: current-period,
        total-paid: u0,
        is-active: true
      }
    )
    (var-set schedule-counter new-schedule-id)
    (ok new-schedule-id)
  )
)

;; Execute scheduled payment
(define-public (execute-scheduled-payment (schedule-id uint))
  (let
    (
      (schedule (unwrap! (map-get? payment-schedules { schedule-id: schedule-id }) err-not-found))
      (current-period (var-get payment-period-counter))
      (periods-elapsed (- current-period (get last-payment-period schedule)))
    )
    (asserts! (get is-active schedule) err-unauthorized)
    (asserts! (>= periods-elapsed (get frequency schedule)) err-payment-not-due)
    
    ;; Update schedule
    (map-set payment-schedules
      { schedule-id: schedule-id }
      (merge schedule {
        last-payment-period: current-period,
        total-paid: (+ (get total-paid schedule) (get amount schedule))
      })
    )
    
    ;; Add to payee's claimable balance
    (let
      (
        (payee-balance (get amount (get-claimable-balance (get payee schedule))))
      )
      (map-set claimable-balances
        { recipient: (get payee schedule) }
        { amount: (+ payee-balance (get amount schedule)) }
      )
    )
    
    (ok true)
  )
)

;; Advance payment period (only owner)
(define-public (advance-period)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (var-set payment-period-counter (+ (var-get payment-period-counter) u1))
    (ok (var-get payment-period-counter))
  )
)

;; Cancel payment schedule
(define-public (cancel-payment-schedule (schedule-id uint))
  (let
    (
      (schedule (unwrap! (map-get? payment-schedules { schedule-id: schedule-id }) err-not-found))
    )
    (asserts! (is-eq tx-sender (get payer schedule)) err-unauthorized)
    (map-set payment-schedules
      { schedule-id: schedule-id }
      (merge schedule { is-active: false })
    )
    (ok true)
  )
)