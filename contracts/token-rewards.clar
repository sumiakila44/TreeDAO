;; TreeDAO - Token Rewards Contract
;; This contract manages TREE token distribution, staking, governance,
;; and reward calculations for the TreeDAO ecosystem

;; Constants
(define-constant CONTRACT_OWNER tx-sender)
(define-constant ERR_UNAUTHORIZED (err u200))
(define-constant ERR_NOT_FOUND (err u201))
(define-constant ERR_ALREADY_EXISTS (err u202))
(define-constant ERR_INVALID_INPUT (err u203))
(define-constant ERR_INSUFFICIENT_BALANCE (err u204))
(define-constant ERR_INSUFFICIENT_STAKED (err u205))
(define-constant ERR_REWARD_ALREADY_CLAIMED (err u206))
(define-constant ERR_INVALID_PROPOSAL (err u207))
(define-constant ERR_VOTING_PERIOD_ENDED (err u208))
(define-constant ERR_ALREADY_VOTED (err u209))

;; Token constants
(define-constant TOKEN_SYMBOL "TREE")
(define-constant TOKEN_NAME "TreeDAO Token")
(define-constant TOTAL_SUPPLY u100000000) ;; 100 million TREE tokens
(define-constant DECIMALS u6) ;; 6 decimal places

;; Reward structure
(define-constant BASE_TREE_REWARD u10000000) ;; 10 TREE tokens (with 6 decimals)
(define-constant NATIVE_SPECIES_BONUS u5000000) ;; 5 TREE bonus
(define-constant PRIORITY_LOCATION_BONUS u3000000) ;; 3 TREE bonus
(define-constant MILESTONE_30_DAY_BONUS u2000000) ;; 2 TREE bonus
(define-constant MILESTONE_6_MONTH_BONUS u3000000) ;; 3 TREE bonus
(define-constant MILESTONE_1_YEAR_BONUS u5000000) ;; 5 TREE bonus
(define-constant MILESTONE_5_YEAR_BONUS u10000000) ;; 10 TREE bonus
(define-constant VALIDATOR_REWARD u1000000) ;; 1 TREE per verification

;; Staking and governance
(define-constant MIN_VALIDATOR_STAKE u1000000000) ;; 1000 TREE tokens
(define-constant STAKING_REWARD_RATE u8) ;; 8% APY
(define-constant BLOCKS_PER_YEAR u52560) ;; Approximate blocks per year
(define-constant VOTING_PERIOD_BLOCKS u10080) ;; ~1 week
(define-constant PROPOSAL_THRESHOLD u1000000000) ;; 1000 TREE to create proposal

;; Data Variables
(define-data-var contract-admin principal CONTRACT_OWNER)
(define-data-var total-supply-in-circulation uint u0)
(define-data-var total-staked uint u0)
(define-data-var next-proposal-id uint u1)
(define-data-var reward-pool-balance uint TOTAL_SUPPLY)

;; Data Maps

;; Token balances - maps principal to token balance
(define-map token-balances
  principal
  uint
)

;; Staking information - maps principal to staking details
(define-map staking-info
  principal
  {
    staked-amount: uint,
    stake-start-block: uint,
    last-reward-claim-block: uint,
    unclaimed-rewards: uint,
    validator-status: bool
  }
)

;; Reward claims tracking - maps tree-id to claim information
(define-map reward-claims
  uint ;; tree-id
  {
    base-reward-claimed: bool,
    species-bonus-claimed: bool,
    location-bonus-claimed: bool,
    milestone-rewards-claimed: (list 4 uint), ;; milestone types claimed
    total-rewards-claimed: uint,
    claimer: principal,
    last-claim-block: uint
  }
)

;; Governance proposals
(define-map governance-proposals
  uint ;; proposal-id
  {
    proposer: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    proposal-type: (string-ascii 50), ;; "parameter-change", "treasury-allocation", etc.
    parameter-name: (optional (string-ascii 50)),
    new-value: (optional uint),
    votes-for: uint,
    votes-against: uint,
    created-at: uint,
    voting-ends-at: uint,
    status: (string-ascii 20), ;; "active", "passed", "rejected", "executed"
    executed: bool
  }
)

