;; TreeDAO - Tree Registry Contract
;; This contract manages tree planting records, verification, location tracking,
;; and environmental impact metrics for the TreeDAO ecosystem

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u100))
(define-constant ERR_NOT_FOUND (err u101))
(define-constant ERR_ALREADY_EXISTS (err u102))
(define-constant ERR_INVALID_INPUT (err u103))
(define-constant ERR_ALREADY_VERIFIED (err u104))
(define-constant ERR_NOT_VALIDATOR (err u105))
(define-constant ERR_TREE_DEAD (err u106))
(define-constant ERR_MILESTONE_ALREADY_REACHED (err u107))
(define-constant ERR_INVALID_COORDINATES (err u108))

;; Tree survival milestones (in blocks - approximately days)
(define-constant MILESTONE_30_DAYS u4320)   ;; ~30 days
(define-constant MILESTONE_6_MONTHS u25920) ;; ~6 months  
(define-constant MILESTONE_1_YEAR u52560)   ;; ~1 year
(define-constant MILESTONE_5_YEARS u262800) ;; ~5 years

;; Minimum staking requirement for validators
(define-constant VALIDATOR_STAKE_REQUIREMENT u1000)

;; Maximum coordinate values (simplified GPS validation)
(define-constant MAX_LATITUDE 90)
(define-constant MIN_LATITUDE -90)
(define-constant MAX_LONGITUDE 180)
(define-constant MIN_LONGITUDE -180)

;; Data Variables
(define-data-var next-tree-id uint u1)
(define-data-var next-planter-id uint u1)
(define-data-var next-validator-id uint u1)
(define-data-var total-trees-planted uint u0)
(define-data-var total-trees-verified uint u0)
(define-data-var total-carbon-offset uint u0)
(define-data-var contract-admin principal CONTRACT_OWNER)

;; Data Maps

;; Tree records - maps tree ID to comprehensive tree information
(define-map trees
  uint
  {
    id: uint,
    planter: principal,
    species: (string-ascii 100),
    latitude: int,
    longitude: int,
    planted-date: uint,
    photo-hash: (string-ascii 64),
    verified: bool,
    verification-date: uint,
    validator: (optional principal),
    survival-milestones: (list 4 uint),
    carbon-offset-kg: uint,
    rewards-claimed: uint,
    tree-status: (string-ascii 20),
    native-species: bool,
    priority-location: bool
  }
)

;; Planter profiles - maps planter principal to their information
(define-map planters
  principal
  {
    id: uint,
    name: (string-ascii 100),
    total-trees-planted: uint,
    total-rewards-earned: uint,
    verification-level: uint,
    reputation-score: uint,
    favorite-species: (string-ascii 100),
    active-since: uint,
    location: (string-ascii 100),
    trees-alive: uint
  }
)

;; Validator profiles - maps validator principal to their information
(define-map validators
  principal
  {
    id: uint,
    name: (string-ascii 100),
    staked-amount: uint,
    verifications-completed: uint,
    accuracy-rating: uint,
    specialization: (string-ascii 100),
    active-regions: (list 5 (string-ascii 50)),
    validator-since: uint,
    is-active: bool
  }
)

;; Species information - maps species name to characteristics
(define-map species-registry
  (string-ascii 100)
  {
    scientific-name: (string-ascii 150),
    carbon-sequestration-rate: uint, ;; kg CO2 per year when mature
    native-regions: (list 10 (string-ascii 50)),
    growth-rate: (string-ascii 20),
    mature-height-meters: uint,
    endangered-status: bool,
    registered-by: principal,
    registration-date: uint
  }
)

;; Location-based tree tracking
(define-map location-trees
  { lat-zone: int, lng-zone: int } ;; Simplified grid system
  (list 100 uint) ;; Tree IDs in this location
)

;; Tree challenges - for disputed verifications
(define-map tree-challenges
  uint ;; tree-id
  {
    challenger: principal,
    reason: (string-ascii 200),
    evidence-hash: (string-ascii 64),
    created-at: uint,
    resolved: bool,
    resolution: (string-ascii 200)
  }
)

;; Helper Functions

;; Get current block height as timestamp
(define-private (get-current-time)
  stacks-block-height
)

;; Calculate location zone for simplified geographic indexing
(define-private (calculate-location-zone (lat int) (lng int))
  { lat-zone: (/ lat 10), lng-zone: (/ lng 10) }
)

