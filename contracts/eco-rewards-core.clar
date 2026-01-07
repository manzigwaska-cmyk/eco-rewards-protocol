;; Eco Rewards Protocol - Core Contract
;; A decentralized waste management incentive system

;; Constants
(define-constant contract-owner tx-sender)
(define-constant err-owner-only (err u100))
(define-constant err-not-registered (err u101))
(define-constant err-already-registered (err u102))
(define-constant err-invalid-weight (err u103))
(define-constant err-invalid-quality (err u104))
(define-constant err-contribution-not-found (err u105))
(define-constant err-already-verified (err u106))
(define-constant err-not-verifier (err u107))
(define-constant err-insufficient-balance (err u108))
(define-constant err-contract-paused (err u109))
(define-constant err-invalid-material-type (err u110))
(define-constant err-contribution-too-soon (err u111))
(define-constant err-invalid-reward-rate (err u112))

;; Minimum weight thresholds (in grams)
(define-constant min-compost-weight u1000)
(define-constant min-recycling-weight u500)

;; Quality score range
(define-constant min-quality-score u1)
(define-constant max-quality-score u10)

;; Contribution type identifiers
(define-constant contribution-type-compost u1)
(define-constant contribution-type-recycling u2)

;; Material categories for recycling
(define-constant material-plastic u1)
(define-constant material-glass u2)
(define-constant material-metal u3)
(define-constant material-paper u4)
(define-constant material-cardboard u5)

;; Cooldown period between contributions (in blocks)
(define-constant contribution-cooldown u10)

;; Maximum streak bonus percentage
(define-constant max-streak-bonus u25)

;; Data Variables
(define-data-var contract-paused bool false)
(define-data-var next-contribution-id uint u1)
(define-data-var total-compost-weight uint u0)
(define-data-var total-recycling-weight uint u0)
(define-data-var total-rewards-distributed uint u0)
(define-data-var base-compost-reward-rate uint u100)
(define-data-var base-recycling-reward-rate uint u50)
(define-data-var streak-bonus-rate uint u5)

;; Data Maps
(define-map participants
  principal
  {
    registered-at: uint,
    total-compost-contributions: uint,
    total-recycling-contributions: uint,
    total-compost-weight: uint,
    total-recycling-weight: uint,
    reward-balance: uint,
    total-rewards-claimed: uint,
    contribution-streak: uint,
    last-contribution-block: uint,
    is-active: bool
  }
)

(define-map contributions
  uint
  {
    participant: principal,
    contribution-type: uint,
    material-category: uint,
    weight: uint,
    quality-score: uint,
    submitted-at: uint,
    verified: bool,
    verifier: (optional principal),
    verified-at: (optional uint),
    reward-amount: uint
  }
)

(define-map verifiers principal bool)

(define-map material-reward-rates uint uint)

;; Initialize material reward rates
(map-set material-reward-rates material-plastic u50)
(map-set material-reward-rates material-glass u60)
(map-set material-reward-rates material-metal u70)
(map-set material-reward-rates material-paper u40)
(map-set material-reward-rates material-cardboard u45)

;; Private Functions

(define-private (calculate-compost-reward (weight uint) (quality uint) (streak uint))
  (let
    (
      (base-reward (* weight (var-get base-compost-reward-rate)))
      (quality-multiplier (/ (* quality u10) u10))
      (quality-adjusted-reward (/ (* base-reward quality-multiplier) u10))
      (streak-percentage (* streak (var-get streak-bonus-rate)))
      (capped-streak-percentage (if (<= streak-percentage max-streak-bonus) streak-percentage max-streak-bonus))
      (streak-bonus (if (> streak u0)
                        (/ (* quality-adjusted-reward capped-streak-percentage) u100)
                        u0))
    )
    (+ quality-adjusted-reward streak-bonus)
  )
)

(define-private (calculate-recycling-reward (weight uint) (material uint) (streak uint))
  (let
    (
      (material-rate (default-to u50 (map-get? material-reward-rates material)))
      (base-reward (* weight material-rate))
      (streak-percentage (* streak (var-get streak-bonus-rate)))
      (capped-streak-percentage (if (<= streak-percentage max-streak-bonus) streak-percentage max-streak-bonus))
      (streak-bonus (if (> streak u0)
                        (/ (* base-reward capped-streak-percentage) u100)
                        u0))
    )
    (+ base-reward streak-bonus)
  )
)

(define-private (update-participant-streak (participant principal) (current-block uint))
  (let
    (
      (participant-data (unwrap! (map-get? participants participant) u0))
      (last-block (get last-contribution-block participant-data))
      (blocks-since-last (- current-block last-block))
      (current-streak (get contribution-streak participant-data))
    )
    (if (and (> last-block u0) (<= blocks-since-last u1008))
      (+ current-streak u1)
      u1
    )
  )
)