;; Voting records - tracks who voted on what
(define-map proposal-votes
  { proposal-id: uint, voter: principal }
  {
    vote: bool, ;; true for "for", false for "against"
    voting-power: uint,
    voted-at: uint
  }
)

;; Transaction history for transparency
(define-map transaction-history
  uint ;; transaction-id
  {
    from: (optional principal),
    to: principal,
    amount: uint,
    transaction-type: (string-ascii 50), ;; "reward", "transfer", "staking", etc.
    block-height: uint,
    tree-id: (optional uint),
    memo: (string-ascii 200)
  }
)

;; Helper counters
(define-data-var next-transaction-id uint u1)

;; Helper Functions

;; Get current block height
(define-private (get-current-time)
  stacks-block-height
)

;; Calculate staking rewards based on time and rate
(define-private (calculate-staking-rewards (staked-amount uint) (blocks-staked uint))
  (let (
    (annual-reward (/ (* staked-amount STAKING_REWARD_RATE) u100))
    (block-reward (/ annual-reward BLOCKS_PER_YEAR))
  )
    (* block-reward blocks-staked)
  )
)

;; Record transaction for transparency
(define-private (record-transaction 
  (from (optional principal))
  (to principal)
  (amount uint)
  (tx-type (string-ascii 50))
  (tree-id (optional uint))
  (memo (string-ascii 200))
)
  (let (
    (tx-id (var-get next-transaction-id))
  )
    (map-set transaction-history tx-id {
      from: from,
      to: to,
      amount: amount,
      transaction-type: tx-type,
      block-height: (get-current-time),
      tree-id: tree-id,
      memo: memo
    })
    (var-set next-transaction-id (+ tx-id u1))
    tx-id
  )
)

;; Internal token transfer function
(define-private (transfer-tokens-internal (from (optional principal)) (to principal) (amount uint))
  (if (is-some from)
    (let (
      (sender (unwrap-panic from))
      (sender-balance (default-to u0 (map-get? token-balances sender)))
    )
      ;; Check sufficient balance
      (asserts! (>= sender-balance amount) ERR_INSUFFICIENT_BALANCE)
      
      ;; Update balances
      (map-set token-balances sender (- sender-balance amount))
      (map-set token-balances to (+ (default-to u0 (map-get? token-balances to)) amount))
      (ok true)
    )
    ;; Minting tokens (from None means minting)
    (begin
      (map-set token-balances to (+ (default-to u0 (map-get? token-balances to)) amount))
      (var-set total-supply-in-circulation (+ (var-get total-supply-in-circulation) amount))
      (ok true)
    )
  )
)

;; Public Functions

;; Claim tree planting reward
(define-public (claim-planting-reward (tree-id uint))
  (let (
    (existing-claim (default-to 
      { base-reward-claimed: false, species-bonus-claimed: false, 
        location-bonus-claimed: false, milestone-rewards-claimed: (list),
        total-rewards-claimed: u0, claimer: tx-sender, last-claim-block: u0 }
      (map-get? reward-claims tree-id)
    ))
    (current-time (get-current-time))
  )
    ;; Check if base reward already claimed
    (asserts! (not (get base-reward-claimed existing-claim)) ERR_REWARD_ALREADY_CLAIMED)
    
    ;; Calculate total reward (simplified - would integrate with tree-registry in full version)
    (let (
      (base-reward BASE_TREE_REWARD)
      (total-reward base-reward)
    )
      ;; Transfer tokens to claimer
      (unwrap-panic (transfer-tokens-internal none tx-sender total-reward))
      
      ;; Update reward claim record
      (map-set reward-claims tree-id (merge existing-claim {
        base-reward-claimed: true,
        total-rewards-claimed: (+ (get total-rewards-claimed existing-claim) total-reward),
        claimer: tx-sender,
        last-claim-block: current-time
      }))
      
      ;; Record transaction
      (record-transaction none tx-sender total-reward "planting-reward" (some tree-id) "Base tree planting reward")
      
      (ok total-reward)
    )
  )
)

