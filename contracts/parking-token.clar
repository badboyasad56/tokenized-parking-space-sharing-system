;; parking-token.clar
;; Fungible token for tokenized parking space ownership
;; Enables fractional ownership, revenue sharing, and governance for parking spaces

;; Constants
(define-constant CONTRACT-OWNER tx-sender)
(define-constant ERR-UNAUTHORIZED (err u100))
(define-constant ERR-INSUFFICIENT-BALANCE (err u101))
(define-constant ERR-INVALID-AMOUNT (err u102))
(define-constant ERR-SPACE-NOT-FOUND (err u103))
(define-constant ERR-TOKEN-ALREADY-EXISTS (err u104))
(define-constant ERR-INSUFFICIENT-ALLOWANCE (err u105))
(define-constant ERR-TOKEN-NOT-FOUND (err u106))
(define-constant ERR-INVALID-RECIPIENT (err u107))
(define-constant ERR-SPACE-NOT-TOKENIZED (err u108))
(define-constant ERR-NO-REVENUE-TO-CLAIM (err u109))
(define-constant ERR-INVALID-PERCENTAGE (err u110))
(define-constant ERR-STAKING-NOT-ACTIVE (err u111))
(define-constant ERR-MINIMUM-STAKE-NOT-MET (err u112))

;; Token metadata
(define-constant TOKEN-NAME "ParkSpace Token")
(define-constant TOKEN-SYMBOL "PST")
(define-constant TOKEN-DECIMALS u6)
(define-constant TOKEN-URI u"https://parking-space-platform.com/token-metadata")

;; Platform constants
(define-constant PLATFORM-FEE u5) ;; 5% platform fee
(define-constant MIN-STAKE-AMOUNT u1000000) ;; 1 PST minimum stake
(define-constant STAKING-REWARD-RATE u100) ;; 1% per period
(define-constant GOVERNANCE-THRESHOLD u10000000) ;; 10 PST minimum for proposals
(define-constant MAX-REVENUE-PERCENTAGE u95) ;; Max 95% revenue share to token holders

;; Data Variables
(define-data-var token-total-supply uint u0)
(define-data-var space-counter uint u0)
(define-data-var proposal-counter uint u0)
(define-data-var platform-revenue uint u0)
(define-data-var total-staked uint u0)
(define-data-var staking-active bool true)
(define-data-var governance-active bool true)

;; Data Maps
(define-map token-balances principal uint)
(define-map token-allowances {owner: principal, spender: principal} uint)
(define-map administrators principal bool)

;; Parking space tokenization
(define-map parking-spaces
  uint
  {
    owner: principal,
    location: (string-ascii 200),
    total-tokens: uint,
    tokens-sold: uint,
    token-price: uint,
    revenue-percentage: uint, ;; Percentage of revenue shared with token holders
    total-revenue: uint,
    distributed-revenue: uint,
    active: bool,
    created-block: uint
  }
)

(define-map space-token-holders
  {space-id: uint, holder: principal}
  {
    tokens-owned: uint,
    last-claimed-block: uint,
    total-claimed: uint
  }
)

(define-map space-holders uint (list 100 principal))

;; Revenue tracking
(define-map space-revenue-history
  {space-id: uint, block-height: uint}
  {
    amount: uint,
    source: (string-ascii 50), ;; "reservation", "penalty", "bonus"
    timestamp: uint
  }
)

;; Staking system
(define-map staking-positions
  principal
  {
    amount: uint,
    start-block: uint,
    last-claim-block: uint,
    total-rewards: uint
  }
)

;; Governance system
(define-map governance-proposals
  uint
  {
    proposer: principal,
    title: (string-ascii 100),
    description: (string-ascii 500),
    votes-for: uint,
    votes-against: uint,
    start-block: uint,
    end-block: uint,
    executed: bool,
    proposal-type: (string-ascii 20) ;; "fee-change", "parameter", "upgrade"
  }
)

(define-map proposal-votes {proposal-id: uint, voter: principal} {vote: bool, weight: uint})