(define-private (is-valid-material-category (material uint))
  (or
    (is-eq material material-plastic)
    (is-eq material material-glass)
    (is-eq material material-metal)
    (is-eq material material-paper)
    (is-eq material material-cardboard)
  )
)

;; Public Functions

(define-public (register-participant)
  (let
    (
      (caller tx-sender)
    )
    (asserts! (not (var-get contract-paused)) err-contract-paused)
    (asserts! (is-none (map-get? participants caller)) err-already-registered)
    (ok (map-set participants caller {
      registered-at: stacks-block-height,
      total-compost-contributions: u0,
      total-recycling-contributions: u0,
      total-compost-weight: u0,
      total-recycling-weight: u0,
      reward-balance: u0,
      total-rewards-claimed: u0,
      contribution-streak: u0,
      last-contribution-block: u0,
      is-active: true
    }))
  )
)

(define-public (submit-compost (weight uint) (quality uint))
  (let
    (
      (caller tx-sender)
      (participant-data (unwrap! (map-get? participants caller) err-not-registered))
      (contribution-id (var-get next-contribution-id))
      (current-block stacks-block-height)
      (last-block (get last-contribution-block participant-data))
      (new-streak (update-participant-streak caller current-block))
      (reward (calculate-compost-reward weight quality new-streak))
    )
    (asserts! (not (var-get contract-paused)) err-contract-paused)
    (asserts! (>= weight min-compost-weight) err-invalid-weight)
    (asserts! (and (>= quality min-quality-score) (<= quality max-quality-score)) err-invalid-quality)
    (asserts! (or (is-eq last-block u0) (>= (- current-block last-block) contribution-cooldown)) err-contribution-too-soon)
    
    (map-set contributions contribution-id {
      participant: caller,
      contribution-type: contribution-type-compost,
      material-category: u0,
      weight: weight,
      quality-score: quality,
      submitted-at: current-block,
      verified: false,
      verifier: none,
      verified-at: none,
      reward-amount: reward
    })
    
    (map-set participants caller (merge participant-data {
      total-compost-contributions: (+ (get total-compost-contributions participant-data) u1),
      total-compost-weight: (+ (get total-compost-weight participant-data) weight),
      contribution-streak: new-streak,
      last-contribution-block: current-block
    }))
    
    (var-set next-contribution-id (+ contribution-id u1))
    (ok contribution-id)
  )
)

(define-public (submit-recycling (weight uint) (material uint))
  (let
    (
      (caller tx-sender)
      (participant-data (unwrap! (map-get? participants caller) err-not-registered))
      (contribution-id (var-get next-contribution-id))
      (current-block stacks-block-height)
      (last-block (get last-contribution-block participant-data))
      (new-streak (update-participant-streak caller current-block))
      (reward (calculate-recycling-reward weight material new-streak))
    )
    (asserts! (not (var-get contract-paused)) err-contract-paused)
    (asserts! (>= weight min-recycling-weight) err-invalid-weight)
    (asserts! (is-valid-material-category material) err-invalid-material-type)
    (asserts! (or (is-eq last-block u0) (>= (- current-block last-block) contribution-cooldown)) err-contribution-too-soon)
    
    (map-set contributions contribution-id {
      participant: caller,
      contribution-type: contribution-type-recycling,
      material-category: material,
      weight: weight,
      quality-score: u0,
      submitted-at: current-block,
      verified: false,
      verifier: none,
      verified-at: none,
      reward-amount: reward
    })
    
    (map-set participants caller (merge participant-data {
      total-recycling-contributions: (+ (get total-recycling-contributions participant-data) u1),
      total-recycling-weight: (+ (get total-recycling-weight participant-data) weight),
      contribution-streak: new-streak,
      last-contribution-block: current-block
    }))
    
    (var-set next-contribution-id (+ contribution-id u1))
    (ok contribution-id)
  )
)

(define-public (verify-contribution (contribution-id uint))
  (let
    (
      (caller tx-sender)
      (contribution-data (unwrap! (map-get? contributions contribution-id) err-contribution-not-found))
      (participant (get participant contribution-data))
      (participant-data (unwrap! (map-get? participants participant) err-not-registered))
      (reward (get reward-amount contribution-data))
      (contribution-type (get contribution-type contribution-data))
      (weight (get weight contribution-data))
    )
    (asserts! (not (var-get contract-paused)) err-contract-paused)
    (asserts! (default-to false (map-get? verifiers caller)) err-not-verifier)
    (asserts! (not (get verified contribution-data)) err-already-verified)
    
    (map-set contributions contribution-id (merge contribution-data {
      verified: true,
      verifier: (some caller),
      verified-at: (some stacks-block-height)
    }))
    
    (map-set participants participant (merge participant-data {
      reward-balance: (+ (get reward-balance participant-data) reward)
    }))
    
    (if (is-eq contribution-type contribution-type-compost)
      (var-set total-compost-weight (+ (var-get total-compost-weight) weight))
      (var-set total-recycling-weight (+ (var-get total-recycling-weight) weight))
    )
    
    (ok true)
  )
)

