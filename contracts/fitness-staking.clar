;; FitStake Fitness Staking Contract
;; Stake tokens on fitness goals, lose them if goals unmet

;; Error constants
(define-constant ERR-NOT-AUTHORIZED u100)
(define-constant ERR-GOAL-NOT-FOUND u101)
(define-constant ERR-INSUFFICIENT-STAKE u102)
(define-constant ERR-GOAL-ALREADY-EXISTS u103)
(define-constant ERR-GOAL-EXPIRED u104)
(define-constant ERR-GOAL-NOT-EXPIRED u105)
(define-constant ERR-INVALID-AMOUNT u106)
(define-constant ERR-GOAL-NOT-ACTIVE u107)
(define-constant ERR-ALREADY-CLAIMED u108)
(define-constant ERR-INSUFFICIENT-PROGRESS u109)
(define-constant ERR-INVALID-DURATION u110)
(define-constant ERR-GOAL-COMPLETED u111)

;; Goal status constants
(define-constant GOAL-STATUS-ACTIVE u0)
(define-constant GOAL-STATUS-COMPLETED u1)
(define-constant GOAL-STATUS-FAILED u2)
(define-constant GOAL-STATUS-CLAIMED u3)

;; Goal type constants
(define-constant GOAL-TYPE-STEPS u0)
(define-constant GOAL-TYPE-WORKOUTS u1)
(define-constant GOAL-TYPE-WEIGHT-LOSS u2)
(define-constant GOAL-TYPE-RUNNING u3)
(define-constant GOAL-TYPE-CUSTOM u4)

;; Platform constants
(define-constant MIN-STAKE-AMOUNT u10000000) ;; 10 STX in microSTX
(define-constant MAX-STAKE-AMOUNT u1000000000) ;; 1000 STX in microSTX
(define-constant MIN-GOAL-DURATION u144) ;; 1 day in blocks (~10 min per block)
(define-constant MAX-GOAL-DURATION u52560) ;; ~1 year in blocks
(define-constant SUCCESS-BONUS-PERCENTAGE u10) ;; 10% bonus for goal completion
(define-constant PLATFORM-FEE-PERCENTAGE u5) ;; 5% platform fee on stakes

;; Data variables
(define-data-var platform-owner principal tx-sender)
(define-data-var goal-counter uint u0)
(define-data-var total-staked uint u0)
(define-data-var total-goals-created uint u0)
(define-data-var total-goals-completed uint u0)
(define-data-var platform-fee-pool uint u0)
(define-data-var emergency-pause bool false)

;; Fitness goal structure
(define-map fitness-goals uint {
    creator: principal,
    goal-type: uint,
    title: (string-ascii 100),
    description: (string-ascii 500),
    target-value: uint,
    current-progress: uint,
    stake-amount: uint,
    start-block: uint,
    end-block: uint,
    status: uint,
    created-at: uint,
    evidence-required: bool,
    success-criteria: (string-ascii 200),
    bonus-pool: uint
})

;; User profile structure
(define-map user-profiles principal {
    total-goals: uint,
    completed-goals: uint,
    failed-goals: uint,
    total-staked: uint,
    total-earned: uint,
    reputation-score: uint,
    joined-at: uint,
    is-verified: bool
})

;; Goal progress tracking
(define-map goal-progress { goal-id: uint, update-id: uint } {
    progress-value: uint,
    evidence: (string-ascii 500),
    timestamp: uint,
    verified: bool
})

;; User goal participation
(define-map user-goals principal (list 50 uint))

;; Goal staking details
(define-map goal-stakes uint {
    total-staked: uint,
    participants: uint,
    reward-pool: uint,
    platform-fee: uint
})

;; Progress update counter per goal
(define-map progress-counters uint uint)

;; Emergency pause mechanism
(define-map emergency-contacts principal bool)

;; Goal completion rewards
(define-map completion-rewards uint {
    base-reward: uint,
    bonus-reward: uint,
    total-reward: uint,
    claimed: bool
})

;; Read-only functions
(define-read-only (get-fitness-goal (goal-id uint))
    (map-get? fitness-goals goal-id)
)

(define-read-only (get-user-profile (user principal))
    (map-get? user-profiles user)
)

(define-read-only (get-goal-progress (goal-id uint) (update-id uint))
    (map-get? goal-progress { goal-id: goal-id, update-id: update-id })
)

