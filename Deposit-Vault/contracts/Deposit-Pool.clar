;; Liquidity Pool Protocol - A decentralized yield-generating vault system that enables users to deposit SIP-010 tokens into managed pools, earn time-based yield rewards, and withdraw their principal plus accrued interest through a share-based accounting mechanism

(define-trait sip-010-trait
  (
    (transfer (uint principal principal (optional (buff 34))) (response bool uint))
    (get-balance (principal) (response uint uint))
    (get-total-supply () (response uint uint))
    (get-decimals () (response uint uint))
    (get-name () (response (string-ascii 32) uint))
    (get-symbol () (response (string-ascii 32) uint))
  )
)

(define-constant contract-deployer tx-sender)
(define-constant ERR-UNAUTHORIZED-ACCESS (err u100))
(define-constant ERR-FORBIDDEN-OPERATION (err u101))
(define-constant ERR-INVALID-PARAMETER (err u102))
(define-constant ERR-INADEQUATE-BALANCE (err u103))
(define-constant ERR-VAULT-NOT-FOUND (err u104))
(define-constant ERR-INADEQUATE-SHARES (err u105))
(define-constant ERR-PROTOCOL-SUSPENDED (err u106))
(define-constant ERR-TOKEN-TRANSFER-FAILED (err u107))
(define-constant ERR-SHARES-CALCULATION-FAILED (err u108))

(define-data-var protocol-suspended bool false)
(define-data-var next-vault-identifier uint u0)

(define-map liquidity-vaults
  { vault-identifier: uint }
  {
    underlying-token-principal: principal,
    aggregate-deposited-amount: uint,
    aggregate-issued-shares: uint,
    annual-basis-points-rate: uint,
    most-recent-rate-adjustment-height: uint,
    vault-operational-status: bool,
    minimum-deposit-threshold: uint,
    vault-display-label: (string-ascii 50)
  }
)

(define-map participant-vault-stakes
  { participant-address: principal, vault-identifier: uint }
  {
    owned-share-quantity: uint,
    initial-stake-block-height: uint,
    most-recent-yield-claim-height: uint
  }
)

(define-map vault-administrator-registry
  { vault-identifier: uint, administrator-address: principal }
  { authorization-status: bool }
)

(define-read-only (fetch-vault-configuration (vault-identifier uint))
  (map-get? liquidity-vaults { vault-identifier: vault-identifier })
)

(define-read-only (fetch-participant-stake-details (participant-address principal) (vault-identifier uint))
  (map-get? participant-vault-stakes { participant-address: participant-address, vault-identifier: vault-identifier })
)

(define-read-only (fetch-total-vault-count)
  (var-get next-vault-identifier)
)

(define-read-only (check-protocol-suspension-status)
  (var-get protocol-suspended)
)

(define-read-only (compute-shares-redemption-value (vault-identifier uint) (share-quantity uint))
  (let (
    (vault-configuration (unwrap! (fetch-vault-configuration vault-identifier) ERR-VAULT-NOT-FOUND))
    (aggregate-shares (get aggregate-issued-shares vault-configuration))
    (aggregate-deposits (get aggregate-deposited-amount vault-configuration))
  )
    (if (is-eq aggregate-shares u0)
      (ok u0)
      (ok (/ (* share-quantity aggregate-deposits) aggregate-shares))
    )
  )
)

(define-read-only (compute-accumulated-yield (participant-address principal) (vault-identifier uint))
  (let (
    (stake-details (unwrap! (fetch-participant-stake-details participant-address vault-identifier) ERR-VAULT-NOT-FOUND))
    (vault-configuration (unwrap! (fetch-vault-configuration vault-identifier) ERR-VAULT-NOT-FOUND))
    (participant-shares (get owned-share-quantity stake-details))
    (stake-inception-height (get initial-stake-block-height stake-details))
    (previous-claim-height (get most-recent-yield-claim-height stake-details))
    (yield-basis-points (get annual-basis-points-rate vault-configuration))
    (current-block-height stacks-block-height)
    (elapsed-block-count (- current-block-height previous-claim-height))
  )
    (if (is-eq participant-shares u0)
      (ok u0)
      (let (
        (underlying-value (unwrap! (compute-shares-redemption-value vault-identifier participant-shares) ERR-VAULT-NOT-FOUND))
        (computed-yield (/ (* (* underlying-value yield-basis-points) elapsed-block-count) u525600000))
      )
        (ok computed-yield)
      )
    )
  )
)

(define-private (verify-vault-administrator-privileges (vault-identifier uint) (participant-address principal))
  (default-to false (get authorization-status (map-get? vault-administrator-registry { vault-identifier: vault-identifier, administrator-address: participant-address })))
)

