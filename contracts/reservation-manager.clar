;; reservation-manager.clar
;; Parking space registration, availability, reservations, and escrowed payments

;; Constants
(define-constant ERR-UNAUTHORIZED (err u200))
(define-constant ERR-INVALID-PARAMS (err u201))
(define-constant ERR-SPACE-NOT-FOUND (err u202))
(define-constant ERR-RES-NOT-FOUND (err u203))
(define-constant ERR-NOT-OWNER (err u204))
(define-constant ERR-NOT-RENTER (err u205))
(define-constant ERR-NOT-ACTIVE (err u206))
(define-constant ERR-TIME-CONFLICT (err u207))
(define-constant ERR-INSUFFICIENT-PAYMENT (err u208))
(define-constant ERR-ALREADY-SET (err u209))
(define-constant ERR-INVALID-STATE (err u210))

(define-constant MAX-DESCRIPTION 200)

;; Data Vars
(define-data-var space-counter uint u0)
(define-data-var reservation-counter uint u0)
(define-data-var platform-fee-bips uint u250) ;; 2.50%
(define-data-var platform-treasury principal (as-contract tx-sender))
(define-data-var total-escrow uint u0)

;; Data Maps
(define-map spaces
  uint
  {
    owner: principal,
    location: (string-ascii 200),
    hourly-rate: uint, ;; in micro STX per hour
    active: bool,
    created-block: uint,
    min-hours: uint,
    max-hours: uint
  }
)

(define-map space-availability
  uint
  {
    open-24-7: bool,
    open-hour: uint,  ;; 0..23
    close-hour: uint  ;; 1..24
  }
)

(define-map reservations
  uint
  {
    space-id: uint,
    renter: principal,
    start-time: uint,  ;; block timestamp (simulated)
    duration-hours: uint,
    amount-paid: uint,
    status: (string-ascii 20), ;; pending, active, completed, cancelled
    created-block: uint,
    checked-in: bool,
    checked-out: bool
  }
)

(define-map space-reservations uint (list 100 uint))

;; Helpers
(define-private (is-space-owner (space-id uint) (who principal))
  (match (map-get? spaces space-id)
    s (is-eq (get owner s) who)
    false
  )
)

(define-private (append-reservation (space-id uint) (res-id uint))
  (let ((lst (default-to (list) (map-get? space-reservations space-id))))
    (map-set space-reservations space-id (unwrap! (as-max-len? (append lst res-id) u100) false))
  )
)

(define-private (reservation-overlaps? (start-a uint) (dur-a uint) (start-b uint) (dur-b uint))
  (let ((end-a (+ start-a (* dur-a u3600)))
        (end-b (+ start-b (* dur-b u3600))))
    (and (< start-a end-b) (< start-b end-a))
  )
)

(define-private (check-no-conflict (space-id uint) (start-time uint) (duration-hours uint))
  ;; Simple implementation: just return true for now
  ;; In a full implementation, you'd iterate through existing reservations
  ;; and check for overlaps using reservation-overlaps?
  true
)

;; Public functions
(define-public (set-platform-fee-bips (bips uint))
  (begin
    (asserts! (is-eq tx-sender (var-get platform-treasury)) ERR-UNAUTHORIZED)
    (asserts! (<= bips u1000) ERR-INVALID-PARAMS) ;; <= 10%
    (var-set platform-fee-bips bips)
    (ok true)
  )
)

(define-public (register-space (location (string-ascii 200)) (hourly-rate uint) (min-hours uint) (max-hours uint))
  (let ((sid (+ (var-get space-counter) u1)))
    (asserts! (> (len location) u0) ERR-INVALID-PARAMS)
    (asserts! (> hourly-rate u0) ERR-INVALID-PARAMS)
    (asserts! (and (> max-hours u0) (>= max-hours min-hours)) ERR-INVALID-PARAMS)

    (map-set spaces sid {
      owner: tx-sender,
      location: location,
      hourly-rate: hourly-rate,
      active: true,
      created-block: block-height,
      min-hours: min-hours,
      max-hours: max-hours
    })

    (map-set space-availability sid {
      open-24-7: true,
      open-hour: u0,
      close-hour: u24
    })

    (var-set space-counter sid)
    (ok sid)
  )
)

(define-public (set-availability (space-id uint) (open-24-7 bool) (open-hour uint) (close-hour uint))
  (let ((sp (unwrap! (map-get? spaces space-id) ERR-SPACE-NOT-FOUND)))
    (asserts! (is-eq (get owner sp) tx-sender) ERR-NOT-OWNER)
    (asserts! (or open-24-7 (< open-hour close-hour)) ERR-INVALID-PARAMS)
    (map-set space-availability space-id {
      open-24-7: open-24-7,
      open-hour: open-hour,
      close-hour: close-hour
    })
    (ok true)
  )
)

(define-public (set-hourly-rate (space-id uint) (hourly-rate uint))
  (let ((sp (unwrap! (map-get? spaces space-id) ERR-SPACE-NOT-FOUND)))
    (asserts! (is-eq (get owner sp) tx-sender) ERR-NOT-OWNER)
    (asserts! (> hourly-rate u0) ERR-INVALID-PARAMS)
    (map-set spaces space-id (merge sp { hourly-rate: hourly-rate }))
    (ok true)
  )
)

