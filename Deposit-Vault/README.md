# Liquidity Pool Protocol

## Overview

The Liquidity Pool Protocol is a decentralized yield-generating vault system built on the Stacks blockchain using Clarity smart contracts. It enables users to deposit SIP-010 compliant tokens into managed pools, earn time-based yield rewards, and withdraw their principal plus accrued interest through a share-based accounting mechanism.

## Core Features

- **Multi-Vault Support**: Create and manage multiple independent liquidity vaults, each with distinct tokens and yield parameters
- **Share-Based Accounting**: Fair distribution mechanism where user shares represent proportional ownership of the vault
- **Time-Based Yield**: Automatic yield calculation based on block height elapsed since last claim
- **Flexible Withdrawals**: Users can withdraw partial or full amounts while maintaining their remaining position
- **Administrative Controls**: Granular permission system for vault management
- **Emergency Safeguards**: Protocol-wide pause mechanism and emergency token recovery functions

## Architecture

### Token Standard

The protocol implements the SIP-010 fungible token trait with the following required functions:
- `transfer`: Transfer tokens between principals
- `get-balance`: Query token balance for an address
- `get-total-supply`: Get total token supply
- `get-decimals`: Get token decimal precision
- `get-name`: Get token name
- `get-symbol`: Get token symbol

### Data Structures

#### Liquidity Vaults Map
Stores vault configuration and state:
- `vault-identifier`: Unique vault ID
- `underlying-token-principal`: SIP-010 token contract address
- `aggregate-deposited-amount`: Total tokens deposited
- `aggregate-issued-shares`: Total shares issued
- `annual-basis-points-rate`: Annual yield rate (basis points)
- `most-recent-rate-adjustment-height`: Block height of last rate change
- `vault-operational-status`: Active/inactive flag
- `minimum-deposit-threshold`: Minimum deposit requirement
- `vault-display-label`: Human-readable vault name

#### Participant Vault Stakes Map
Tracks individual user positions:
- `participant-address`: User's principal address
- `vault-identifier`: Associated vault ID
- `owned-share-quantity`: Number of shares owned
- `initial-stake-block-height`: Block height when position was opened
- `most-recent-yield-claim-height`: Block height of last yield claim

#### Vault Administrator Registry Map
Manages administrative permissions:
- `vault-identifier`: Vault ID
- `administrator-address`: Admin principal address
- `authorization-status`: Permission flag

## Public Functions

### Vault Creation

#### `initialize-liquidity-vault`
Creates a new liquidity vault with specified parameters.

**Parameters:**
- `token-principal`: SIP-010 token contract
- `annual-basis-points`: Annual yield rate (1 basis point = 0.01%)
- `minimum-stake-amount`: Minimum deposit requirement
- `vault-label`: Display name for the vault (max 50 characters)

**Returns:** `(response uint uint)` - Vault identifier on success

**Access:** Contract deployer only

**Validations:**
- Protocol must not be suspended
- Caller must be contract deployer
- Basis points rate must be greater than zero
- Token principal must be a valid standard principal
- Minimum stake must not exceed 1,000,000,000,000,000
- Vault label must be non-empty

### User Operations

#### `stake-tokens-to-vault`
Deposits tokens into a vault and receives proportional shares.

**Parameters:**
- `vault-identifier`: Target vault ID
- `stake-amount`: Amount of tokens to deposit
- `token-principal`: SIP-010 token contract

**Returns:** `(response uint uint)` - Number of shares allocated

**Share Calculation:**
- First deposit: `shares = stake-amount`
- Subsequent deposits: `shares = (stake-amount * current-aggregate-shares) / current-aggregate-deposits`

**Validations:**
- Protocol must not be suspended
- Vault must be operational
- Stake amount must exceed minimum threshold
- Token contract must match vault's registered token
- Calculated shares must be greater than zero

#### `redeem-shares-from-vault`
Withdraws tokens by burning shares, including principal and accrued yield.

**Parameters:**
- `vault-identifier`: Target vault ID
- `shares-to-liquidate`: Number of shares to burn
- `token-principal`: SIP-010 token contract

**Returns:** `(response uint uint)` - Total withdrawal amount (principal + yield)

**Withdrawal Calculation:**
- Principal: `(shares-to-liquidate * aggregate-deposited-amount) / aggregate-issued-shares`
- Yield: Computed based on elapsed blocks since last claim
- Total: `principal + yield`

**Validations:**
- Protocol must not be suspended
- Vault must be operational
- User must have sufficient shares
- Vault must have sufficient balance for withdrawal
- Token contract must match vault's registered token

#### `harvest-accumulated-yield`
Claims accrued yield without withdrawing principal.

