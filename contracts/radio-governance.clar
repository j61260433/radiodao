;; RadioDAO Governance Contract
;; Decentralized governance for community-driven radio programming

;; Error codes
(define-constant ERR-UNAUTHORIZED (err u100))
(define-constant ERR-ALREADY-REGISTERED (err u101))
(define-constant ERR-NOT-REGISTERED (err u102))
(define-constant ERR-INVALID-PROPOSAL (err u103))
(define-constant ERR-PROPOSAL-NOT-FOUND (err u104))
(define-constant ERR-VOTING-CLOSED (err u105))
(define-constant ERR-ALREADY-VOTED (err u106))
(define-constant ERR-INSUFFICIENT-VOTES (err u107))
(define-constant ERR-INVALID-TIME (err u108))

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant VOTING-PERIOD u604800) ;; 7 days in seconds
(define-constant QUORUM-PERCENTAGE u10) ;; 10% quorum requirement
(define-constant MAX-PROPOSAL-LENGTH u500)
(define-constant BLOCKS-PER-DAY u144) ;; Approximate blocks per day

;; Data storage
(define-data-var next-proposal-id uint u1)
(define-data-var station-name (string-ascii 100) "Community Radio Station")
(define-data-var station-frequency (string-ascii 20) "101.5 FM")
(define-data-var registration-open bool true)
(define-data-var total-listeners uint u0)

;; Listener registry
(define-map listeners 
  { address: principal }
  {
    registered-at: uint,
    voting-power: uint,
    total-votes-cast: uint,
    last-vote-proposal: uint
  }
)

;; Proposal data structure
(define-map proposals
  { id: uint }
  {
    proposer: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    proposal-type: (string-ascii 20),
    voting-start: uint,
    voting-end: uint,
    votes-for: uint,
    votes-against: uint,
    executed: bool,
    approved: bool
  }
)

;; Vote tracking
(define-map proposal-votes
  { proposal-id: uint, voter: principal }
  { vote: bool, timestamp: uint }
)

;; Station configuration
(define-map station-config
  { key: (string-ascii 50) }
  { value: (string-ascii 200) }
)

;; Initialize station configuration
(map-set station-config { key: "timezone" } { value: "UTC" })
(map-set station-config { key: "language" } { value: "English" })
(map-set station-config { key: "content-policy" } { value: "Community Guidelines Applied" })

;; Register as a listener
(define-public (register-listener)
  (let (
    (caller tx-sender)
    (current-height stacks-block-height)
  )
    (asserts! (var-get registration-open) ERR-UNAUTHORIZED)
    (asserts! (is-none (map-get? listeners { address: caller })) ERR-ALREADY-REGISTERED)
    
    (map-set listeners 
      { address: caller }
      {
        registered-at: current-height,
        voting-power: u1,
        total-votes-cast: u0,
        last-vote-proposal: u0
      }
    )
    
    (var-set total-listeners (+ (var-get total-listeners) u1))
    (ok true)
  )
)

;; Check if address is registered listener
(define-read-only (is-registered (address principal))
  (is-some (map-get? listeners { address: address }))
)

;; Get listener information
(define-read-only (get-listener-info (address principal))
  (map-get? listeners { address: address })
)

;; Create a new governance proposal
(define-public (create-proposal 
  (title (string-ascii 100))
  (description (string-ascii 500))
  (proposal-type (string-ascii 20))
)
  (let (
    (proposal-id (var-get next-proposal-id))
    (caller tx-sender)
    (current-height stacks-block-height)
    (voting-end (+ current-height VOTING-PERIOD))
  )
    (asserts! (is-registered caller) ERR-NOT-REGISTERED)
    (asserts! (> (len title) u0) ERR-INVALID-PROPOSAL)
    (asserts! (> (len description) u0) ERR-INVALID-PROPOSAL)
    (asserts! (<= (len description) MAX-PROPOSAL-LENGTH) ERR-INVALID-PROPOSAL)
    
    (map-set proposals
      { id: proposal-id }
      {
        proposer: caller,
        title: title,
        description: description,
        proposal-type: proposal-type,
        voting-start: current-height,
        voting-end: voting-end,
        votes-for: u0,
        votes-against: u0,
        executed: false,
        approved: false
      }
    )
    
    (var-set next-proposal-id (+ proposal-id u1))
    (ok proposal-id)
  )
)