;; Validate GPS coordinates
(define-private (valid-coordinates (latitude int) (longitude int))
  (and 
    (>= latitude MIN_LATITUDE)
    (<= latitude MAX_LATITUDE)
    (>= longitude MIN_LONGITUDE)
    (<= longitude MAX_LONGITUDE)
  )
)

;; Calculate carbon offset based on species and age
(define-private (calculate-carbon-offset (species (string-ascii 100)) (age-in-blocks uint))
  (let (
    (species-info (default-to 
      { scientific-name: "", carbon-sequestration-rate: u10, native-regions: (list), 
        growth-rate: "medium", mature-height-meters: u10, endangered-status: false, 
        registered-by: tx-sender, registration-date: u0 }
      (map-get? species-registry species)
    ))
    (base-rate (get carbon-sequestration-rate species-info))
    ;; Simplified calculation: mature rate * (age/5years)^0.5
    (age-factor (if (> age-in-blocks MILESTONE_1_YEAR) 
      (if (< (/ (* age-in-blocks u100) MILESTONE_5_YEARS) u100)
        (/ (* age-in-blocks u100) MILESTONE_5_YEARS)
        u100
      )
      u10
    ))
  )
    (/ (* base-rate age-factor) u100)
  )
)

;; Check if milestone should be reached based on planting date
(define-private (milestone-due (planted-date uint) (milestone-blocks uint))
  (> (- (get-current-time) planted-date) milestone-blocks)
)

;; Public Functions

;; Register a new tree planter
(define-public (register-planter 
  (name (string-ascii 100))
  (location (string-ascii 100))
  (favorite-species (string-ascii 100))
)
  (let (
    (planter-id (var-get next-planter-id))
    (current-time (get-current-time))
  )
    ;; Check if planter already exists
    (asserts! (is-none (map-get? planters tx-sender)) ERR_ALREADY_EXISTS)
    
    ;; Validate input parameters
    (asserts! (and 
      (> (len name) u0)
      (> (len location) u0)
    ) ERR_INVALID_INPUT)
    
    ;; Register the planter
    (map-set planters tx-sender {
      id: planter-id,
      name: name,
      total-trees-planted: u0,
      total-rewards-earned: u0,
      verification-level: u1,
      reputation-score: u100, ;; Start with base reputation
      favorite-species: favorite-species,
      active-since: current-time,
      location: location,
      trees-alive: u0
    })
    
    ;; Update counter
    (var-set next-planter-id (+ planter-id u1))
    
    (ok planter-id)
  )
)

;; Register a new validator (requires staking)
(define-public (register-validator 
  (name (string-ascii 100))
  (specialization (string-ascii 100))
  (regions (list 5 (string-ascii 50)))
  (staked-amount uint)
)
  (let (
    (validator-id (var-get next-validator-id))
    (current-time (get-current-time))
  )
    ;; Check if validator already exists
    (asserts! (is-none (map-get? validators tx-sender)) ERR_ALREADY_EXISTS)
    
    ;; Check minimum staking requirement
    (asserts! (>= staked-amount VALIDATOR_STAKE_REQUIREMENT) ERR_UNAUTHORIZED)
    
    ;; Validate input parameters
    (asserts! (and 
      (> (len name) u0)
      (> (len specialization) u0)
    ) ERR_INVALID_INPUT)
    
    ;; Register the validator
    (map-set validators tx-sender {
      id: validator-id,
      name: name,
      staked-amount: staked-amount,
      verifications-completed: u0,
      accuracy-rating: u100, ;; Start with perfect rating
      specialization: specialization,
      active-regions: regions,
      validator-since: current-time,
      is-active: true
    })
    
    ;; Update counter
    (var-set next-validator-id (+ validator-id u1))
    
    (ok validator-id)
  )
)

;; Plant a new tree
(define-public (plant-tree 
  (species (string-ascii 100))
  (latitude int)
  (longitude int)
  (photo-hash (string-ascii 64))
  (native-species bool)
  (priority-location bool)
)
  (let (
    (tree-id (var-get next-tree-id))
    (current-time (get-current-time))
    (planter-info (unwrap! (map-get? planters tx-sender) ERR_UNAUTHORIZED))
  )
    ;; Validate coordinates
    (asserts! (valid-coordinates latitude longitude) ERR_INVALID_COORDINATES)
    
    ;; Validate input parameters
    (asserts! (and 
      (> (len species) u0)
      (> (len photo-hash) u0)
    ) ERR_INVALID_INPUT)
    
    ;; Create tree record
    (map-set trees tree-id {
      id: tree-id,
      planter: tx-sender,
      species: species,
      latitude: latitude,
      longitude: longitude,
      planted-date: current-time,
      photo-hash: photo-hash,
      verified: false,
      verification-date: u0,
      validator: none,
      survival-milestones: (list),
      carbon-offset-kg: u0,
      rewards-claimed: u0,
      tree-status: "planted",
      native-species: native-species,
      priority-location: priority-location
    })
    
    ;; Update planter statistics
    (map-set planters tx-sender (merge planter-info {
      total-trees-planted: (+ (get total-trees-planted planter-info) u1)
    }))
    
    ;; Update global counters
    (var-set next-tree-id (+ tree-id u1))
    (var-set total-trees-planted (+ (var-get total-trees-planted) u1))
    
    (ok tree-id)
  )
)