;; Initialize contract owner as administrator
(map-set administrators CONTRACT-OWNER true)

;; Private Functions
(define-private (is-administrator (user principal))
  (default-to false (map-get? administrators user))
)

(define-private (calculate-staking-rewards (user principal))
  (match (map-get? staking-positions user)
    position
    (let (
      (blocks-passed (- block-height (get last-claim-block position)))
      (stake-amount (get amount position))
    )
      (if (> blocks-passed u0)
        (/ (* stake-amount STAKING-REWARD-RATE blocks-passed) u10000)
        u0
      )
    )
    u0
  )
)

(define-private (add-to-space-holders (space-id uint) (holder principal))
  (let (
    (current-holders (default-to (list) (map-get? space-holders space-id)))
  )
    (if (is-none (index-of current-holders holder))
      (map-set space-holders space-id
        (unwrap! (as-max-len? (append current-holders holder) u100) false)
      )
      true
    )
  )
)

(define-private (calculate-token-holder-revenue (space-id uint) (holder principal))
  (match (map-get? parking-spaces space-id)
    space
    (match (map-get? space-token-holders {space-id: space-id, holder: holder})
      holder-info
      (let (
        (ownership-percentage (/ (* (get tokens-owned holder-info) u100) (get total-tokens space)))
        (available-revenue (- (get total-revenue space) (get distributed-revenue space)))
        (revenue-share-percentage (get revenue-percentage space))
        (holder-revenue (/ (* available-revenue ownership-percentage revenue-share-percentage) u10000))
      )
        holder-revenue
      )
      u0
    )
    u0
  )
)

;; SIP-010 Implementation
(define-public (transfer (amount uint) (sender principal) (recipient principal) (memo (optional (buff 34))))
  (begin
    (asserts! (or (is-eq tx-sender sender) (is-eq contract-caller sender)) ERR-UNAUTHORIZED)
    (asserts! (not (is-eq sender recipient)) ERR-INVALID-RECIPIENT)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    
    (let (
      (sender-balance (default-to u0 (map-get? token-balances sender)))
    )
      (asserts! (>= sender-balance amount) ERR-INSUFFICIENT-BALANCE)
      
      (map-set token-balances sender (- sender-balance amount))
      (map-set token-balances recipient 
        (+ (default-to u0 (map-get? token-balances recipient)) amount)
      )
      
      (print {action: "transfer", sender: sender, recipient: recipient, amount: amount, memo: memo})
      (ok true)
    )
  )
)

(define-public (get-name)
  (ok TOKEN-NAME)
)

(define-public (get-symbol)
  (ok TOKEN-SYMBOL)
)

(define-public (get-decimals)
  (ok TOKEN-DECIMALS)
)

(define-public (get-balance (who principal))
  (ok (default-to u0 (map-get? token-balances who)))
)

(define-public (get-total-supply)
  (ok (var-get token-total-supply))
)

(define-public (get-token-uri)
  (ok (some TOKEN-URI))
)

;; Allowance functions
(define-public (approve (spender principal) (amount uint))
  (begin
    (asserts! (not (is-eq tx-sender spender)) ERR-INVALID-RECIPIENT)
    (map-set token-allowances {owner: tx-sender, spender: spender} amount)
    (ok true)
  )
)

(define-public (get-allowance (owner principal) (spender principal))
  (ok (default-to u0 (map-get? token-allowances {owner: owner, spender: spender})))
)

(define-public (transfer-from (amount uint) (owner principal) (recipient principal) (memo (optional (buff 34))))
  (let (
    (allowance (default-to u0 (map-get? token-allowances {owner: owner, spender: tx-sender})))
  )
    (asserts! (>= allowance amount) ERR-INSUFFICIENT-ALLOWANCE)
    
    (try! (transfer amount owner recipient memo))
    
    (map-set token-allowances {owner: owner, spender: tx-sender} (- allowance amount))
    (ok true)
  )
)

