;; Customer Management Contract
;; Handles customer registration, segmentation, and loyalty program

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-NOT-AUTHORIZED (err u100))
(define-constant ERR-CUSTOMER-NOT-FOUND (err u101))
(define-constant ERR-CUSTOMER-EXISTS (err u102))
(define-constant ERR-INVALID-INPUT (err u103))
(define-constant ERR-INSUFFICIENT-POINTS (err u104))

;; Data Variables
(define-data-var next-customer-id uint u1)
(define-data-var total-customers uint u0)

;; Customer data structure
(define-map customers
  { customer-id: uint }
  {
    wallet: principal,
    name: (string-ascii 50),
    email: (string-ascii 100),
    segment: (string-ascii 20),
    total-spent: uint,
    purchase-count: uint,
    last-purchase: uint,
    loyalty-points: uint,
    registration-date: uint,
    is-active: bool
  }
)

;; Customer wallet to ID mapping
(define-map customer-wallets
  { wallet: principal }
  { customer-id: uint }
)

;; Customer segments with thresholds
(define-map customer-segments
  { segment: (string-ascii 20) }
  {
    min-spent: uint,
    max-spent: uint,
    min-purchases: uint,
    point-multiplier: uint
  }
)

;; Loyalty program rewards
(define-map loyalty-rewards
  { reward-id: uint }
  {
    name: (string-ascii 50),
    description: (string-ascii 200),
    points-required: uint,
    is-active: bool
  }
)

;; Initialize customer segments
(map-set customer-segments { segment: "bronze" }
  { min-spent: u0, max-spent: u100000, min-purchases: u0, point-multiplier: u1 })

(map-set customer-segments { segment: "silver" }
  { min-spent: u100001, max-spent: u500000, min-purchases: u5, point-multiplier: u2 })

(map-set customer-segments { segment: "gold" }
  { min-spent: u500001, max-spent: u1000000, min-purchases: u15, point-multiplier: u3 })

(map-set customer-segments { segment: "platinum" }
  { min-spent: u1000001, max-spent: u999999999, min-purchases: u30, point-multiplier: u5 })

;; Register new customer
(define-public (register-customer (name (string-ascii 50)) (email (string-ascii 100)))
  (let
    (
      (customer-id (var-get next-customer-id))
      (caller tx-sender)
    )
    ;; Check if customer already exists
    (asserts! (is-none (map-get? customer-wallets { wallet: caller })) ERR-CUSTOMER-EXISTS)

    ;; Validate input
    (asserts! (> (len name) u0) ERR-INVALID-INPUT)
    (asserts! (> (len email) u0) ERR-INVALID-INPUT)

    ;; Create customer record
    (map-set customers { customer-id: customer-id }
      {
        wallet: caller,
        name: name,
        email: email,
        segment: "bronze",
        total-spent: u0,
        purchase-count: u0,
        last-purchase: u0,
        loyalty-points: u100, ;; Welcome bonus
        registration-date: block-height,
        is-active: true
      })

    ;; Create wallet mapping
    (map-set customer-wallets { wallet: caller } { customer-id: customer-id })

    ;; Update counters
    (var-set next-customer-id (+ customer-id u1))
    (var-set total-customers (+ (var-get total-customers) u1))

    (ok customer-id)
  )
)

;; Update customer profile
(define-public (update-customer-profile (name (string-ascii 50)) (email (string-ascii 100)))
  (let
    (
      (caller tx-sender)
      (customer-lookup (map-get? customer-wallets { wallet: caller }))
    )
    (asserts! (is-some customer-lookup) ERR-CUSTOMER-NOT-FOUND)

    (let
      (
        (customer-id (get customer-id (unwrap! customer-lookup ERR-CUSTOMER-NOT-FOUND)))
        (customer-data (unwrap! (map-get? customers { customer-id: customer-id }) ERR-CUSTOMER-NOT-FOUND))
      )
      ;; Validate input
      (asserts! (> (len name) u0) ERR-INVALID-INPUT)
      (asserts! (> (len email) u0) ERR-INVALID-INPUT)

      ;; Update customer record
      (map-set customers { customer-id: customer-id }
        (merge customer-data { name: name, email: email }))

      (ok true)
    )
  )
)