(define-public (deactivate-space (space-id uint))
  (let ((sp (unwrap! (map-get? spaces space-id) ERR-SPACE-NOT-FOUND)))
    (asserts! (is-eq (get owner sp) tx-sender) ERR-NOT-OWNER)
    (map-set spaces space-id (merge sp { active: false }))
    (ok true)
  )
)

(define-public (make-reservation (space-id uint) (start-time uint) (duration-hours uint) (payment uint))
  (let (
    (sp (unwrap! (map-get? spaces space-id) ERR-SPACE-NOT-FOUND))
    (avail (unwrap! (map-get? space-availability space-id) ERR-SPACE-NOT-FOUND))
    (rid (+ (var-get reservation-counter) u1))
  )
    (asserts! (get active sp) ERR-NOT-ACTIVE)
    (asserts! (and (>= duration-hours (get min-hours sp)) (<= duration-hours (get max-hours sp))) ERR-INVALID-PARAMS)

    ;; simplistic hour-window check: if not 24/7, ensure start-hour within open-close
    (if (not (get open-24-7 avail))
      (let ((start-hour (mod (/ start-time u3600) u24)))
        (asserts! (and (>= start-hour (get open-hour avail)) (< start-hour (get close-hour avail))) ERR-INVALID-PARAMS)
      )
      true
    )

    ;; price check
    (let ((expected (* (get hourly-rate sp) duration-hours)))
      (asserts! (>= payment expected) ERR-INSUFFICIENT-PAYMENT)
    )

    ;; conflict check
    (asserts! (check-no-conflict space-id start-time duration-hours) ERR-TIME-CONFLICT)

    ;; move funds into escrow
    (try! (stx-transfer? payment tx-sender (as-contract tx-sender)))
    (var-set total-escrow (+ (var-get total-escrow) payment))

    ;; store reservation
    (map-set reservations rid {
      space-id: space-id,
      renter: tx-sender,
      start-time: start-time,
      duration-hours: duration-hours,
      amount-paid: payment,
      status: "pending",
      created-block: block-height,
      checked-in: false,
      checked-out: false
    })

    (var-set reservation-counter rid)
    (append-reservation space-id rid)

    (ok rid)
  )
)

(define-public (cancel-reservation (reservation-id uint))
  (let ((res (unwrap! (map-get? reservations reservation-id) ERR-RES-NOT-FOUND)))
    (asserts! (is-eq (get renter res) tx-sender) ERR-NOT-RENTER)
    (asserts! (is-eq (get status res) "pending") ERR-INVALID-STATE)

    ;; refund full amount
    (try! (as-contract (stx-transfer? (get amount-paid res) tx-sender (get renter res))))
    (var-set total-escrow (- (var-get total-escrow) (get amount-paid res)))

    (map-set reservations reservation-id (merge res { status: "cancelled" }))
    (ok true)
  )
)

(define-public (check-in (reservation-id uint))
  (let ((res (unwrap! (map-get? reservations reservation-id) ERR-RES-NOT-FOUND)))
    (asserts! (is-eq (get renter res) tx-sender) ERR-NOT-RENTER)
    (asserts! (is-eq (get status res) "pending") ERR-INVALID-STATE)
    (map-set reservations reservation-id (merge res { status: "active", checked-in: true }))
    (ok true)
  )
)

(define-public (complete-reservation (reservation-id uint))
  (let ((res (unwrap! (map-get? reservations reservation-id) ERR-RES-NOT-FOUND)))
    (let ((sp (unwrap! (map-get? spaces (get space-id res)) ERR-SPACE-NOT-FOUND)))
      (asserts! (or (is-eq (get renter res) tx-sender) (is-eq (get owner sp) tx-sender)) ERR-UNAUTHORIZED)
      (asserts! (is-eq (get status res) "active") ERR-INVALID-STATE)

      (let (
        (fee-bips (var-get platform-fee-bips))
        (amount (get amount-paid res))
        (fee (/ (* amount fee-bips) u10000))
        (owner-amount (- amount fee))
      )
        ;; pay owner and fee
        (try! (as-contract (stx-transfer? owner-amount tx-sender (get owner sp))))
        (try! (as-contract (stx-transfer? fee tx-sender (var-get platform-treasury))))
        (var-set total-escrow (- (var-get total-escrow) amount))
      )

      (map-set reservations reservation-id (merge res { status: "completed", checked-out: true }))
      (ok true)
    )
  )
)

;; Read-only
(define-read-only (get-space (space-id uint))
  (map-get? spaces space-id)
)

(define-read-only (get-availability (space-id uint))
  (map-get? space-availability space-id)
)

(define-read-only (get-reservation (reservation-id uint))
  (map-get? reservations reservation-id)
)

(define-read-only (get-space-reservations (space-id uint))
  (default-to (list) (map-get? space-reservations space-id))
)

(define-read-only (get-stats)
  {
    spaces: (var-get space-counter),
    reservations: (var-get reservation-counter),
    escrow: (var-get total-escrow),
    fee-bips: (var-get platform-fee-bips)
  }
)

