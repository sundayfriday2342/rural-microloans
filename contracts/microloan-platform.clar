;; Rural Microloans Platform
;; A decentralized lending system for farmers and rural communities
;; Provides trustless microloan access with automatic repayment tracking

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-LOAN-NOT-FOUND (err u101))
(define-constant ERR-INSUFFICIENT-COLLATERAL (err u102))
(define-constant ERR-LOAN-ALREADY-FUNDED (err u103))
(define-constant ERR-INVALID-AMOUNT (err u104))
(define-constant ERR-LOAN-NOT-ACTIVE (err u105))
(define-constant ERR-INSUFFICIENT-PAYMENT (err u106))
(define-constant ERR-LOAN-DEFAULTED (err u107))
(define-constant ERR-NOT-LENDER (err u108))
(define-constant ERR-ALREADY-CLAIMED (err u109))
(define-constant ERR-INVALID-DURATION (err u110))
(define-constant ERR-LOAN-COMPLETED (err u111))
(define-constant ERR-TRANSFER-FAILED (err u112))
(define-constant ERR-COLLATERAL-LOCKED (err u113))

;; Loan parameters
(define-constant MIN-LOAN-AMOUNT u100000000) ;; 100 STX in microSTX
(define-constant MAX-LOAN-AMOUNT u10000000000) ;; 10,000 STX
(define-constant COLLATERAL-RATIO u150) ;; 150% collateral required
(define-constant MIN-DURATION u30) ;; 30 days minimum
(define-constant MAX-DURATION u365) ;; 365 days maximum
(define-constant GRACE-PERIOD u7) ;; 7 days grace period
(define-constant BASE-INTEREST-RATE u5) ;; 5% base annual rate

;; Loan status codes
(define-constant STATUS-PENDING u0)
(define-constant STATUS-FUNDED u1)
(define-constant STATUS-ACTIVE u2)
(define-constant STATUS-COMPLETED u3)
(define-constant STATUS-DEFAULTED u4)

;; Data Variables
(define-data-var loan-nonce uint u0)
(define-data-var total-loans-disbursed uint u0)
(define-data-var total-loans-outstanding uint u0)
(define-data-var platform-fee-rate uint u2) ;; 2% platform fee

;; Data Maps
(define-map loans
  { loan-id: uint }
  {
    borrower: principal,
    lender: (optional principal),
    amount: uint,
    collateral: uint,
    interest-rate: uint,
    duration: uint,
    start-block: uint,
    due-block: uint,
    amount-repaid: uint,
    status: uint,
    purpose: (string-ascii 100),
    created-at: uint
  }
)

(define-map borrower-stats
  { borrower: principal }
  {
    total-borrowed: uint,
    total-repaid: uint,
    active-loans: uint,
    completed-loans: uint,
    defaulted-loans: uint,
    reputation-score: uint
  }
)

(define-map lender-stats
  { lender: principal }
  {
    total-lent: uint,
    total-returned: uint,
    active-loans: uint,
    completed-loans: uint
  }
)

(define-map collateral-vault
  { loan-id: uint }
  {
    amount: uint,
    deposited-by: principal,
    claimed: bool
  }
)

;; Private Functions

(define-private (calculate-collateral (loan-amount uint))
  (/ (* loan-amount COLLATERAL-RATIO) u100)
)

(define-private (calculate-interest (principal-amount uint) (rate uint) (duration uint))
  (let (
    (annual-interest (/ (* principal-amount rate) u100))
    (daily-interest (/ annual-interest u365))
  )
    (* daily-interest duration)
  )
)

(define-private (calculate-total-due (loan-id uint))
  (match (map-get? loans { loan-id: loan-id })
    loan-data
      (let (
        (interest (calculate-interest 
          (get amount loan-data) 
          (get interest-rate loan-data) 
          (get duration loan-data)
        ))
      )
        (+ (get amount loan-data) interest)
      )
    u0
  )
)

(define-private (get-interest-rate (borrower principal) (duration uint))
  (let (
    (stats (default-to 
      {
        total-borrowed: u0,
        total-repaid: u0,
        active-loans: u0,
        completed-loans: u0,
        defaulted-loans: u0,
        reputation-score: u100
      }
      (map-get? borrower-stats { borrower: borrower })
    ))
    (reputation (get reputation-score stats))
    (duration-factor (if (> duration u180) u3 (if (> duration u90) u2 u1)))
  )
    (+ BASE-INTEREST-RATE 
      (if (< reputation u50) u10
        (if (< reputation u75) u5 u0)
      )
      duration-factor
    )
  )
)