;; Administrative Functions
(define-public (add-administrator (admin principal))
  (begin
    (asserts! (is-administrator tx-sender) ERR-UNAUTHORIZED)
    (map-set administrators admin true)
    (ok true)
  )
)

(define-public (mint (recipient principal) (amount uint))
  (begin
    (asserts! (is-administrator tx-sender) ERR-UNAUTHORIZED)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    
    (map-set token-balances recipient 
      (+ (default-to u0 (map-get? token-balances recipient)) amount)
    )
    (var-set token-total-supply (+ (var-get token-total-supply) amount))
    
    (print {action: "mint", recipient: recipient, amount: amount})
    (ok true)
  )
)

;; Parking Space Tokenization
(define-public (create-space-token
  (location (string-ascii 200))
  (total-tokens uint)
  (token-price uint)
  (revenue-percentage uint)
)
  (let (
    (space-id (+ (var-get space-counter) u1))
  )
    (asserts! (> total-tokens u0) ERR-INVALID-AMOUNT)
    (asserts! (> token-price u0) ERR-INVALID-AMOUNT)
    (asserts! (and (> revenue-percentage u0) (<= revenue-percentage MAX-REVENUE-PERCENTAGE)) ERR-INVALID-PERCENTAGE)
    
    (map-set parking-spaces space-id {
      owner: tx-sender,
      location: location,
      total-tokens: total-tokens,
      tokens-sold: u0,
      token-price: token-price,
      revenue-percentage: revenue-percentage,
      total-revenue: u0,
      distributed-revenue: u0,
      active: true,
      created-block: block-height
    })
    
    (var-set space-counter space-id)
    
    ;; Mint tokens to contract for sale
    (try! (mint (as-contract tx-sender) total-tokens))
    
    (print {action: "space-tokenized", space-id: space-id, owner: tx-sender, tokens: total-tokens})
    (ok space-id)
  )
)

(define-public (buy-space-tokens (space-id uint) (amount uint))
  (let (
    (space (unwrap! (map-get? parking-spaces space-id) ERR-SPACE-NOT-FOUND))
    (available-tokens (- (get total-tokens space) (get tokens-sold space)))
    (total-cost (* amount (get token-price space)))
    (current-holder-info (map-get? space-token-holders {space-id: space-id, holder: tx-sender}))
  )
    (asserts! (get active space) (err u150))
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (<= amount available-tokens) ERR-INSUFFICIENT-BALANCE)
    
    ;; Transfer STX payment to space owner
    (try! (stx-transfer? total-cost tx-sender (get owner space)))
    
    ;; Transfer tokens from contract to buyer
    (try! (as-contract (transfer amount tx-sender tx-sender none)))
    
    ;; Update space token sales
    (map-set parking-spaces space-id
      (merge space {
        tokens-sold: (+ (get tokens-sold space) amount)
      })
    )
    
    ;; Update token holder info
    (match current-holder-info
      holder-info
      (map-set space-token-holders {space-id: space-id, holder: tx-sender}
        (merge holder-info {
          tokens-owned: (+ (get tokens-owned holder-info) amount)
        })
      )
      (map-set space-token-holders {space-id: space-id, holder: tx-sender} {
        tokens-owned: amount,
        last-claimed-block: block-height,
        total-claimed: u0
      })
    )
    
    ;; Add to space holders list
    (add-to-space-holders space-id tx-sender)
    
    (print {action: "tokens-purchased", space-id: space-id, buyer: tx-sender, amount: amount, cost: total-cost})
    (ok true)
  )
)

(define-public (add-space-revenue (space-id uint) (amount uint) (source (string-ascii 50)))
  (let (
    (space (unwrap! (map-get? parking-spaces space-id) ERR-SPACE-NOT-FOUND))
  )
    (asserts! (is-administrator tx-sender) ERR-UNAUTHORIZED)
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    
    ;; Update space revenue
    (map-set parking-spaces space-id
      (merge space {
        total-revenue: (+ (get total-revenue space) amount)
      })
    )
    
    ;; Record revenue history
    (map-set space-revenue-history {space-id: space-id, block-height: block-height} {
      amount: amount,
      source: source,
      timestamp: block-height
    })
    
    (print {action: "revenue-added", space-id: space-id, amount: amount, source: source})
    (ok true)
  )
)