**Parameters:**
- `vault-identifier`: Target vault ID
- `token-principal`: SIP-010 token contract

**Returns:** `(response uint uint)` - Yield amount harvested

**Validations:**
- Protocol must not be suspended
- Vault must be operational
- Yield amount must be greater than zero
- Token contract must match vault's registered token

### Administrative Functions

#### `suspend-protocol-operations`
Pauses all protocol operations across all vaults.

**Access:** Contract deployer only

**Effect:** Prevents deposits, withdrawals, and yield claims until resumed

#### `resume-protocol-operations`
Resumes normal protocol operations.

**Access:** Contract deployer only

#### `adjust-vault-yield-rate`
Updates the annual yield rate for a specific vault.

**Parameters:**
- `vault-identifier`: Target vault ID
- `updated-basis-points`: New annual rate in basis points

**Access:** Contract deployer or vault administrator

**Validations:**
- Basis points must be greater than zero
- Vault must exist

#### `grant-vault-administrator-privileges`
Assigns administrative rights to a principal for a specific vault.

**Parameters:**
- `vault-identifier`: Target vault ID
- `new-administrator-address`: Principal to grant rights

**Access:** Contract deployer only

#### `revoke-vault-administrator-privileges`
Removes administrative rights from a principal.

**Parameters:**
- `vault-identifier`: Target vault ID
- `administrator-address`: Principal to revoke rights

**Access:** Contract deployer only

#### `execute-emergency-token-recovery`
Transfers tokens from contract to deployer in emergency situations.

**Parameters:**
- `vault-identifier`: Target vault ID
- `token-principal`: SIP-010 token contract
- `recovery-amount`: Amount to recover

**Access:** Contract deployer only

**Warning:** Use only in emergency scenarios as this bypasses normal accounting

## Read-Only Functions

### `fetch-vault-configuration`
Retrieves complete configuration for a vault.

**Parameters:** `vault-identifier`

**Returns:** `(optional vault-data)` - Vault configuration or none

### `fetch-participant-stake-details`
Retrieves user's position in a specific vault.

**Parameters:**
- `participant-address`: User principal
- `vault-identifier`: Vault ID

**Returns:** `(optional stake-data)` - Stake details or none

### `fetch-total-vault-count`
Returns the total number of vaults created.

**Returns:** `uint` - Vault count

### `check-protocol-suspension-status`
Checks if protocol is currently suspended.

**Returns:** `bool` - Suspension status

### `compute-shares-redemption-value`
Calculates token value for a given number of shares.

**Parameters:**
- `vault-identifier`: Vault ID
- `share-quantity`: Number of shares

**Returns:** `(response uint uint)` - Token value

**Formula:** `(share-quantity * aggregate-deposited-amount) / aggregate-issued-shares`

### `compute-accumulated-yield`
Calculates unclaimed yield for a user's position.

**Parameters:**
- `participant-address`: User principal
- `vault-identifier`: Vault ID

**Returns:** `(response uint uint)` - Yield amount

**Formula:** `(underlying-value * yield-basis-points * elapsed-blocks) / 525,600,000`

**Note:** 525,600,000 represents blocks per year assuming ~10 minute block times

## Error Codes

| Code | Constant | Description |
|------|----------|-------------|
| u100 | ERR-UNAUTHORIZED-ACCESS | Caller lacks required permissions |
| u101 | ERR-FORBIDDEN-OPERATION | Operation not allowed for given context |
| u102 | ERR-INVALID-PARAMETER | Invalid input parameter provided |
| u103 | ERR-INADEQUATE-BALANCE | Insufficient balance for operation |
| u104 | ERR-VAULT-NOT-FOUND | Specified vault does not exist |
| u105 | ERR-INADEQUATE-SHARES | Insufficient shares for operation |
| u106 | ERR-PROTOCOL-SUSPENDED | Protocol operations are paused |
| u107 | ERR-TOKEN-TRANSFER-FAILED | Token transfer operation failed |
| u108 | ERR-SHARES-CALCULATION-FAILED | Share calculation resulted in zero |

## Events

The contract emits events via the `print` function for the following actions:

- `vault-initialized`: New vault created
- `tokens-staked`: User deposited tokens
- `shares-redeemed`: User withdrew tokens
- `yield-harvested`: User claimed yield
- `protocol-suspended`: Protocol paused
- `protocol-resumed`: Protocol resumed
- `yield-rate-adjusted`: Vault rate modified
- `administrator-privileges-granted`: Admin rights granted
- `administrator-privileges-revoked`: Admin rights revoked
- `emergency-recovery-executed`: Emergency withdrawal performed