(define-public (claim-rewards (amount uint))
  (let
    (
      (caller tx-sender)
      (participant-data (unwrap! (map-get? participants caller) err-not-registered))
      (current-balance (get reward-balance participant-data))
    )
    (asserts! (not (var-get contract-paused)) err-contract-paused)
    (asserts! (<= amount current-balance) err-insufficient-balance)
    
    (map-set participants caller (merge participant-data {
      reward-balance: (- current-balance amount),
      total-rewards-claimed: (+ (get total-rewards-claimed participant-data) amount)
    }))
    
    (var-set total-rewards-distributed (+ (var-get total-rewards-distributed) amount))
    (ok amount)
  )
)

;; Admin Functions

(define-public (add-verifier (verifier principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-set verifiers verifier true))
  )
)

(define-public (remove-verifier (verifier principal))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (map-delete verifiers verifier))
  )
)

(define-public (update-compost-reward-rate (new-rate uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-rate u0) err-invalid-reward-rate)
    (ok (var-set base-compost-reward-rate new-rate))
  )
)

(define-public (update-recycling-reward-rate (new-rate uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (> new-rate u0) err-invalid-reward-rate)
    (ok (var-set base-recycling-reward-rate new-rate))
  )
)

(define-public (update-material-reward-rate (material uint) (new-rate uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (is-valid-material-category material) err-invalid-material-type)
    (asserts! (> new-rate u0) err-invalid-reward-rate)
    (ok (map-set material-reward-rates material new-rate))
  )
)

(define-public (update-streak-bonus-rate (new-rate uint))
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (asserts! (<= new-rate u10) err-invalid-reward-rate)
    (ok (var-set streak-bonus-rate new-rate))
  )
)

(define-public (toggle-contract-pause)
  (begin
    (asserts! (is-eq tx-sender contract-owner) err-owner-only)
    (ok (var-set contract-paused (not (var-get contract-paused))))
  )
)

;; Read-Only Functions

(define-read-only (get-participant-info (participant principal))
  (map-get? participants participant)
)

(define-read-only (get-contribution-details (contribution-id uint))
  (map-get? contributions contribution-id)
)

(define-read-only (is-verifier (address principal))
  (default-to false (map-get? verifiers address))
)

(define-read-only (get-total-statistics)
  (ok {
    total-compost-weight: (var-get total-compost-weight),
    total-recycling-weight: (var-get total-recycling-weight),
    total-rewards-distributed: (var-get total-rewards-distributed),
    next-contribution-id: (var-get next-contribution-id),
    contract-paused: (var-get contract-paused)
  })
)

(define-read-only (get-reward-rates)
  (ok {
    base-compost-rate: (var-get base-compost-reward-rate),
    base-recycling-rate: (var-get base-recycling-reward-rate),
    streak-bonus-rate: (var-get streak-bonus-rate),
    plastic-rate: (default-to u0 (map-get? material-reward-rates material-plastic)),
    glass-rate: (default-to u0 (map-get? material-reward-rates material-glass)),
    metal-rate: (default-to u0 (map-get? material-reward-rates material-metal)),
    paper-rate: (default-to u0 (map-get? material-reward-rates material-paper)),
    cardboard-rate: (default-to u0 (map-get? material-reward-rates material-cardboard))
  })
)

(define-read-only (calculate-potential-compost-reward (weight uint) (quality uint) (participant principal))
  (let
    (
      (participant-data (unwrap! (map-get? participants participant) err-not-registered))
      (current-streak (get contribution-streak participant-data))
    )
    (ok (calculate-compost-reward weight quality current-streak))
  )
)

(define-read-only (calculate-potential-recycling-reward (weight uint) (material uint) (participant principal))
  (let
    (
      (participant-data (unwrap! (map-get? participants participant) err-not-registered))
      (current-streak (get contribution-streak participant-data))
    )
    (ok (calculate-recycling-reward weight material current-streak))
  )
)

(define-read-only (get-participant-reward-balance (participant principal))
  (ok (get reward-balance (unwrap! (map-get? participants participant) err-not-registered)))
)

(define-read-only (get-participant-total-contributions (participant principal))
  (let
    (
      (participant-data (unwrap! (map-get? participants participant) err-not-registered))
    )
    (ok {
      compost-contributions: (get total-compost-contributions participant-data),
      recycling-contributions: (get total-recycling-contributions participant-data),
      compost-weight: (get total-compost-weight participant-data),
      recycling-weight: (get total-recycling-weight participant-data)
    })
  )
)

(define-read-only (is-participant-registered (participant principal))
  (is-some (map-get? participants participant))
)

(define-read-only (get-contract-owner)
  (ok contract-owner)
)

(define-read-only (is-contract-paused)
  (ok (var-get contract-paused))
)

;; title: eco-rewards-core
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