(define-private (update-borrower-stats (borrower principal) (amount uint) (action (string-ascii 20)))
  (let (
    (current-stats (default-to
      {
        total-borrowed: u0,
        total-repaid: u0,
        active-loans: u0,
        completed-loans: u0,
        defaulted-loans: u0,
        reputation-score: u100
      }
      (map-get? borrower-stats { borrower: borrower })
    ))
  )
    (if (is-eq action "borrow")
      (map-set borrower-stats
        { borrower: borrower }
        (merge current-stats {
          total-borrowed: (+ (get total-borrowed current-stats) amount),
          active-loans: (+ (get active-loans current-stats) u1)
        })
      )
      (if (is-eq action "repay")
        (map-set borrower-stats
          { borrower: borrower }
          (merge current-stats {
            total-repaid: (+ (get total-repaid current-stats) amount)
          })
        )
        (if (is-eq action "complete")
          (map-set borrower-stats
            { borrower: borrower }
            (merge current-stats {
              active-loans: (if (> (get active-loans current-stats) u0)
                (- (get active-loans current-stats) u1) u0),
              completed-loans: (+ (get completed-loans current-stats) u1),
              reputation-score: (if (< (get reputation-score current-stats) u100)
                (+ (get reputation-score current-stats) u5) u100)
            })
          )
          (if (is-eq action "default")
            (map-set borrower-stats
              { borrower: borrower }
              (merge current-stats {
                active-loans: (if (> (get active-loans current-stats) u0)
                  (- (get active-loans current-stats) u1) u0),
                defaulted-loans: (+ (get defaulted-loans current-stats) u1),
                reputation-score: (if (> (get reputation-score current-stats) u20)
                  (- (get reputation-score current-stats) u20) u0)
              })
            )
            true
          )
        )
      )
    )
  )
)

(define-private (update-lender-stats (lender principal) (amount uint) (action (string-ascii 20)))
  (let (
    (current-stats (default-to
      {
        total-lent: u0,
        total-returned: u0,
        active-loans: u0,
        completed-loans: u0
      }
      (map-get? lender-stats { lender: lender })
    ))
  )
    (if (is-eq action "fund")
      (map-set lender-stats
        { lender: lender }
        (merge current-stats {
          total-lent: (+ (get total-lent current-stats) amount),
          active-loans: (+ (get active-loans current-stats) u1)
        })
      )
      (if (is-eq action "return")
        (map-set lender-stats
          { lender: lender }
          (merge current-stats {
            total-returned: (+ (get total-returned current-stats) amount)
          })
        )
        (if (is-eq action "complete")
          (map-set lender-stats
            { lender: lender }
            (merge current-stats {
              active-loans: (if (> (get active-loans current-stats) u0)
                (- (get active-loans current-stats) u1) u0),
              completed-loans: (+ (get completed-loans current-stats) u1)
            })
          )
          true
        )
      )
    )
  )
)

;; Public Functions

(define-public (apply-for-loan (amount uint) (duration uint) (purpose (string-ascii 100)))
  (let (
    (loan-id (var-get loan-nonce))
    (required-collateral (calculate-collateral amount))
    (interest-rate (get-interest-rate tx-sender duration))
  )
    (asserts! (and (>= amount MIN-LOAN-AMOUNT) (<= amount MAX-LOAN-AMOUNT)) ERR-INVALID-AMOUNT)
    (asserts! (and (>= duration MIN-DURATION) (<= duration MAX-DURATION)) ERR-INVALID-DURATION)
    
    ;; Transfer collateral from borrower to contract
    (try! (stx-transfer? required-collateral tx-sender (as-contract tx-sender)))
    
    ;; Store collateral in vault
    (map-set collateral-vault
      { loan-id: loan-id }
      {
        amount: required-collateral,
        deposited-by: tx-sender,
        claimed: false
      }
    )
    
    ;; Create loan record
    (map-set loans
      { loan-id: loan-id }
      {
        borrower: tx-sender,
        lender: none,
        amount: amount,
        collateral: required-collateral,
        interest-rate: interest-rate,
        duration: duration,
        start-block: u0,
        due-block: u0,
        amount-repaid: u0,
        status: STATUS-PENDING,
        purpose: purpose,
        created-at: u0
      }
    )
    
    (var-set loan-nonce (+ loan-id u1))
    (ok loan-id)
  )
)