(define-public (initialize-liquidity-vault 
  (token-principal <sip-010-trait>)
  (annual-basis-points uint)
  (minimum-stake-amount uint)
  (vault-label (string-ascii 50))
)
  (let (
    (assigned-vault-identifier (+ (var-get next-vault-identifier) u1))
    (validated-token-principal (contract-of token-principal))
  )
    (asserts! (is-eq tx-sender contract-deployer) ERR-UNAUTHORIZED-ACCESS)
    (asserts! (not (var-get protocol-suspended)) ERR-PROTOCOL-SUSPENDED)
    (asserts! (> annual-basis-points u0) ERR-INVALID-PARAMETER)
    (asserts! (is-standard validated-token-principal) ERR-INVALID-PARAMETER)
    (asserts! (<= minimum-stake-amount u1000000000000000) ERR-INVALID-PARAMETER)
    (asserts! (> (len vault-label) u0) ERR-INVALID-PARAMETER)
    (map-set liquidity-vaults
      { vault-identifier: assigned-vault-identifier }
      {
        underlying-token-principal: validated-token-principal,
        aggregate-deposited-amount: u0,
        aggregate-issued-shares: u0,
        annual-basis-points-rate: annual-basis-points,
        most-recent-rate-adjustment-height: stacks-block-height,
        vault-operational-status: true,
        minimum-deposit-threshold: minimum-stake-amount,
        vault-display-label: vault-label
      }
    )
    (map-set vault-administrator-registry
      { vault-identifier: assigned-vault-identifier, administrator-address: contract-deployer }
      { authorization-status: true }
    )
    (var-set next-vault-identifier assigned-vault-identifier)
    (print {
      notification-type: "vault-initialized",
      vault-identifier: assigned-vault-identifier,
      token-principal: validated-token-principal,
      yield-rate: annual-basis-points,
      initiator: tx-sender
    })
    (ok assigned-vault-identifier)
  )
)

(define-public (stake-tokens-to-vault (vault-identifier uint) (stake-amount uint) (token-principal <sip-010-trait>))
  (let (
    (vault-configuration (unwrap! (fetch-vault-configuration vault-identifier) ERR-VAULT-NOT-FOUND))
    (registered-token-principal (get underlying-token-principal vault-configuration))
    (current-aggregate-deposits (get aggregate-deposited-amount vault-configuration))
    (current-aggregate-shares (get aggregate-issued-shares vault-configuration))
    (minimum-required-deposit (get minimum-deposit-threshold vault-configuration))
    (existing-stake-record (default-to 
      { owned-share-quantity: u0, initial-stake-block-height: stacks-block-height, most-recent-yield-claim-height: stacks-block-height }
      (fetch-participant-stake-details tx-sender vault-identifier)
    ))
    (calculated-share-allocation (if (is-eq current-aggregate-deposits u0)
      stake-amount
      (/ (* stake-amount current-aggregate-shares) current-aggregate-deposits)
    ))
  )
    (asserts! (not (var-get protocol-suspended)) ERR-PROTOCOL-SUSPENDED)
    (asserts! (get vault-operational-status vault-configuration) ERR-VAULT-NOT-FOUND)
    (asserts! (> stake-amount u0) ERR-INVALID-PARAMETER)
    (asserts! (>= stake-amount minimum-required-deposit) ERR-INVALID-PARAMETER)
    (asserts! (> calculated-share-allocation u0) ERR-SHARES-CALCULATION-FAILED)
    (asserts! (is-eq (contract-of token-principal) registered-token-principal) ERR-FORBIDDEN-OPERATION)
    (unwrap! (contract-call? token-principal transfer 
      stake-amount tx-sender (as-contract tx-sender) none) ERR-TOKEN-TRANSFER-FAILED)
    (map-set liquidity-vaults
      { vault-identifier: vault-identifier }
      (merge vault-configuration {
        aggregate-deposited-amount: (+ current-aggregate-deposits stake-amount),
        aggregate-issued-shares: (+ current-aggregate-shares calculated-share-allocation)
      })
    )
    (map-set participant-vault-stakes
      { participant-address: tx-sender, vault-identifier: vault-identifier }
      {
        owned-share-quantity: (+ (get owned-share-quantity existing-stake-record) calculated-share-allocation),
        initial-stake-block-height: (if (is-eq (get owned-share-quantity existing-stake-record) u0) 
          stacks-block-height 
          (get initial-stake-block-height existing-stake-record)),
        most-recent-yield-claim-height: stacks-block-height
      }
    )
    (print {
      notification-type: "tokens-staked",
      participant: tx-sender,
      vault-identifier: vault-identifier,
      staked-amount: stake-amount,
      shares-allocated: calculated-share-allocation
    })
    (ok calculated-share-allocation)
  )
)

