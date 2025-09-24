;; FitStake Goal Validation Contract
;; Community-driven validation system for fitness goal completion

;; Error constants
(define-constant ERR-NOT-AUTHORIZED u200)
(define-constant ERR-VALIDATION-NOT-FOUND u201)
(define-constant ERR-ALREADY-VALIDATED u202)
(define-constant ERR-INVALID-VOTE u203)
(define-constant ERR-VALIDATION-CLOSED u204)
(define-constant ERR-INSUFFICIENT-REPUTATION u205)
(define-constant ERR-VALIDATOR-NOT-REGISTERED u206)
(define-constant ERR-INVALID-EVIDENCE u207)
(define-constant ERR-VALIDATION-EXPIRED u208)
(define-constant ERR-GOAL-NOT-FOUND u209)
(define-constant ERR-CONSENSUS-NOT-REACHED u210)

;; Validation constants
(define-constant VALIDATION-PERIOD u1440) ;; 10 days in blocks
(define-constant MIN-VALIDATORS-REQUIRED u3)
(define-constant CONSENSUS-THRESHOLD u70) ;; 70% agreement required
(define-constant MIN-REPUTATION-TO-VALIDATE u50)
(define-constant VALIDATOR-REWARD u1000000) ;; 1 STX reward per validation
(define-constant FALSE-VALIDATION-PENALTY u5000000) ;; 5 STX penalty for false validation

;; Vote types
(define-constant VOTE-APPROVE u1)
(define-constant VOTE-REJECT u2)
(define-constant VOTE-NEEDS-MORE-INFO u3)

;; Validation status
(define-constant STATUS-PENDING u0)
(define-constant STATUS-APPROVED u1)
(define-constant STATUS-REJECTED u2)
(define-constant STATUS-EXPIRED u3)

;; Evidence types
(define-constant EVIDENCE-PHOTO u0)
(define-constant EVIDENCE-VIDEO u1)
(define-constant EVIDENCE-DATA u2)
(define-constant EVIDENCE-WITNESS u3)
(define-constant EVIDENCE-DEVICE u4)

;; Data variables
(define-data-var validation-counter uint u0)
(define-data-var total-validations-created uint u0)
(define-data-var total-validations-completed uint u0)
(define-data-var validator-reward-pool uint u0)
(define-data-var platform-owner principal tx-sender)

;; Validator registration
(define-map validators principal {
    reputation-score: uint,
    total-validations: uint,
    correct-validations: uint,
    total-earnings: uint,
    joined-at: uint,
    is-active: bool,
    specializations: (list 5 uint),
    stake-amount: uint
})

;; Goal validation requests
(define-map goal-validations uint {
    goal-id: uint,
    requester: principal,
    evidence-type: uint,
    evidence-data: (string-ascii 500),
    description: (string-ascii 300),
    created-at: uint,
    expires-at: uint,
    status: uint,
    total-votes: uint,
    approve-votes: uint,
    reject-votes: uint,
    validator-reward: uint
})

;; Individual validator votes
(define-map validator-votes { validation-id: uint, validator: principal } {
    vote: uint,
    comment: (string-ascii 200),
    timestamp: uint,
    confidence-score: uint
})

;; Validation participants
(define-map validation-participants uint (list 20 principal))

;; Validator challenges (for disputed validations)
(define-map validation-challenges uint {
    challenger: principal,
    reason: (string-ascii 300),
    stake-amount: uint,
    challenge-period: uint,
    resolved: bool
})

;; Validator performance metrics
(define-map validator-metrics principal {
    accuracy-rate: uint,
    response-time-avg: uint,
    specialization-scores: (list 5 uint),
    peer-ratings: uint,
    last-activity: uint
})

;; Community reputation system
(define-map community-ratings { validator: principal, rater: principal } {
    rating: uint,
    comment: (string-ascii 100),
    timestamp: uint
})

;; Evidence verification helpers
(define-map evidence-metadata uint {
    hash: (string-ascii 64),
    size: uint,
    timestamp: uint,
    verification-method: (string-ascii 50)
})

;; Read-only functions
(define-read-only (get-validator (validator principal))
    (map-get? validators validator)
)

(define-read-only (get-goal-validation (validation-id uint))
    (map-get? goal-validations validation-id)
)

(define-read-only (get-validator-vote (validation-id uint) (validator principal))
    (map-get? validator-votes { validation-id: validation-id, validator: validator })
)

(define-read-only (get-validation-participants (validation-id uint))
    (default-to (list) (map-get? validation-participants validation-id))
)

(define-read-only (get-validator-metrics (validator principal))
    (map-get? validator-metrics validator)
)