(define-public (claim-revenue-share (space-id uint))
  (let (
    (claimable-amount (calculate-token-holder-revenue space-id tx-sender))
    (space (unwrap! (map-get? parking-spaces space-id) ERR-SPACE-NOT-FOUND))
    (holder-info (unwrap! (map-get? space-token-holders {space-id: space-id, holder: tx-sender}) ERR-TOKEN-NOT-FOUND))
  )
    (asserts! (> claimable-amount u0) ERR-NO-REVENUE-TO-CLAIM)
    
    ;; Transfer revenue to token holder
    (try! (as-contract (stx-transfer? claimable-amount tx-sender tx-sender)))
    
    ;; Update distributed revenue
    (map-set parking-spaces space-id
      (merge space {
        distributed-revenue: (+ (get distributed-revenue space) claimable-amount)
      })
    )
    
    ;; Update holder claim info
    (map-set space-token-holders {space-id: space-id, holder: tx-sender}
      (merge holder-info {
        last-claimed-block: block-height,
        total-claimed: (+ (get total-claimed holder-info) claimable-amount)
      })
    )
    
    (print {action: "revenue-claimed", space-id: space-id, holder: tx-sender, amount: claimable-amount})
    (ok claimable-amount)
  )
)

;; Staking System
(define-public (stake-tokens (amount uint))
  (let (
    (user-balance (default-to u0 (map-get? token-balances tx-sender)))
    (current-stake (map-get? staking-positions tx-sender))
  )
    (asserts! (var-get staking-active) ERR-STAKING-NOT-ACTIVE)
    (asserts! (>= amount MIN-STAKE-AMOUNT) ERR-MINIMUM-STAKE-NOT-MET)
    (asserts! (>= user-balance amount) ERR-INSUFFICIENT-BALANCE)
    
    ;; Transfer tokens to staking
    (map-set token-balances tx-sender (- user-balance amount))
    
    ;; Update staking position
    (match current-stake
      stake-info
      (map-set staking-positions tx-sender
        (merge stake-info {
          amount: (+ (get amount stake-info) amount)
        })
      )
      (map-set staking-positions tx-sender {
        amount: amount,
        start-block: block-height,
        last-claim-block: block-height,
        total-rewards: u0
      })
    )
    
    (var-set total-staked (+ (var-get total-staked) amount))
    
    (print {action: "tokens-staked", user: tx-sender, amount: amount})
    (ok true)
  )
)

(define-public (claim-staking-rewards)
  (let (
    (rewards (calculate-staking-rewards tx-sender))
    (stake-info (unwrap! (map-get? staking-positions tx-sender) (err u160)))
  )
    (asserts! (> rewards u0) ERR-NO-REVENUE-TO-CLAIM)
    
    ;; Mint reward tokens
    (try! (mint tx-sender rewards))
    
    ;; Update last claim block
    (map-set staking-positions tx-sender
      (merge stake-info {
        last-claim-block: block-height,
        total-rewards: (+ (get total-rewards stake-info) rewards)
      })
    )
    
    (print {action: "staking-rewards-claimed", user: tx-sender, amount: rewards})
    (ok rewards)
  )
)