(define-public (redeem-shares-from-vault (vault-identifier uint) (shares-to-liquidate uint) (token-principal <sip-010-trait>))
  (let (
    (vault-configuration (unwrap! (fetch-vault-configuration vault-identifier) ERR-VAULT-NOT-FOUND))
    (registered-token-principal (get underlying-token-principal vault-configuration))
    (current-aggregate-deposits (get aggregate-deposited-amount vault-configuration))
    (current-aggregate-shares (get aggregate-issued-shares vault-configuration))
    (participant-stake-record (unwrap! (fetch-participant-stake-details tx-sender vault-identifier) ERR-VAULT-NOT-FOUND))
    (participant-share-balance (get owned-share-quantity participant-stake-record))
    (principal-redemption-amount (unwrap! (compute-shares-redemption-value vault-identifier shares-to-liquidate) ERR-VAULT-NOT-FOUND))
    (accrued-yield-amount (unwrap! (compute-accumulated-yield tx-sender vault-identifier) ERR-VAULT-NOT-FOUND))
    (aggregate-withdrawal-amount (+ principal-redemption-amount accrued-yield-amount))
  )
    (asserts! (not (var-get protocol-suspended)) ERR-PROTOCOL-SUSPENDED)
    (asserts! (get vault-operational-status vault-configuration) ERR-VAULT-NOT-FOUND)
    (asserts! (> shares-to-liquidate u0) ERR-INVALID-PARAMETER)
    (asserts! (>= participant-share-balance shares-to-liquidate) ERR-INADEQUATE-SHARES)
    (asserts! (>= current-aggregate-deposits aggregate-withdrawal-amount) ERR-INADEQUATE-BALANCE)
    (asserts! (is-eq (contract-of token-principal) registered-token-principal) ERR-FORBIDDEN-OPERATION)
    (try! (as-contract (contract-call? token-principal transfer 
      aggregate-withdrawal-amount 
      (as-contract tx-sender) 
      tx-sender 
      none)))
    (map-set liquidity-vaults
      { vault-identifier: vault-identifier }
      (merge vault-configuration {
        aggregate-deposited-amount: (- current-aggregate-deposits principal-redemption-amount),
        aggregate-issued-shares: (- current-aggregate-shares shares-to-liquidate)
      })
    )
    (let ((remaining-share-balance (- participant-share-balance shares-to-liquidate)))
      (if (is-eq remaining-share-balance u0)
        (map-delete participant-vault-stakes { participant-address: tx-sender, vault-identifier: vault-identifier })
        (map-set participant-vault-stakes
          { participant-address: tx-sender, vault-identifier: vault-identifier }
          (merge participant-stake-record {
            owned-share-quantity: remaining-share-balance,
            most-recent-yield-claim-height: stacks-block-height
          })
        )
      )
    )
    (print {
      notification-type: "shares-redeemed",
      participant: tx-sender,
      vault-identifier: vault-identifier,
      shares-liquidated: shares-to-liquidate,
      principal-withdrawn: principal-redemption-amount,
      yield-withdrawn: accrued-yield-amount,
      total-withdrawn: aggregate-withdrawal-amount
    })
    (ok aggregate-withdrawal-amount)
  )
)

(define-public (harvest-accumulated-yield (vault-identifier uint) (token-principal <sip-010-trait>))
  (let (
    (vault-configuration (unwrap! (fetch-vault-configuration vault-identifier) ERR-VAULT-NOT-FOUND))
    (registered-token-principal (get underlying-token-principal vault-configuration))
    (participant-stake-record (unwrap! (fetch-participant-stake-details tx-sender vault-identifier) ERR-VAULT-NOT-FOUND))
    (harvestable-yield-amount (unwrap! (compute-accumulated-yield tx-sender vault-identifier) ERR-VAULT-NOT-FOUND))
  )
    (asserts! (not (var-get protocol-suspended)) ERR-PROTOCOL-SUSPENDED)
    (asserts! (get vault-operational-status vault-configuration) ERR-VAULT-NOT-FOUND)
    (asserts! (> harvestable-yield-amount u0) ERR-INVALID-PARAMETER)
    (asserts! (is-eq (contract-of token-principal) registered-token-principal) ERR-FORBIDDEN-OPERATION)
    (unwrap! (as-contract (contract-call? token-principal transfer 
      harvestable-yield-amount tx-sender tx-sender none)) ERR-TOKEN-TRANSFER-FAILED)
    (map-set participant-vault-stakes
      { participant-address: tx-sender, vault-identifier: vault-identifier }
      (merge participant-stake-record { most-recent-yield-claim-height: stacks-block-height })
    )
    (print {
      notification-type: "yield-harvested",
      participant: tx-sender,
      vault-identifier: vault-identifier,
      yield-amount: harvestable-yield-amount
    })
    (ok harvestable-yield-amount)
  )
)