;; Claim milestone reward
(define-public (claim-milestone-reward (tree-id uint) (milestone-type uint))
  (let (
    (existing-claim (unwrap! (map-get? reward-claims tree-id) ERR_NOT_FOUND))
    (current-time (get-current-time))
  )
    ;; Check if this milestone reward already claimed
    (asserts! (is-none (index-of? (get milestone-rewards-claimed existing-claim) milestone-type)) 
      ERR_REWARD_ALREADY_CLAIMED)
    
    ;; Calculate milestone reward
    (let (
      (milestone-reward (if (is-eq milestone-type u1)
        MILESTONE_30_DAY_BONUS
        (if (is-eq milestone-type u2)
          MILESTONE_6_MONTH_BONUS
          (if (is-eq milestone-type u3)
            MILESTONE_1_YEAR_BONUS
            (if (is-eq milestone-type u4)
              MILESTONE_5_YEAR_BONUS
              u0
            )
          )
        )
      ))
    )
      (asserts! (> milestone-reward u0) ERR_INVALID_INPUT)
      
      ;; Transfer milestone reward
      (unwrap-panic (transfer-tokens-internal none tx-sender milestone-reward))
      
      ;; Update claim record
      (let (
        (updated-milestones (unwrap! (as-max-len? 
          (append (get milestone-rewards-claimed existing-claim) milestone-type) u4) 
          ERR_INVALID_INPUT))
      )
        (map-set reward-claims tree-id (merge existing-claim {
          milestone-rewards-claimed: updated-milestones,
          total-rewards-claimed: (+ (get total-rewards-claimed existing-claim) milestone-reward),
          last-claim-block: current-time
        }))
      )
      
      ;; Record transaction
      (record-transaction none tx-sender milestone-reward "milestone-reward" (some tree-id) "Tree milestone reward")
      
      (ok milestone-reward)
    )
  )
)

;; Stake tokens for validator status and governance
(define-public (stake-tokens (amount uint))
  (let (
    (current-balance (default-to u0 (map-get? token-balances tx-sender)))
    (current-staking (default-to 
      { staked-amount: u0, stake-start-block: u0, last-reward-claim-block: u0,
        unclaimed-rewards: u0, validator-status: false }
      (map-get? staking-info tx-sender)
    ))
    (current-time (get-current-time))
  )
    ;; Check sufficient balance
    (asserts! (>= current-balance amount) ERR_INSUFFICIENT_BALANCE)
    
    ;; Check minimum amount
    (asserts! (> amount u0) ERR_INVALID_INPUT)
    
    ;; Calculate any unclaimed staking rewards
    (let (
      (unclaimed-rewards (if (> (get staked-amount current-staking) u0)
        (calculate-staking-rewards 
          (get staked-amount current-staking)
          (- current-time (get last-reward-claim-block current-staking))
        )
        u0
      ))
      (new-staked-amount (+ (get staked-amount current-staking) amount))
      (validator-status (>= new-staked-amount MIN_VALIDATOR_STAKE))
    )
      ;; Transfer tokens from balance to staking
      (map-set token-balances tx-sender (- current-balance amount))
      
      ;; Update staking info
      (map-set staking-info tx-sender {
        staked-amount: new-staked-amount,
        stake-start-block: (if (is-eq (get staked-amount current-staking) u0) current-time (get stake-start-block current-staking)),
        last-reward-claim-block: current-time,
        unclaimed-rewards: (+ (get unclaimed-rewards current-staking) unclaimed-rewards),
        validator-status: validator-status
      })
      
      ;; Update global staked amount
      (var-set total-staked (+ (var-get total-staked) amount))
      
      ;; Record transaction
      (record-transaction (some tx-sender) tx-sender amount "staking" none "Token staking")
      
      (ok { staked-amount: new-staked-amount, validator-status: validator-status })
    )
  )
)