;; Verify a tree planting (only validators)
(define-public (verify-tree-planting (tree-id uint) (approved bool))
  (let (
    (tree-info (unwrap! (map-get? trees tree-id) ERR_NOT_FOUND))
    (validator-info (unwrap! (map-get? validators tx-sender) ERR_NOT_VALIDATOR))
    (current-time (get-current-time))
  )
    ;; Check if caller is an active validator
    (asserts! (get is-active validator-info) ERR_NOT_VALIDATOR)
    
    ;; Check if tree is not already verified
    (asserts! (not (get verified tree-info)) ERR_ALREADY_VERIFIED)
    
    ;; Update tree verification status
    (map-set trees tree-id (merge tree-info {
      verified: approved,
      verification-date: current-time,
      validator: (some tx-sender),
      tree-status: (if approved "verified" "rejected")
    }))
    
    ;; Update validator statistics
    (map-set validators tx-sender (merge validator-info {
      verifications-completed: (+ (get verifications-completed validator-info) u1)
    }))
    
    ;; Update global counter if approved
    (if approved
      (begin
        (var-set total-trees-verified (+ (var-get total-trees-verified) u1))
        ;; Update planter's alive trees count
        (let (
          (planter-info (unwrap! (map-get? planters (get planter tree-info)) ERR_NOT_FOUND))
        )
          (map-set planters (get planter tree-info) (merge planter-info {
            trees-alive: (+ (get trees-alive planter-info) u1)
          }))
        )
      )
      true
    )
    
    (ok approved)
  )
)

;; Update tree milestone (survival tracking)
(define-public (update-tree-milestone 
  (tree-id uint) 
  (milestone-type uint) 
  (photo-hash (string-ascii 64))
)
  (let (
    (tree-info (unwrap! (map-get? trees tree-id) ERR_NOT_FOUND))
    (current-time (get-current-time))
    (planted-date (get planted-date tree-info))
  )
    ;; Check if caller is the planter or a validator
    (asserts! (or 
      (is-eq tx-sender (get planter tree-info))
      (is-some (map-get? validators tx-sender))
    ) ERR_UNAUTHORIZED)
    
    ;; Check if tree is verified and alive
    (asserts! (get verified tree-info) ERR_UNAUTHORIZED)
    (asserts! (not (is-eq (get tree-status tree-info) "dead")) ERR_TREE_DEAD)
    
    ;; Validate milestone timing
    (asserts! (if (is-eq milestone-type u1)
      (milestone-due planted-date MILESTONE_30_DAYS)
      (if (is-eq milestone-type u2)
        (milestone-due planted-date MILESTONE_6_MONTHS)
        (if (is-eq milestone-type u3)
          (milestone-due planted-date MILESTONE_1_YEAR)
          (if (is-eq milestone-type u4)
            (milestone-due planted-date MILESTONE_5_YEARS)
            false
          )
        )
      )
    ) ERR_INVALID_INPUT)
    
    ;; Check if milestone not already recorded
    (asserts! (is-none (index-of? (get survival-milestones tree-info) milestone-type)) 
      ERR_MILESTONE_ALREADY_REACHED)
    
    ;; Add milestone to tree record
    (let (
      (updated-milestones (unwrap! (as-max-len? 
        (append (get survival-milestones tree-info) milestone-type) u4) 
        ERR_INVALID_INPUT))
      (new-carbon-offset (calculate-carbon-offset 
        (get species tree-info) 
        (- current-time planted-date)))
    )
      (map-set trees tree-id (merge tree-info {
        survival-milestones: updated-milestones,
        carbon-offset-kg: new-carbon-offset
      }))
      
      ;; Update global carbon offset
      (var-set total-carbon-offset (+ (var-get total-carbon-offset) new-carbon-offset))
    )
    
    (ok milestone-type)
  )
)