(define-public (suspend-protocol-operations)
  (begin
    (asserts! (is-eq tx-sender contract-deployer) ERR-UNAUTHORIZED-ACCESS)
    (var-set protocol-suspended true)
    (print { notification-type: "protocol-suspended", administrator: tx-sender })
    (ok true)
  )
)

(define-public (resume-protocol-operations)
  (begin
    (asserts! (is-eq tx-sender contract-deployer) ERR-UNAUTHORIZED-ACCESS)
    (var-set protocol-suspended false)
    (print { notification-type: "protocol-resumed", administrator: tx-sender })
    (ok true)
  )
)

(define-public (adjust-vault-yield-rate (vault-identifier uint) (updated-basis-points uint))
  (let (
    (vault-configuration (unwrap! (fetch-vault-configuration vault-identifier) ERR-VAULT-NOT-FOUND))
    (admin-registry-entry (map-get? vault-administrator-registry { vault-identifier: vault-identifier, administrator-address: tx-sender }))
    (is-admin (default-to false (get authorization-status admin-registry-entry)))
  )
    (asserts! (> updated-basis-points u0) ERR-INVALID-PARAMETER)
    (asserts! (or (is-eq tx-sender contract-deployer) is-admin) ERR-FORBIDDEN-OPERATION)
    (asserts! (is-some (fetch-vault-configuration vault-identifier)) ERR-VAULT-NOT-FOUND)
    (map-set liquidity-vaults
      { vault-identifier: vault-identifier }
      (merge vault-configuration {
        annual-basis-points-rate: updated-basis-points,
        most-recent-rate-adjustment-height: stacks-block-height
      })
    )
    (print {
      notification-type: "yield-rate-adjusted",
      vault-identifier: vault-identifier,
      new-rate: updated-basis-points,
      administrator: tx-sender
    })
    (ok true)
  )
)

(define-public (grant-vault-administrator-privileges (vault-identifier uint) (new-administrator-address principal))
  (let (
    (vault-configuration (unwrap! (fetch-vault-configuration vault-identifier) ERR-VAULT-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender contract-deployer) ERR-UNAUTHORIZED-ACCESS)
    (asserts! (is-standard new-administrator-address) ERR-INVALID-PARAMETER)
    (asserts! (is-some (fetch-vault-configuration vault-identifier)) ERR-VAULT-NOT-FOUND)
    (map-set vault-administrator-registry
      { vault-identifier: vault-identifier, administrator-address: new-administrator-address }
      { authorization-status: true }
    )
    (print { notification-type: "administrator-privileges-granted", vault-identifier: vault-identifier, administrator: new-administrator-address })
    (ok true)
  )
)

(define-public (revoke-vault-administrator-privileges (vault-identifier uint) (administrator-address principal))
  (let (
    (vault-configuration (unwrap! (fetch-vault-configuration vault-identifier) ERR-VAULT-NOT-FOUND))
  )
    (asserts! (is-eq tx-sender contract-deployer) ERR-UNAUTHORIZED-ACCESS)
    (asserts! (is-standard administrator-address) ERR-INVALID-PARAMETER)
    (asserts! (is-some (fetch-vault-configuration vault-identifier)) ERR-VAULT-NOT-FOUND)
    (map-delete vault-administrator-registry { vault-identifier: vault-identifier, administrator-address: administrator-address })
    (print { notification-type: "administrator-privileges-revoked", vault-identifier: vault-identifier, administrator: administrator-address })
    (ok true)
  )
)

(define-public (execute-emergency-token-recovery (vault-identifier uint) (token-principal <sip-010-trait>) (recovery-amount uint))
  (let (
    (validated-token-principal (contract-of token-principal))
  )
    (asserts! (is-eq tx-sender contract-deployer) ERR-UNAUTHORIZED-ACCESS)
    (asserts! (is-standard validated-token-principal) ERR-INVALID-PARAMETER)
    (asserts! (> recovery-amount u0) ERR-INVALID-PARAMETER)
    (unwrap! (as-contract (contract-call? token-principal transfer 
      recovery-amount tx-sender contract-deployer none)) ERR-TOKEN-TRANSFER-FAILED)
    (print { notification-type: "emergency-recovery-executed", amount: recovery-amount, administrator: tx-sender })
    (ok true)
  )
)