(define-read-only (get-platform-stats)
    {
        total-validations: (var-get total-validations-created),
        completed-validations: (var-get total-validations-completed),
        validator-reward-pool: (var-get validator-reward-pool),
        platform-owner: (var-get platform-owner)
    }
)

(define-read-only (calculate-consensus (validation-id uint))
    (match (map-get? goal-validations validation-id)
        validation-data
        (let 
            (
                (total-votes (get total-votes validation-data))
                (approve-votes (get approve-votes validation-data))
            )
            (if (> total-votes u0)
                (/ (* approve-votes u100) total-votes)
                u0
            )
        )
        u0
    )
)

(define-read-only (is-validation-expired (validation-id uint))
    (match (map-get? goal-validations validation-id)
        validation-data (>= stacks-block-height (get expires-at validation-data))
        true
    )
)

;; Private helper functions
(define-private (update-validator-stats (validator principal) (correct bool))
    (let 
        (
            (validator-data (unwrap! (map-get? validators validator) (err ERR-VALIDATOR-NOT-REGISTERED)))
            (new-total (+ (get total-validations validator-data) u1))
            (new-correct (if correct 
                (+ (get correct-validations validator-data) u1)
                (get correct-validations validator-data)
            ))
        )
        (map-set validators validator
            (merge validator-data {
                total-validations: new-total,
                correct-validations: new-correct,
                reputation-score: (if correct
                    (+ (get reputation-score validator-data) u5)
                    (if (> (get reputation-score validator-data) u10)
                        (- (get reputation-score validator-data) u10)
                        u0
                    )
                )
            })
        )
        
        ;; Update accuracy metrics
        (let 
            (
                (accuracy-rate (/ (* new-correct u100) new-total))
                (current-metrics (default-to 
                    { accuracy-rate: u100, response-time-avg: u0, 
                      specialization-scores: (list u100 u100 u100 u100 u100),
                      peer-ratings: u100, last-activity: stacks-block-height }
                    (map-get? validator-metrics validator)
                ))
            )
            (map-set validator-metrics validator
                (merge current-metrics {
                    accuracy-rate: accuracy-rate,
                    last-activity: stacks-block-height
                })
            )
        )
        
        (ok true)
    )
)

;; Public functions

;; Register as a validator
(define-public (register-validator 
    (stake-amount uint)
    (specializations (list 5 uint))
)
    (let 
        (
            (validator tx-sender)
        )
        ;; Validate stake amount
        (asserts! (>= stake-amount u5000000) (err ERR-INSUFFICIENT-REPUTATION)) ;; Min 5 STX stake
        
        ;; Transfer stake
        (try! (stx-transfer? stake-amount validator (as-contract tx-sender)))
        
        ;; Register validator
        (map-set validators validator {
            reputation-score: u100,
            total-validations: u0,
            correct-validations: u0,
            total-earnings: u0,
            joined-at: stacks-block-height,
            is-active: true,
            specializations: specializations,
            stake-amount: stake-amount
        })
        
        ;; Initialize metrics
        (map-set validator-metrics validator {
            accuracy-rate: u100,
            response-time-avg: u0,
            specialization-scores: (list u100 u100 u100 u100 u100),
            peer-ratings: u100,
            last-activity: stacks-block-height
        })
        
        (ok true)
    )
)

;; Create validation request for goal completion
(define-public (create-goal-validation 
    (goal-id uint)
    (evidence-type uint)
    (evidence-data (string-ascii 500))
    (description (string-ascii 300))
)
    (let 
        (
            (validation-id (+ (var-get validation-counter) u1))
            (requester tx-sender)
            (expires-at (+ stacks-block-height VALIDATION-PERIOD))
        )
        ;; Validate inputs
        (asserts! (<= evidence-type EVIDENCE-DEVICE) (err ERR-INVALID-EVIDENCE))
        
        ;; Create validation request
        (map-set goal-validations validation-id {
            goal-id: goal-id,
            requester: requester,
            evidence-type: evidence-type,
            evidence-data: evidence-data,
            description: description,
            created-at: stacks-block-height,
            expires-at: expires-at,
            status: STATUS-PENDING,
            total-votes: u0,
            approve-votes: u0,
            reject-votes: u0,
            validator-reward: VALIDATOR-REWARD
        })
        
        ;; Initialize participants list
        (map-set validation-participants validation-id (list))
        
        ;; Update counters
        (var-set validation-counter validation-id)
        (var-set total-validations-created (+ (var-get total-validations-created) u1))
        
        (ok validation-id)
    )
)