;; Unstake tokens (with cooldown consideration)
(define-public (unstake-tokens (amount uint))
  (let (
    (current-staking (unwrap! (map-get? staking-info tx-sender) ERR_NOT_FOUND))
    (current-time (get-current-time))
  )
    ;; Check sufficient staked amount
    (asserts! (>= (get staked-amount current-staking) amount) ERR_INSUFFICIENT_STAKED)
    
    ;; Calculate any unclaimed staking rewards
    (let (
      (unclaimed-rewards (calculate-staking-rewards 
        (get staked-amount current-staking)
        (- current-time (get last-reward-claim-block current-staking))
      ))
      (new-staked-amount (- (get staked-amount current-staking) amount))
      (validator-status (>= new-staked-amount MIN_VALIDATOR_STAKE))
    )
      ;; Transfer tokens back to balance
      (map-set token-balances tx-sender (+ (default-to u0 (map-get? token-balances tx-sender)) amount))
      
      ;; Update staking info
      (map-set staking-info tx-sender {
        staked-amount: new-staked-amount,
        stake-start-block: (get stake-start-block current-staking),
        last-reward-claim-block: current-time,
        unclaimed-rewards: (+ (get unclaimed-rewards current-staking) unclaimed-rewards),
        validator-status: validator-status
      })
      
      ;; Update global staked amount
      (var-set total-staked (- (var-get total-staked) amount))
      
      ;; Record transaction
      (record-transaction none tx-sender amount "unstaking" none "Token unstaking")
      
      (ok { staked-amount: new-staked-amount, validator-status: validator-status })
    )
  )
)

;; Claim staking rewards
(define-public (claim-staking-rewards)
  (let (
    (current-staking (unwrap! (map-get? staking-info tx-sender) ERR_NOT_FOUND))
    (current-time (get-current-time))
  )
    ;; Calculate total rewards
    (let (
      (time-rewards (calculate-staking-rewards 
        (get staked-amount current-staking)
        (- current-time (get last-reward-claim-block current-staking))
      ))
      (total-rewards (+ (get unclaimed-rewards current-staking) time-rewards))
    )
      (asserts! (> total-rewards u0) ERR_INVALID_INPUT)
      
      ;; Transfer rewards
      (unwrap-panic (transfer-tokens-internal none tx-sender total-rewards))
      
      ;; Update staking info
      (map-set staking-info tx-sender (merge current-staking {
        last-reward-claim-block: current-time,
        unclaimed-rewards: u0
      }))
      
      ;; Record transaction
      (record-transaction none tx-sender total-rewards "staking-reward" none "Staking rewards claim")
      
      (ok total-rewards)
    )
  )
)

;; Transfer tokens between users
(define-public (transfer-tokens (recipient principal) (amount uint))
  (let (
    (sender-balance (default-to u0 (map-get? token-balances tx-sender)))
  )
    ;; Check sufficient balance
    (asserts! (>= sender-balance amount) ERR_INSUFFICIENT_BALANCE)
    (asserts! (> amount u0) ERR_INVALID_INPUT)
    
    ;; Transfer tokens
    (unwrap-panic (transfer-tokens-internal (some tx-sender) recipient amount))
    
    ;; Record transaction
    (record-transaction (some tx-sender) recipient amount "transfer" none "Token transfer")
    
    (ok true)
  )
)

;; Create governance proposal
(define-public (create-proposal 
  (title (string-ascii 100))
  (description (string-ascii 500))
  (proposal-type (string-ascii 50))
  (parameter-name (optional (string-ascii 50)))
  (new-value (optional uint))
)
  (let (
    (proposer-balance (+ 
      (default-to u0 (map-get? token-balances tx-sender))
      (get staked-amount 
        (default-to { staked-amount: u0, stake-start-block: u0, last-reward-claim-block: u0,
                     unclaimed-rewards: u0, validator-status: false }
                   (map-get? staking-info tx-sender)))
    ))
    (proposal-id (var-get next-proposal-id))
    (current-time (get-current-time))
  )
    ;; Check proposal threshold
    (asserts! (>= proposer-balance PROPOSAL_THRESHOLD) ERR_UNAUTHORIZED)
    
    ;; Validate inputs
    (asserts! (and 
      (> (len title) u0)
      (> (len description) u0)
    ) ERR_INVALID_INPUT)
    
    ;; Create proposal
    (map-set governance-proposals proposal-id {
      proposer: tx-sender,
      title: title,
      description: description,
      proposal-type: proposal-type,
      parameter-name: parameter-name,
      new-value: new-value,
      votes-for: u0,
      votes-against: u0,
      created-at: current-time,
      voting-ends-at: (+ current-time VOTING_PERIOD_BLOCKS),
      status: "active",
      executed: false
    })
    
    ;; Update proposal counter
    (var-set next-proposal-id (+ proposal-id u1))
    
    (ok proposal-id)
  )
)