(define-read-only (get-user-goals (user principal))
    (default-to (list) (map-get? user-goals user))
)

(define-read-only (get-goal-stakes (goal-id uint))
    (map-get? goal-stakes goal-id)
)

(define-read-only (get-platform-stats)
    {
        total-goals: (var-get total-goals-created),
        completed-goals: (var-get total-goals-completed),
        total-staked: (var-get total-staked),
        platform-fee-pool: (var-get platform-fee-pool),
        platform-owner: (var-get platform-owner)
    }
)

(define-read-only (calculate-success-bonus (stake-amount uint))
    (/ (* stake-amount SUCCESS-BONUS-PERCENTAGE) u100)
)

(define-read-only (calculate-platform-fee (amount uint))
    (/ (* amount PLATFORM-FEE-PERCENTAGE) u100)
)

(define-read-only (is-goal-active (goal-id uint))
    (match (map-get? fitness-goals goal-id)
        goal-data (and 
            (is-eq (get status goal-data) GOAL-STATUS-ACTIVE)
            (< stacks-block-height (get end-block goal-data))
        )
        false
    )
)

(define-read-only (is-goal-expired (goal-id uint))
    (match (map-get? fitness-goals goal-id)
        goal-data (>= stacks-block-height (get end-block goal-data))
        false
    )
)

;; Private helper functions
(define-private (update-user-profile-on-creation (user principal) (stake-amount uint))
    (let 
        (
            (current-profile (default-to 
                { total-goals: u0, completed-goals: u0, failed-goals: u0,
                  total-staked: u0, total-earned: u0, reputation-score: u100,
                  joined-at: stacks-block-height, is-verified: false }
                (map-get? user-profiles user)
            ))
        )
        (map-set user-profiles user
            (merge current-profile {
                total-goals: (+ (get total-goals current-profile) u1),
                total-staked: (+ (get total-staked current-profile) stake-amount)
            })
        )
        (ok true)
    )
)

;; Public functions

;; Create a new fitness goal
(define-public (create-fitness-goal 
    (goal-type uint)
    (title (string-ascii 100))
    (description (string-ascii 500))
    (target-value uint)
    (duration uint)
    (stake-amount uint)
    (evidence-required bool)
    (success-criteria (string-ascii 200))
)
    (let 
        (
            (goal-id (+ (var-get goal-counter) u1))
            (creator tx-sender)
            (platform-fee (calculate-platform-fee stake-amount))
            (net-stake (- stake-amount platform-fee))
            (end-block (+ stacks-block-height duration))
        )
        ;; Validate inputs
        (asserts! (not (var-get emergency-pause)) (err ERR-NOT-AUTHORIZED))
        (asserts! (>= stake-amount MIN-STAKE-AMOUNT) (err ERR-INSUFFICIENT-STAKE))
        (asserts! (<= stake-amount MAX-STAKE-AMOUNT) (err ERR-INVALID-AMOUNT))
        (asserts! (>= duration MIN-GOAL-DURATION) (err ERR-INVALID-DURATION))
        (asserts! (<= duration MAX-GOAL-DURATION) (err ERR-INVALID-DURATION))
        (asserts! (<= goal-type GOAL-TYPE-CUSTOM) (err ERR-INVALID-AMOUNT))
        
        ;; Transfer stake from user
        (try! (stx-transfer? stake-amount creator (as-contract tx-sender)))
        
        ;; Create the goal
        (map-set fitness-goals goal-id {
            creator: creator,
            goal-type: goal-type,
            title: title,
            description: description,
            target-value: target-value,
            current-progress: u0,
            stake-amount: net-stake,
            start-block: stacks-block-height,
            end-block: end-block,
            status: GOAL-STATUS-ACTIVE,
            created-at: stacks-block-height,
            evidence-required: evidence-required,
            success-criteria: success-criteria,
            bonus-pool: (calculate-success-bonus net-stake)
        })
        
        ;; Initialize goal stakes
        (map-set goal-stakes goal-id {
            total-staked: net-stake,
            participants: u1,
            reward-pool: net-stake,
            platform-fee: platform-fee
        })
        
        ;; Initialize progress counter
        (map-set progress-counters goal-id u0)
        
        ;; Update user goals list
        (let 
            (
                (current-goals (get-user-goals creator))
            )
            (map-set user-goals creator
                (unwrap! (as-max-len? (append current-goals goal-id) u50) 
                    (err ERR-INVALID-AMOUNT)
                )
            )
        )
        
        ;; Update user profile and platform stats
        (unwrap! (update-user-profile-on-creation creator net-stake) (err ERR-INVALID-AMOUNT))
        (var-set goal-counter goal-id)
        (var-set total-goals-created (+ (var-get total-goals-created) u1))
        (var-set total-staked (+ (var-get total-staked) net-stake))
        (var-set platform-fee-pool (+ (var-get platform-fee-pool) platform-fee))
        
        (ok goal-id)
    )
)