(define-public (fund-loan (loan-id uint))
  (let (
    (loan (unwrap! (map-get? loans { loan-id: loan-id }) ERR-LOAN-NOT-FOUND))
  )
    (asserts! (is-eq (get status loan) STATUS-PENDING) ERR-LOAN-ALREADY-FUNDED)
    
    ;; Transfer loan amount from lender to contract
    (try! (stx-transfer? (get amount loan) tx-sender (as-contract tx-sender)))
    
    ;; Update loan status and details
    (map-set loans
      { loan-id: loan-id }
      (merge loan {
        lender: (some tx-sender),
        status: STATUS-FUNDED,
        start-block: burn-block-height,
        due-block: (+ burn-block-height (* (get duration loan) u144)) ;; ~144 blocks per day
      })
    )
    
    ;; Transfer funds to borrower
    (try! (as-contract (stx-transfer? (get amount loan) tx-sender (get borrower loan))))
    
    ;; Update statistics
    (update-borrower-stats (get borrower loan) (get amount loan) "borrow")
    (update-lender-stats tx-sender (get amount loan) "fund")
    (var-set total-loans-disbursed (+ (var-get total-loans-disbursed) (get amount loan)))
    (var-set total-loans-outstanding (+ (var-get total-loans-outstanding) u1))
    
    (ok true)
  )
)

(define-public (make-repayment (loan-id uint) (payment-amount uint))
  (let (
    (loan (unwrap! (map-get? loans { loan-id: loan-id }) ERR-LOAN-NOT-FOUND))
    (total-due (calculate-total-due loan-id))
    (remaining-due (- total-due (get amount-repaid loan)))
    (lender (unwrap! (get lender loan) ERR-NOT-LENDER))
  )
    (asserts! (is-eq (get borrower loan) tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status loan) STATUS-FUNDED) ERR-LOAN-NOT-ACTIVE)
    (asserts! (> payment-amount u0) ERR-INVALID-AMOUNT)
    (asserts! (<= payment-amount remaining-due) ERR-INVALID-AMOUNT)
    
    ;; Transfer payment from borrower to contract
    (try! (stx-transfer? payment-amount tx-sender (as-contract tx-sender)))
    
    ;; Calculate platform fee
    (let (
      (platform-fee (/ (* payment-amount (var-get platform-fee-rate)) u100))
      (lender-payment (- payment-amount platform-fee))
      (new-amount-repaid (+ (get amount-repaid loan) payment-amount))
    )
      ;; Transfer to lender
      (try! (as-contract (stx-transfer? lender-payment tx-sender lender)))
      
      ;; Update loan record
      (map-set loans
        { loan-id: loan-id }
        (merge loan {
          amount-repaid: new-amount-repaid,
          status: (if (>= new-amount-repaid total-due) STATUS-COMPLETED STATUS-FUNDED)
        })
      )
      
      ;; Update statistics
      (update-borrower-stats tx-sender payment-amount "repay")
      (update-lender-stats lender payment-amount "return")
      
      ;; If loan completed, release collateral and update stats
      (if (>= new-amount-repaid total-due)
        (begin
          (try! (release-collateral loan-id))
          (update-borrower-stats tx-sender u0 "complete")
          (update-lender-stats lender u0 "complete")
          (var-set total-loans-outstanding 
            (if (> (var-get total-loans-outstanding) u0)
              (- (var-get total-loans-outstanding) u1) u0))
          (ok true)
        )
        (ok true)
      )
    )
  )
)

(define-public (mark-as-defaulted (loan-id uint))
  (let (
    (loan (unwrap! (map-get? loans { loan-id: loan-id }) ERR-LOAN-NOT-FOUND))
    (lender (unwrap! (get lender loan) ERR-NOT-LENDER))
  )
    (asserts! (is-eq lender tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status loan) STATUS-FUNDED) ERR-LOAN-NOT-ACTIVE)
    (asserts! (> burn-block-height (+ (get due-block loan) (* GRACE-PERIOD u144))) ERR-NOT-AUTHORIZED)
    
    ;; Mark loan as defaulted
    (map-set loans
      { loan-id: loan-id }
      (merge loan { status: STATUS-DEFAULTED })
    )
    
    ;; Update borrower stats
    (update-borrower-stats (get borrower loan) u0 "default")
    (var-set total-loans-outstanding 
      (if (> (var-get total-loans-outstanding) u0)
        (- (var-get total-loans-outstanding) u1) u0))
    
    (ok true)
  )
)