;; Submit validation vote
(define-public (submit-validation-vote 
    (validation-id uint)
    (vote uint)
    (comment (string-ascii 200))
    (confidence-score uint)
)
    (let 
        (
            (validator tx-sender)
            (validation-data (unwrap! (map-get? goal-validations validation-id) (err ERR-VALIDATION-NOT-FOUND)))
            (validator-data (unwrap! (map-get? validators validator) (err ERR-VALIDATOR-NOT-REGISTERED)))
        )
        ;; Validate voter eligibility
        (asserts! (get is-active validator-data) (err ERR-VALIDATOR-NOT-REGISTERED))
        (asserts! (>= (get reputation-score validator-data) MIN-REPUTATION-TO-VALIDATE) (err ERR-INSUFFICIENT-REPUTATION))
        (asserts! (is-eq (get status validation-data) STATUS-PENDING) (err ERR-VALIDATION-CLOSED))
        (asserts! (not (is-validation-expired validation-id)) (err ERR-VALIDATION-EXPIRED))
        
        ;; Check if already voted
        (asserts! (is-none (map-get? validator-votes { validation-id: validation-id, validator: validator })) (err ERR-ALREADY-VALIDATED))
        
        ;; Validate vote type and confidence
        (asserts! (and (>= vote VOTE-APPROVE) (<= vote VOTE-NEEDS-MORE-INFO)) (err ERR-INVALID-VOTE))
        (asserts! (and (>= confidence-score u1) (<= confidence-score u100)) (err ERR-INVALID-VOTE))
        
        ;; Record vote
        (map-set validator-votes { validation-id: validation-id, validator: validator } {
            vote: vote,
            comment: comment,
            timestamp: stacks-block-height,
            confidence-score: confidence-score
        })
        
        ;; Update validation statistics
        (let 
            (
                (new-total-votes (+ (get total-votes validation-data) u1))
                (new-approve-votes (if (is-eq vote VOTE-APPROVE)
                    (+ (get approve-votes validation-data) u1)
                    (get approve-votes validation-data)
                ))
                (new-reject-votes (if (is-eq vote VOTE-REJECT)
                    (+ (get reject-votes validation-data) u1)
                    (get reject-votes validation-data)
                ))
            )
            (map-set goal-validations validation-id
                (merge validation-data {
                    total-votes: new-total-votes,
                    approve-votes: new-approve-votes,
                    reject-votes: new-reject-votes
                })
            )
        )
        
        ;; Update participants list
        (let 
            (
                (current-participants (get-validation-participants validation-id))
            )
            (map-set validation-participants validation-id
                (unwrap! (as-max-len? (append current-participants validator) u20)
                    (err ERR-INVALID-VOTE)
                )
            )
        )
        
        ;; Check if consensus reached
        (let 
            (
                (consensus-percentage (calculate-consensus validation-id))
                (updated-validation (unwrap! (map-get? goal-validations validation-id) (err ERR-VALIDATION-NOT-FOUND)))
            )
            (if (and 
                    (>= (get total-votes updated-validation) MIN-VALIDATORS-REQUIRED)
                    (or 
                        (>= consensus-percentage CONSENSUS-THRESHOLD)
                        (<= consensus-percentage (- u100 CONSENSUS-THRESHOLD))
                    )
                )
                (begin
                    (unwrap! (finalize-validation validation-id) (err ERR-CONSENSUS-NOT-REACHED))
                    (ok true)
                )
                (ok true)
            )
        )
    )
)

;; Finalize validation when consensus is reached
(define-public (finalize-validation (validation-id uint))
    (let 
        (
            (validation-data (unwrap! (map-get? goal-validations validation-id) (err ERR-VALIDATION-NOT-FOUND)))
            (consensus-percentage (calculate-consensus validation-id))
            (participants (get-validation-participants validation-id))
        )
        ;; Validate finalization conditions
        (asserts! (is-eq (get status validation-data) STATUS-PENDING) (err ERR-VALIDATION-CLOSED))
        (asserts! (>= (get total-votes validation-data) MIN-VALIDATORS-REQUIRED) (err ERR-CONSENSUS-NOT-REACHED))
        
        ;; Determine final status
        (let 
            (
                (final-status (if (>= consensus-percentage CONSENSUS-THRESHOLD)
                    STATUS-APPROVED
                    STATUS-REJECTED
                ))
                (validation-successful (is-eq final-status STATUS-APPROVED))
            )
            ;; Update validation status
            (map-set goal-validations validation-id
                (merge validation-data {
                    status: final-status
                })
            )
            
            ;; Reward validators based on consensus alignment
            (try! (distribute-validator-rewards validation-id final-status participants))
            
            ;; Update platform stats
            (var-set total-validations-completed (+ (var-get total-validations-completed) u1))
            
            (ok final-status)
        )
    )
)