;; Register tree species information
(define-public (register-species 
  (common-name (string-ascii 100))
  (scientific-name (string-ascii 150))
  (carbon-rate uint)
  (regions (list 10 (string-ascii 50)))
  (growth-rate (string-ascii 20))
  (mature-height uint)
  (endangered bool)
)
  (let (
    (current-time (get-current-time))
  )
    ;; Check if species already registered
    (asserts! (is-none (map-get? species-registry common-name)) ERR_ALREADY_EXISTS)
    
    ;; Validate inputs
    (asserts! (and 
      (> (len common-name) u0)
      (> (len scientific-name) u0)
      (> carbon-rate u0)
    ) ERR_INVALID_INPUT)
    
    ;; Register species
    (map-set species-registry common-name {
      scientific-name: scientific-name,
      carbon-sequestration-rate: carbon-rate,
      native-regions: regions,
      growth-rate: growth-rate,
      mature-height-meters: mature-height,
      endangered-status: endangered,
      registered-by: tx-sender,
      registration-date: current-time
    })
    
    (ok true)
  )
)

;; Mark tree as dead (only planter or validator)
(define-public (mark-tree-dead (tree-id uint) (reason (string-ascii 200)))
  (let (
    (tree-info (unwrap! (map-get? trees tree-id) ERR_NOT_FOUND))
  )
    ;; Check if caller is the planter or a validator
    (asserts! (or 
      (is-eq tx-sender (get planter tree-info))
      (is-some (map-get? validators tx-sender))
    ) ERR_UNAUTHORIZED)
    
    ;; Update tree status
    (map-set trees tree-id (merge tree-info {
      tree-status: "dead"
    }))
    
    ;; Update planter's alive trees count
    (let (
      (planter-info (unwrap! (map-get? planters (get planter tree-info)) ERR_NOT_FOUND))
    )
      (if (> (get trees-alive planter-info) u0)
        (map-set planters (get planter tree-info) (merge planter-info {
          trees-alive: (- (get trees-alive planter-info) u1)
        }))
        true
      )
    )
    
    (ok true)
  )
)

;; Read-Only Functions

;; Get complete tree information
(define-read-only (get-tree-details (tree-id uint))
  (map-get? trees tree-id)
)

;; Get planter statistics and information
(define-read-only (get-planter-stats (planter principal))
  (map-get? planters planter)
)

;; Get validator performance metrics
(define-read-only (get-validator-performance (validator principal))
  (map-get? validators validator)
)

;; Get species information
(define-read-only (get-species-info (species (string-ascii 100)))
  (map-get? species-registry species)
)

;; Get trees in a geographic area (simplified)
(define-read-only (get-trees-by-location (lat-zone int) (lng-zone int))
  (default-to (list) (map-get? location-trees { lat-zone: lat-zone, lng-zone: lng-zone }))
)

;; Calculate estimated carbon offset for a tree
(define-read-only (calculate-tree-carbon-offset (tree-id uint))
  (match (map-get? trees tree-id)
    tree-info (let (
      (age (- (get-current-time) (get planted-date tree-info)))
    )
      (calculate-carbon-offset (get species tree-info) age)
    )
    u0
  )
)

;; Get system-wide statistics
(define-read-only (get-system-stats)
  {
    total-trees-planted: (var-get total-trees-planted),
    total-trees-verified: (var-get total-trees-verified),
    total-carbon-offset-kg: (var-get total-carbon-offset),
    next-tree-id: (var-get next-tree-id),
    next-planter-id: (var-get next-planter-id),
    next-validator-id: (var-get next-validator-id)
  }
)

;; Check if user is registered planter
(define-read-only (is-registered-planter (user principal))
  (is-some (map-get? planters user))
)

;; Check if user is active validator
(define-read-only (is-active-validator (user principal))
  (match (map-get? validators user)
    validator-info (get is-active validator-info)
    false
  )
)

;; Get trees planted by specific planter
(define-read-only (get-planter-trees (planter principal))
  ;; This would require additional indexing in a full implementation
  ;; For now, return empty list as placeholder
  (list)
)

;; Check tree survival rate for a planter
(define-read-only (get-planter-survival-rate (planter principal))
  (match (map-get? planters planter)
    planter-info (if (> (get total-trees-planted planter-info) u0)
      (/ (* (get trees-alive planter-info) u100) (get total-trees-planted planter-info))
      u0
    )
    u0
  )
)

;; Get validator accuracy rating
(define-read-only (get-validator-accuracy (validator principal))
  (match (map-get? validators validator)
    validator-info (get accuracy-rating validator-info)
    u0
  )
)

;; title: tree-registry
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