(define-public (claim-collateral (loan-id uint))
  (let (
    (loan (unwrap! (map-get? loans { loan-id: loan-id }) ERR-LOAN-NOT-FOUND))
    (collateral (unwrap! (map-get? collateral-vault { loan-id: loan-id }) ERR-LOAN-NOT-FOUND))
    (lender (unwrap! (get lender loan) ERR-NOT-LENDER))
  )
    (asserts! (is-eq lender tx-sender) ERR-NOT-AUTHORIZED)
    (asserts! (is-eq (get status loan) STATUS-DEFAULTED) ERR-LOAN-NOT-ACTIVE)
    (asserts! (is-eq (get claimed collateral) false) ERR-ALREADY-CLAIMED)
    
    ;; Transfer collateral to lender
    (try! (as-contract (stx-transfer? (get amount collateral) tx-sender lender)))
    
    ;; Mark collateral as claimed
    (map-set collateral-vault
      { loan-id: loan-id }
      (merge collateral { claimed: true })
    )
    
    (ok true)
  )
)

(define-private (release-collateral (loan-id uint))
  (let (
    (loan (unwrap! (map-get? loans { loan-id: loan-id }) ERR-LOAN-NOT-FOUND))
    (collateral (unwrap! (map-get? collateral-vault { loan-id: loan-id }) ERR-LOAN-NOT-FOUND))
  )
    (asserts! (is-eq (get status loan) STATUS-COMPLETED) ERR-LOAN-NOT-ACTIVE)
    (asserts! (is-eq (get claimed collateral) false) ERR-ALREADY-CLAIMED)
    
    ;; Transfer collateral back to borrower
    (try! (as-contract (stx-transfer? (get amount collateral) tx-sender (get borrower loan))))
    
    ;; Mark collateral as claimed
    (map-set collateral-vault
      { loan-id: loan-id }
      (merge collateral { claimed: true })
    )
    
    (ok true)
  )
)

;; Read-only Functions

(define-read-only (get-loan-details (loan-id uint))
  (ok (map-get? loans { loan-id: loan-id }))
)

(define-read-only (get-borrower-stats (borrower principal))
  (ok (map-get? borrower-stats { borrower: borrower }))
)

(define-read-only (get-lender-stats (lender principal))
  (ok (map-get? lender-stats { lender: lender }))
)

(define-read-only (get-collateral-info (loan-id uint))
  (ok (map-get? collateral-vault { loan-id: loan-id }))
)

(define-read-only (get-total-due (loan-id uint))
  (ok (calculate-total-due loan-id))
)

(define-read-only (get-remaining-balance (loan-id uint))
  (match (map-get? loans { loan-id: loan-id })
    loan-data
      (let (
        (total-due (calculate-total-due loan-id))
      )
        (ok (- total-due (get amount-repaid loan-data)))
      )
    ERR-LOAN-NOT-FOUND
  )
)

(define-read-only (is-loan-overdue (loan-id uint))
  (match (map-get? loans { loan-id: loan-id })
    loan-data
      (ok (and 
        (is-eq (get status loan-data) STATUS-FUNDED)
        (> burn-block-height (get due-block loan-data))
      ))
    ERR-LOAN-NOT-FOUND
  )
)

(define-read-only (get-platform-stats)
  (ok {
    total-disbursed: (var-get total-loans-disbursed),
    outstanding-loans: (var-get total-loans-outstanding),
    next-loan-id: (var-get loan-nonce),
    platform-fee-rate: (var-get platform-fee-rate)
  })
)

(define-read-only (calculate-required-collateral (amount uint))
  (ok (calculate-collateral amount))
)

(define-read-only (estimate-interest (borrower principal) (amount uint) (duration uint))
  (let (
    (rate (get-interest-rate borrower duration))
  )
    (ok (calculate-interest amount rate duration))
  )
)