;; Update progress on a fitness goal
(define-public (update-goal-progress 
    (goal-id uint)
    (progress-value uint)
    (evidence (string-ascii 500))
)
    (let 
        (
            (goal-data (unwrap! (map-get? fitness-goals goal-id) (err ERR-GOAL-NOT-FOUND)))
            (update-id (+ (default-to u0 (map-get? progress-counters goal-id)) u1))
        )
        ;; Validate goal and user
        (asserts! (is-eq tx-sender (get creator goal-data)) (err ERR-NOT-AUTHORIZED))
        (asserts! (is-goal-active goal-id) (err ERR-GOAL-NOT-ACTIVE))
        (asserts! (not (var-get emergency-pause)) (err ERR-NOT-AUTHORIZED))
        
        ;; Record progress update
        (map-set goal-progress { goal-id: goal-id, update-id: update-id } {
            progress-value: progress-value,
            evidence: evidence,
            timestamp: stacks-block-height,
            verified: (not (get evidence-required goal-data))
        })
        
        ;; Update goal progress
        (map-set fitness-goals goal-id
            (merge goal-data {
                current-progress: progress-value
            })
        )
        
        ;; Update progress counter
        (map-set progress-counters goal-id update-id)
        
        (ok update-id)
    )
)

;; Claim rewards for completed goal
(define-public (claim-goal-rewards (goal-id uint))
    (let 
        (
            (goal-data (unwrap! (map-get? fitness-goals goal-id) (err ERR-GOAL-NOT-FOUND)))
            (stakes-data (unwrap! (map-get? goal-stakes goal-id) (err ERR-GOAL-NOT-FOUND)))
            (caller tx-sender)
        )
        ;; Validate goal and user
        (asserts! (is-eq caller (get creator goal-data)) (err ERR-NOT-AUTHORIZED))
        (asserts! (is-goal-expired goal-id) (err ERR-GOAL-NOT-EXPIRED))
        (asserts! (not (is-eq (get status goal-data) GOAL-STATUS-CLAIMED)) (err ERR-ALREADY-CLAIMED))
        
        ;; Check if goal was successful
        (let 
            (
                (goal-success (>= (get current-progress goal-data) (get target-value goal-data)))
                (base-reward (get stake-amount goal-data))
                (bonus-reward (if goal-success (get bonus-pool goal-data) u0))
                (total-reward (+ base-reward bonus-reward))
                (new-status (if goal-success GOAL-STATUS-COMPLETED GOAL-STATUS-FAILED))
            )
            
            ;; Update goal status
            (map-set fitness-goals goal-id
                (merge goal-data {
                    status: GOAL-STATUS-CLAIMED
                })
            )
            
            ;; Record completion reward
            (map-set completion-rewards goal-id {
                base-reward: base-reward,
                bonus-reward: bonus-reward,
                total-reward: total-reward,
                claimed: true
            })
            
            ;; Update user profile
            (let 
                (
                    (user-profile (unwrap! (map-get? user-profiles caller) (err ERR-NOT-AUTHORIZED)))
                )
                (map-set user-profiles caller
                    (merge user-profile {
                        completed-goals: (if goal-success 
                            (+ (get completed-goals user-profile) u1)
                            (get completed-goals user-profile)
                        ),
                        failed-goals: (if goal-success 
                            (get failed-goals user-profile)
                            (+ (get failed-goals user-profile) u1)
                        ),
                        total-earned: (+ (get total-earned user-profile) total-reward),
                        reputation-score: (if goal-success 
                            (+ (get reputation-score user-profile) u10)
                            (if (> (get reputation-score user-profile) u10)
                                (- (get reputation-score user-profile) u5)
                                u0
                            )
                        )
                    })
                )
            )
            
            ;; Transfer rewards if goal was successful
            (if goal-success
                (begin
                    (try! (as-contract (stx-transfer? total-reward tx-sender caller)))
                    (var-set total-goals-completed (+ (var-get total-goals-completed) u1))
                    (ok { success: true, reward: total-reward })
                )
                (ok { success: false, reward: u0 })
            )
        )
    )
)