;; Vote on a proposal
(define-public (vote-on-proposal (proposal-id uint) (vote-for bool))
  (let (
    (caller tx-sender)
    (current-height stacks-block-height)
    (proposal (unwrap! (map-get? proposals { id: proposal-id }) ERR-PROPOSAL-NOT-FOUND))
    (listener (unwrap! (map-get? listeners { address: caller }) ERR-NOT-REGISTERED))
  )
    (asserts! (>= current-height (get voting-start proposal)) ERR-VOTING-CLOSED)
    (asserts! (<= current-height (get voting-end proposal)) ERR-VOTING-CLOSED)
    (asserts! (is-none (map-get? proposal-votes { proposal-id: proposal-id, voter: caller })) ERR-ALREADY-VOTED)
    
    ;; Record the vote
    (map-set proposal-votes
      { proposal-id: proposal-id, voter: caller }
      { vote: vote-for, timestamp: current-height }
    )
    
    ;; Update proposal vote counts
    (if vote-for
      (map-set proposals
        { id: proposal-id }
        (merge proposal { votes-for: (+ (get votes-for proposal) u1) })
      )
      (map-set proposals
        { id: proposal-id }
        (merge proposal { votes-against: (+ (get votes-against proposal) u1) })
      )
    )
    
    ;; Update listener vote history
    (map-set listeners
      { address: caller }
      (merge listener { 
        total-votes-cast: (+ (get total-votes-cast listener) u1),
        last-vote-proposal: proposal-id
      })
    )
    
    (ok true)
  )
)

;; Execute a proposal if it has passed
(define-public (execute-proposal (proposal-id uint))
  (let (
    (proposal (unwrap! (map-get? proposals { id: proposal-id }) ERR-PROPOSAL-NOT-FOUND))
    (total-votes (+ (get votes-for proposal) (get votes-against proposal)))
    (required-quorum (/ (* (var-get total-listeners) QUORUM-PERCENTAGE) u100))
    (current-height stacks-block-height)
  )
    (asserts! (> current-height (get voting-end proposal)) ERR-VOTING-CLOSED)
    (asserts! (not (get executed proposal)) ERR-INVALID-PROPOSAL)
    (asserts! (>= total-votes required-quorum) ERR-INSUFFICIENT-VOTES)
    
    (let (
      (approved (> (get votes-for proposal) (get votes-against proposal)))
    )
      (map-set proposals
        { id: proposal-id }
        (merge proposal { executed: true, approved: approved })
      )
      
      ;; Apply changes if approved
      (if approved
        (execute-proposal-changes proposal-id (get proposal-type proposal))
        (ok false)
      )
    )
  )
)

;; Internal function to execute proposal changes
(define-private (execute-proposal-changes (proposal-id uint) (proposal-type (string-ascii 20)))
  (if (is-eq proposal-type "station-config")
    (ok true) ;; Configuration changes would be implemented here
    (if (is-eq proposal-type "programming")
      (ok true) ;; Programming changes would be implemented here
      (ok true) ;; Other proposal types
    )
  )
)

;; Get proposal details
(define-read-only (get-proposal (proposal-id uint))
  (map-get? proposals { id: proposal-id })
)

;; Get vote on proposal by voter
(define-read-only (get-vote (proposal-id uint) (voter principal))
  (map-get? proposal-votes { proposal-id: proposal-id, voter: voter })
)

;; Calculate if proposal has reached quorum
(define-read-only (has-quorum (proposal-id uint))
  (let (
    (proposal (unwrap! (map-get? proposals { id: proposal-id }) false))
    (total-votes (+ (get votes-for proposal) (get votes-against proposal)))
    (required-quorum (/ (* (var-get total-listeners) QUORUM-PERCENTAGE) u100))
  )
    (>= total-votes required-quorum)
  )
)

;; Get station information
(define-read-only (get-station-info)
  {
    name: (var-get station-name),
    frequency: (var-get station-frequency),
    total-listeners: (var-get total-listeners),
    registration-open: (var-get registration-open)
  }
)

;; Get governance statistics
(define-read-only (get-governance-stats)
  {
    total-listeners: (var-get total-listeners),
    next-proposal-id: (var-get next-proposal-id),
    quorum-requirement: QUORUM-PERCENTAGE,
    voting-period: VOTING-PERIOD
  }
)

;; Admin function to toggle registration
(define-public (toggle-registration)
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (var-set registration-open (not (var-get registration-open)))
    (ok (var-get registration-open))
  )
)

;; Admin function to update station info
(define-public (update-station-info (name (string-ascii 100)) (frequency (string-ascii 20)))
  (begin
    (asserts! (is-eq tx-sender CONTRACT-OWNER) ERR-UNAUTHORIZED)
    (var-set station-name name)
    (var-set station-frequency frequency)
    (ok true)
  )
)