;; Distribute rewards to validators
(define-private (distribute-validator-rewards 
    (validation-id uint) 
    (final-status uint) 
    (participants (list 20 principal))
)
    (let 
        (
            (validation-data (unwrap! (map-get? goal-validations validation-id) (err ERR-VALIDATION-NOT-FOUND)))
            (base-reward VALIDATOR-REWARD)
        )
        (fold distribute-single-reward participants (ok u0))
    )
)

(define-private (distribute-single-reward 
    (validator principal) 
    (previous-result (response uint uint))
)
    (match previous-result
        success-value
        (let 
            (
                (validator-data (unwrap! (map-get? validators validator) (err ERR-VALIDATOR-NOT-REGISTERED)))
            )
            ;; Award base reward and update stats
            (map-set validators validator
                (merge validator-data {
                    total-earnings: (+ (get total-earnings validator-data) VALIDATOR-REWARD)
                })
            )
            
            ;; Transfer reward
            (try! (as-contract (stx-transfer? VALIDATOR-REWARD tx-sender validator)))
            
            (ok (+ success-value VALIDATOR-REWARD))
        )
        error-value (err error-value)
    )
)

;; Challenge a validation result
(define-public (challenge-validation 
    (validation-id uint)
    (reason (string-ascii 300))
    (stake-amount uint)
)
    (let 
        (
            (challenger tx-sender)
            (validation-data (unwrap! (map-get? goal-validations validation-id) (err ERR-VALIDATION-NOT-FOUND)))
        )
        ;; Validate challenge conditions
        (asserts! (not (is-eq (get status validation-data) STATUS-PENDING)) (err ERR-VALIDATION-CLOSED))
        (asserts! (>= stake-amount u10000000) (err ERR-INSUFFICIENT-REPUTATION)) ;; Min 10 STX stake
        
        ;; Transfer challenge stake
        (try! (stx-transfer? stake-amount challenger (as-contract tx-sender)))
        
        ;; Create challenge
        (map-set validation-challenges validation-id {
            challenger: challenger,
            reason: reason,
            stake-amount: stake-amount,
            challenge-period: (+ stacks-block-height u1440), ;; 10 days
            resolved: false
        })
        
        (ok true)
    )
)

;; Rate a validator's performance
(define-public (rate-validator 
    (validator principal)
    (rating uint)
    (comment (string-ascii 100))
)
    (let 
        (
            (rater tx-sender)
        )
        ;; Validate rating
        (asserts! (and (>= rating u1) (<= rating u5)) (err ERR-INVALID-VOTE))
        (asserts! (is-some (map-get? validators validator)) (err ERR-VALIDATOR-NOT-REGISTERED))
        
        ;; Record rating
        (map-set community-ratings { validator: validator, rater: rater } {
            rating: rating,
            comment: comment,
            timestamp: stacks-block-height
        })
        
        (ok true)
    )
)

;; Expire old validations
(define-public (expire-validation (validation-id uint))
    (let 
        (
            (validation-data (unwrap! (map-get? goal-validations validation-id) (err ERR-VALIDATION-NOT-FOUND)))
        )
        ;; Check if validation is expired and pending
        (asserts! (is-eq (get status validation-data) STATUS-PENDING) (err ERR-VALIDATION-CLOSED))
        (asserts! (is-validation-expired validation-id) (err ERR-VALIDATION-EXPIRED))
        
        ;; Update status to expired
        (map-set goal-validations validation-id
            (merge validation-data {
                status: STATUS-EXPIRED
            })
        )
        
        (ok true)
    )
)

;; Platform owner functions
(define-public (add-validator-rewards (amount uint))
    (begin
        (asserts! (is-eq tx-sender (var-get platform-owner)) (err ERR-NOT-AUTHORIZED))
        (try! (stx-transfer? amount tx-sender (as-contract tx-sender)))
        (var-set validator-reward-pool (+ (var-get validator-reward-pool) amount))
        (ok amount)
    )
)

;; Emergency deactivate validator
(define-public (deactivate-validator (validator principal))
    (let 
        (
            (validator-data (unwrap! (map-get? validators validator) (err ERR-VALIDATOR-NOT-REGISTERED)))
        )
        (asserts! (is-eq tx-sender (var-get platform-owner)) (err ERR-NOT-AUTHORIZED))
        
        (map-set validators validator
            (merge validator-data {
                is-active: false
            })
        )
        
        (ok true)
    )
)