;; Emergency withdraw (with penalty)
(define-public (emergency-withdraw-goal (goal-id uint))
    (let 
        (
            (goal-data (unwrap! (map-get? fitness-goals goal-id) (err ERR-GOAL-NOT-FOUND)))
            (caller tx-sender)
            (penalty-amount (/ (get stake-amount goal-data) u2)) ;; 50% penalty
            (refund-amount (- (get stake-amount goal-data) penalty-amount))
        )
        ;; Validate goal and user
        (asserts! (is-eq caller (get creator goal-data)) (err ERR-NOT-AUTHORIZED))
        (asserts! (is-goal-active goal-id) (err ERR-GOAL-NOT-ACTIVE))
        (asserts! (not (is-eq (get status goal-data) GOAL-STATUS-CLAIMED)) (err ERR-ALREADY-CLAIMED))
        
        ;; Update goal status to failed
        (map-set fitness-goals goal-id
            (merge goal-data {
                status: GOAL-STATUS-FAILED
            })
        )
        
        ;; Update user profile
        (let 
            (
                (user-profile (unwrap! (map-get? user-profiles caller) (err ERR-NOT-AUTHORIZED)))
            )
            (map-set user-profiles caller
                (merge user-profile {
                    failed-goals: (+ (get failed-goals user-profile) u1),
                    reputation-score: (if (> (get reputation-score user-profile) u20)
                        (- (get reputation-score user-profile) u20)
                        u0
                    )
                })
            )
        )
        
        ;; Add penalty to platform fee pool
        (var-set platform-fee-pool (+ (var-get platform-fee-pool) penalty-amount))
        
        ;; Transfer partial refund
        (try! (as-contract (stx-transfer? refund-amount tx-sender caller)))
        
        (ok { refunded: refund-amount, penalty: penalty-amount })
    )
)

;; Platform owner functions
(define-public (set-emergency-pause (pause bool))
    (begin
        (asserts! (is-eq tx-sender (var-get platform-owner)) (err ERR-NOT-AUTHORIZED))
        (var-set emergency-pause pause)
        (ok pause)
    )
)

(define-public (withdraw-platform-fees (amount uint))
    (let 
        (
            (available-fees (var-get platform-fee-pool))
        )
        (asserts! (is-eq tx-sender (var-get platform-owner)) (err ERR-NOT-AUTHORIZED))
        (asserts! (<= amount available-fees) (err ERR-INSUFFICIENT-STAKE))
        
        (try! (as-contract (stx-transfer? amount tx-sender (var-get platform-owner))))
        (var-set platform-fee-pool (- available-fees amount))
        
        (ok amount)
    )
)

;; Additional utility functions
(define-public (increase-goal-stake (goal-id uint) (additional-amount uint))
    (let 
        (
            (goal-data (unwrap! (map-get? fitness-goals goal-id) (err ERR-GOAL-NOT-FOUND)))
            (caller tx-sender)
            (platform-fee (calculate-platform-fee additional-amount))
            (net-additional (- additional-amount platform-fee))
        )
        ;; Validate goal and user
        (asserts! (is-eq caller (get creator goal-data)) (err ERR-NOT-AUTHORIZED))
        (asserts! (is-goal-active goal-id) (err ERR-GOAL-NOT-ACTIVE))
        (asserts! (>= additional-amount u1000000) (err ERR-INVALID-AMOUNT)) ;; Min 1 STX
        
        ;; Transfer additional stake
        (try! (stx-transfer? additional-amount caller (as-contract tx-sender)))
        
        ;; Update goal stake amount
        (map-set fitness-goals goal-id
            (merge goal-data {
                stake-amount: (+ (get stake-amount goal-data) net-additional),
                bonus-pool: (+ (get bonus-pool goal-data) (calculate-success-bonus net-additional))
            })
        )
        
        ;; Update platform stats
        (var-set total-staked (+ (var-get total-staked) net-additional))
        (var-set platform-fee-pool (+ (var-get platform-fee-pool) platform-fee))
        
        (ok net-additional)
    )
)