;; Vote on governance proposal
(define-public (vote-on-proposal (proposal-id uint) (vote bool))
  (let (
    (proposal (unwrap! (map-get? governance-proposals proposal-id) ERR_NOT_FOUND))
    (current-time (get-current-time))
    (voting-power (+ 
      (default-to u0 (map-get? token-balances tx-sender))
      (get staked-amount 
        (default-to { staked-amount: u0, stake-start-block: u0, last-reward-claim-block: u0,
                     unclaimed-rewards: u0, validator-status: false }
                   (map-get? staking-info tx-sender)))
    ))
  )
    ;; Check voting period
    (asserts! (< current-time (get voting-ends-at proposal)) ERR_VOTING_PERIOD_ENDED)
    
    ;; Check if already voted
    (asserts! (is-none (map-get? proposal-votes { proposal-id: proposal-id, voter: tx-sender })) 
      ERR_ALREADY_VOTED)
    
    ;; Check voting power
    (asserts! (> voting-power u0) ERR_UNAUTHORIZED)
    
    ;; Record vote
    (map-set proposal-votes { proposal-id: proposal-id, voter: tx-sender } {
      vote: vote,
      voting-power: voting-power,
      voted-at: current-time
    })
    
    ;; Update proposal vote counts
    (if vote
      (map-set governance-proposals proposal-id (merge proposal {
        votes-for: (+ (get votes-for proposal) voting-power)
      }))
      (map-set governance-proposals proposal-id (merge proposal {
        votes-against: (+ (get votes-against proposal) voting-power)
      }))
    )
    
    (ok true)
  )
)

;; Read-Only Functions

;; Get token balance
(define-read-only (get-token-balance (holder principal))
  (default-to u0 (map-get? token-balances holder))
)

;; Get staking information
(define-read-only (get-staking-info (staker principal))
  (map-get? staking-info staker)
)

;; Get reward claim status for tree
(define-read-only (get-reward-claim-status (tree-id uint))
  (map-get? reward-claims tree-id)
)

;; Get proposal details
(define-read-only (get-proposal-details (proposal-id uint))
  (map-get? governance-proposals proposal-id)
)

;; Calculate potential reward for tree planting
(define-read-only (calculate-potential-reward (native-species bool) (priority-location bool))
  (let (
    (base-reward BASE_TREE_REWARD)
    (species-bonus (if native-species NATIVE_SPECIES_BONUS u0))
    (location-bonus (if priority-location PRIORITY_LOCATION_BONUS u0))
  )
    (+ base-reward species-bonus location-bonus)
  )
)

;; Get governance voting power
(define-read-only (get-voting-power (voter principal))
  (+ 
    (default-to u0 (map-get? token-balances voter))
    (get staked-amount 
      (default-to { staked-amount: u0, stake-start-block: u0, last-reward-claim-block: u0,
                   unclaimed-rewards: u0, validator-status: false }
                 (map-get? staking-info voter)))
  )
)

;; Get system token statistics
(define-read-only (get-token-stats)
  {
    total-supply: TOTAL_SUPPLY,
    circulating-supply: (var-get total-supply-in-circulation),
    total-staked: (var-get total-staked),
    reward-pool-balance: (var-get reward-pool-balance)
  }
)

;; Check if user is validator
(define-read-only (is-validator (user principal))
  (get validator-status 
    (default-to { staked-amount: u0, stake-start-block: u0, last-reward-claim-block: u0,
                 unclaimed-rewards: u0, validator-status: false }
               (map-get? staking-info user)))
)

;; Get transaction history (simplified)
(define-read-only (get-transaction (tx-id uint))
  (map-get? transaction-history tx-id)
)

;; title: token-rewards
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