(define-public (unstake-tokens (amount uint))
  (let (
    (stake-info (unwrap! (map-get? staking-positions tx-sender) (err u161)))
    (staked-amount (get amount stake-info))
  )
    (asserts! (> amount u0) ERR-INVALID-AMOUNT)
    (asserts! (<= amount staked-amount) ERR-INSUFFICIENT-BALANCE)
    
    ;; Claim any pending rewards first
    (let ((rewards (calculate-staking-rewards tx-sender)))
      (if (> rewards u0)
        (unwrap! (claim-staking-rewards) (err u162))
        u0
      )
    )
    
    ;; Return tokens to user balance
    (map-set token-balances tx-sender 
      (+ (default-to u0 (map-get? token-balances tx-sender)) amount)
    )
    
    ;; Update staking position
    (if (is-eq amount staked-amount)
      (map-delete staking-positions tx-sender)
      (map-set staking-positions tx-sender
        (merge stake-info {
          amount: (- staked-amount amount)
        })
      )
    )
    
    (var-set total-staked (- (var-get total-staked) amount))
    
    (print {action: "tokens-unstaked", user: tx-sender, amount: amount})
    (ok true)
  )
)

;; Governance System
(define-public (create-proposal
  (title (string-ascii 100))
  (description (string-ascii 500))
  (proposal-type (string-ascii 20))
)
  (let (
    (proposal-id (+ (var-get proposal-counter) u1))
    (user-balance (default-to u0 (map-get? token-balances tx-sender)))
  )
    (asserts! (var-get governance-active) (err u170))
    (asserts! (>= user-balance GOVERNANCE-THRESHOLD) (err u171))
    
    (map-set governance-proposals proposal-id {
      proposer: tx-sender,
      title: title,
      description: description,
      votes-for: u0,
      votes-against: u0,
      start-block: block-height,
      end-block: (+ block-height u1440), ;; 10 day voting period
      executed: false,
      proposal-type: proposal-type
    })
    
    (var-set proposal-counter proposal-id)
    
    (print {action: "proposal-created", proposal-id: proposal-id, proposer: tx-sender})
    (ok proposal-id)
  )
)

(define-public (vote-on-proposal (proposal-id uint) (vote-for bool))
  (let (
    (proposal (unwrap! (map-get? governance-proposals proposal-id) (err u172)))
    (user-balance (default-to u0 (map-get? token-balances tx-sender)))
    (vote-key {proposal-id: proposal-id, voter: tx-sender})
  )
    (asserts! (< block-height (get end-block proposal)) (err u173))
    (asserts! (> user-balance u0) ERR-INSUFFICIENT-BALANCE)
    (asserts! (is-none (map-get? proposal-votes vote-key)) (err u174))
    
    ;; Record vote
    (map-set proposal-votes vote-key {
      vote: vote-for,
      weight: user-balance
    })
    
    ;; Update proposal vote counts
    (map-set governance-proposals proposal-id
      (merge proposal {
        votes-for: (if vote-for 
                     (+ (get votes-for proposal) user-balance) 
                     (get votes-for proposal)),
        votes-against: (if (not vote-for) 
                         (+ (get votes-against proposal) user-balance) 
                         (get votes-against proposal))
      })
    )
    
    (print {action: "vote-cast", proposal-id: proposal-id, voter: tx-sender, vote: vote-for, weight: user-balance})
    (ok true)
  )
)

;; Read-only Functions
(define-read-only (get-space-info (space-id uint))
  (map-get? parking-spaces space-id)
)

(define-read-only (get-token-holder-info (space-id uint) (holder principal))
  (map-get? space-token-holders {space-id: space-id, holder: holder})
)

(define-read-only (get-staking-info (user principal))
  (map-get? staking-positions user)
)

(define-read-only (get-proposal-info (proposal-id uint))
  (map-get? governance-proposals proposal-id)
)

(define-read-only (get-platform-stats)
  {
    total-supply: (var-get token-total-supply),
    total-spaces: (var-get space-counter),
    platform-revenue: (var-get platform-revenue),
    total-staked: (var-get total-staked),
    active-proposals: (var-get proposal-counter)
  }
)

(define-read-only (is-admin (user principal))
  (is-administrator user)
)

(define-read-only (get-claimable-revenue (space-id uint) (holder principal))
  (calculate-token-holder-revenue space-id holder)
)

(define-read-only (get-claimable-rewards (user principal))
  (calculate-staking-rewards user)
)