;; Update customer spending and recalculate segment
(define-public (update-customer-spending (customer-id uint) (amount uint))
  (let
    (
      (customer-data (unwrap! (map-get? customers { customer-id: customer-id }) ERR-CUSTOMER-NOT-FOUND))
    )
    ;; Only contract owner or customer can update
    (asserts! (or (is-eq tx-sender CONTRACT-OWNER)
                  (is-eq tx-sender (get wallet customer-data))) ERR-NOT-AUTHORIZED)

    (let
      (
        (new-total-spent (+ (get total-spent customer-data) amount))
        (new-purchase-count (+ (get purchase-count customer-data) u1))
        (new-segment (calculate-customer-segment new-total-spent new-purchase-count))
        (segment-data (unwrap! (map-get? customer-segments { segment: new-segment }) ERR-INVALID-INPUT))
        (points-earned (* amount (get point-multiplier segment-data)))
        (new-loyalty-points (+ (get loyalty-points customer-data) points-earned))
      )
      ;; Update customer record
      (map-set customers { customer-id: customer-id }
        (merge customer-data {
          total-spent: new-total-spent,
          purchase-count: new-purchase-count,
          last-purchase: block-height,
          segment: new-segment,
          loyalty-points: new-loyalty-points
        }))

      (ok { points-earned: points-earned, new-segment: new-segment })
    )
  )
)

;; Calculate customer segment based on spending and purchase count
(define-private (calculate-customer-segment (total-spent uint) (purchase-count uint))
  (if (and (>= total-spent u1000001) (>= purchase-count u30))
    "platinum"
    (if (and (>= total-spent u500001) (>= purchase-count u15))
      "gold"
      (if (and (>= total-spent u100001) (>= purchase-count u5))
        "silver"
        "bronze"
      )
    )
  )
)

;; Redeem loyalty points
(define-public (redeem-loyalty-points (points-to-redeem uint))
  (let
    (
      (caller tx-sender)
      (customer-lookup (map-get? customer-wallets { wallet: caller }))
    )
    (asserts! (is-some customer-lookup) ERR-CUSTOMER-NOT-FOUND)

    (let
      (
        (customer-id (get customer-id (unwrap! customer-lookup ERR-CUSTOMER-NOT-FOUND)))
        (customer-data (unwrap! (map-get? customers { customer-id: customer-id }) ERR-CUSTOMER-NOT-FOUND))
      )
      ;; Check sufficient points
      (asserts! (>= (get loyalty-points customer-data) points-to-redeem) ERR-INSUFFICIENT-POINTS)
      (asserts! (> points-to-redeem u0) ERR-INVALID-INPUT)

      ;; Update customer record
      (map-set customers { customer-id: customer-id }
        (merge customer-data {
          loyalty-points: (- (get loyalty-points customer-data) points-to-redeem)
        }))

      (ok true)
    )
  )
)

;; Get customer by wallet
(define-read-only (get-customer-by-wallet (wallet principal))
  (match (map-get? customer-wallets { wallet: wallet })
    customer-lookup (map-get? customers { customer-id: (get customer-id customer-lookup) })
    none
  )
)

;; Get customer by ID
(define-read-only (get-customer-by-id (customer-id uint))
  (map-get? customers { customer-id: customer-id })
)

;; Get customer segment info
(define-read-only (get-segment-info (segment (string-ascii 20)))
  (map-get? customer-segments { segment: segment })
)

;; Get total customers count
(define-read-only (get-total-customers)
  (var-get total-customers)
)

;; Get customers by segment (simplified - returns segment info)
(define-read-only (get-segment-stats (segment (string-ascii 20)))
  (map-get? customer-segments { segment: segment })
)

;; Check if customer exists
(define-read-only (customer-exists (wallet principal))
  (is-some (map-get? customer-wallets { wallet: wallet }))
)

;; Get customer lifetime value
(define-read-only (get-customer-lifetime-value (customer-id uint))
  (match (map-get? customers { customer-id: customer-id })
    customer-data (ok (get total-spent customer-data))
    ERR-CUSTOMER-NOT-FOUND
  )
)

;; Admin function to deactivate customer
(define-public (deactivate-customer (customer-id uint))
  (let
    (
      (customer-data (unwrap! (map-get? customers { customer-id: customer-id }) ERR-CUSTOMER-NOT-FOUND))
    )
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-NOT-AUTHORIZED)

    (map-set customers { customer-id: customer-id }
      (merge customer-data { is-active: false }))

    (ok true)
  )
)
