# Routr Network (ROUTR)

A fixed-supply ERC-20 token.

| | |
|---|---|
| Name | `Routr Network` |
| Symbol | `ROUTR` |
| Decimals | `18` |
| Total supply | 1,000,000,000 ROUTR = `1000000000000000000000000000` base units |
| Minting | Once, in the constructor, all of it to the deployer (`msg.sender`) |
| Solidity contract | `RoutrToken` (`src/RoutrToken.sol`) |
| Constructor arguments | none |
| Owner / admin | none |

## What the contract does

`RoutrToken` is OpenZeppelin's `ERC20` (v5.4.0) with one addition: a constructor that mints the whole
supply to whoever deploys it. It exposes the standard ERC-20 surface and nothing else:

- `name`, `symbol`, `decimals`, `totalSupply`, `balanceOf`, `allowance`
- `transfer`, `approve`, `transferFrom`
- `TOTAL_SUPPLY`, the supply as a public constant

What it deliberately does not have:

- **No mint.** `_mint` is called once, in the constructor. The supply can never grow.
- **No burn.** Transfers to the zero address revert, so the supply can never shrink either:
  `totalSupply()` is `1000000000000000000000000000` forever.
- **No owner, no roles.** Nothing can be paused, frozen, blocklisted, seized, taxed or upgraded, by
  anyone. A holder's balance moves only when the holder transfers it or a spender the holder approved
  pulls it.
- **No fee on transfer, no rebasing, no transfer hooks.** A transfer of `x` debits exactly `x` and
  credits exactly `x`.
- **No external calls, no ether.** The contract calls no other contract (its runtime code contains
  no `CALL`, `STATICCALL`, `DELEGATECALL`, `CALLCODE`, `CREATE`, `CREATE2` or `SELFDESTRUCT`), has no
  `receive` or `fallback`, and refuses ether.
- **No proxy, no initializer.** The code at the token's address is final.
- **No `permit` (EIP-2612).** It was not asked for. Approvals take a transaction from the holder.

Failures revert with the ERC-6093 custom errors OpenZeppelin v5 uses (`ERC20InsufficientBalance`,
`ERC20InsufficientAllowance`, `ERC20InvalidReceiver`, `ERC20InvalidSpender`, …); successful calls
return `true`.

## Assumptions

1. **"1,000,000,000 with 18 decimals"** means one billion whole tokens, i.e. `10^9 * 10^18 = 10^27`
   base units, which is what `totalSupply()` returns.
2. **"The deployer"** is the `msg.sender` of the contract creation. On the IdentityMD launch that is
   the launch factory, which then pays the whole supply out (see below). Deployed directly from a
   wallet, it is that wallet.
3. **Nothing beyond a plain ERC-20 was requested**, so nothing else was added: no burn, permit,
   votes, snapshots, ownership or recovery function. Each of those is either an extra trust
   assumption or an extra attack surface the brief did not ask for.
4. **Ethereum mainnet** is the target. The build uses solc `0.8.26` with `evm_version = "cancun"`;
   a chain without the Cancun opcodes would need a rebuild with a different `evm_version`.
5. **Launch addresses are not exempted** because there is nothing to exempt them from: the token
   treats the factory, the Uniswap v4 PoolManager, the MerkleDistributor and every other account
   identically, so each launch flow moves exactly the amount it says.

## Deployment parameters

The contract itself takes no parameters: everything is a compile-time constant.

| Parameter | Value | Where it lives |
|---|---|---|
| Name | `Routr Network` | constructor of `RoutrToken` |
| Symbol | `ROUTR` | constructor of `RoutrToken` |
| Decimals | `18` | OpenZeppelin `ERC20` default |
| Supply | `1_000_000_000 * 10 ** 18` | `RoutrToken.TOTAL_SUPPLY` |
| Recipient of the supply | `msg.sender` of the deployment | constructor of `RoutrToken` |

Build settings, which determine the deployed bytecode (`foundry.toml`):

| Setting | Value |
|---|---|
| `solc` | `0.8.26` |
| `evm_version` | `cancun` |
| `optimizer` / `optimizer_runs` | `true` / `200` |
| `bytecode_hash` | `none` |

Runtime size is 1,753 bytes (EIP-170 limit: 24,576).

### The launch, for reference

These values belong to the launch and its manifest step, not to this repository. They are recorded
here only so a reader can see how the supply is expected to leave the deployer. No `launch.json` is
written here; the manifest step writes it.

- Chain: Ethereum (chain id 1). Launch kind: custom token, no application contracts.
- Token: contract `RoutrToken`, name `Routr Network`, symbol `ROUTR`, decimals `18`, constructor
  arguments none, total supply `1000000000000000000000000000`.
- The factory deploys the token, receives the whole supply and pays all of it out:
  - 10% (100,000,000 ROUTR) to the launch's MerkleDistributor for the swarm,
  - 80% (800,000,000 ROUTR, `poolBps = 8000`) seeds the Uniswap v4 pool,
  - 10% (100,000,000 ROUTR) to `remainderTo`, `0xbb85c1b7540d9e7b56f7a595fc1ff7dd07cb0823`.
- Pool: paired with IMD (`0xd34a99bc0f67ae1bbd63c660e6d0b0dd03e263b7`, 18 decimals), fee `12500`
  (1.25%), tick spacing `60`, `initialPrice` `79228162514264337593543950336`; the deployer derives
  the opening price from `initialMarketCapWei = 11734000000000000000000` (11,734 IMD for the whole
  supply).

## After launch

Nothing. The token has no settings, no setters and no owner, so there is nothing to configure,
hand over or renounce after deployment.

## Operational responsibilities

- **Nobody administers the token.** There is no key whose loss or compromise affects it, and no
  one — not the requester, the deployer, the factory or IMD — can change its behaviour or supply.
- **The requester** controls the wallet at `remainderTo`, which receives 10% of the supply at launch.
  Custody of that wallet's key is the requester's alone; the token offers no way to recover or
  reissue tokens if it is lost.
- **Whoever deploys the token directly** (outside the launch) holds the entire supply the moment the
  deployment confirms and is responsible for distributing it.
- **Holders** are responsible for their own transfers and approvals:
  - Transfers are final. Tokens sent to a wrong address, to a contract that cannot move them, or to
    the token contract's own address cannot be recovered by anyone.
  - `approve` overwrites the previous allowance. Changing a non-zero allowance to another non-zero
    value lets the spender race the change and spend both; set it to zero first, or approve only
    the amount a single action needs.
  - An allowance of `type(uint256).max` is never decremented. Grant it only to contracts you trust.
- **Integrators** can treat ROUTR as a standard, non-rebasing, no-fee ERC-20 that returns `bool`
  and reverts on failure. Read `decimals()` rather than assuming 18.
- **The deployer of the launch** is responsible for explorer verification of the deployed bytecode,
  using the build settings above. That is an open item for the launch; nothing in this repository
  deploys, broadcasts or holds a key.

## Building and testing

```sh
forge build
forge test
forge fmt --check
```

The compiler is pinned in `foundry.toml` (`solc = "0.8.26"`). Dependencies are vendored as ordinary
files under `lib/`, so no network and no submodules are needed. Tests read no environment
variables, use no `ffi` and no filesystem access, and do not depend on one another.

To reproduce the verifier's fuzz inputs:

```sh
FOUNDRY_FUZZ_SEED=0x38a80024a9b26498f6255bd8511ee3503e8013bd300f29a4522f5d8a5829fec4 forge test
```

### What the tests cover

`test/RoutrToken.t.sol` (37 tests):

- **Metadata and supply**: name, symbol, decimals, the supply written out in base units, the whole
  supply held by the deployer, exactly one mint event in the constructor, and a CREATE2 deployment of
  the creation code as built (no constructor arguments) from a factory stand-in that ends up holding
  everything.
- **`transfer`**: exact debit and credit, the event, whole-balance, zero-amount and self transfers;
  reverts on insufficient balance, on an empty sender and on the zero address as receiver.
- **`approve` / `transferFrom`**: allowance set and overwritten, exact spending, unlimited
  allowances left untouched; reverts on a zero spender, an allowance too low, an allowance spent
  twice, someone else's allowance, a balance too low (allowance left intact), the zero address as
  receiver, and the deployer trying to pull a holder's balance without approval.
- **Nothing but ERC-20**: thirty common mint, burn, ownership, pause, blocklist, seize, upgrade,
  permit and rescue signatures each fail from the deployer and from strangers and change neither the
  supply nor a holder's balance; ether and unknown selectors are refused; a walk over the reachable
  runtime bytecode finds no call, create, delegatecall or selfdestruct opcode; the runtime fits
  EIP-170.
- **Launch flows**: 10% to a distributor and out again to a claimant, 80% to a pool, 10% to the
  requester, each arriving whole with the factory left at zero; paying out more than the supply
  reverts.
- **Fuzz** (512 runs each): transfers conserve balances and supply; any amount above the balance or
  the allowance reverts with the exact error; `transferFrom` spends exactly the amount; approvals
  never move tokens.

`test/RoutrToken.invariant.t.sol` (2 invariants, 64 runs of 64 calls, `fail_on_revert`): under
random transfers, approvals and pulls among four holders, `totalSupply()` stays fixed and the
holders' balances always sum to it.

## Security notes

The contract was written and reviewed against the pinned `eth-security` checklist. What applies to a
plain token:

| Checklist item | Status |
|---|---|
| Token decimals | 18, from OpenZeppelin's default; stated in the manifest values above |
| Reentrancy | Not reachable: the token makes no external calls and has no hooks or callbacks |
| Access control | No privileged function exists, so there is none to protect |
| Input validation | Zero-address sender, receiver, approver and spender are rejected by `ERC20` |
| Infinite approvals | Standard ERC-20 semantics; documented under holder responsibilities |
| Proxies / upgrades / `delegatecall` | None |
| Signatures (EIP-712) | None; no `permit` |
| Oracles, vaults, MEV | Not applicable: the token holds no funds and reads no prices |
| Arithmetic | Solidity 0.8 checked arithmetic; `unchecked` blocks are OpenZeppelin's own |

Against the Slither detectors the verifier rejects on: no `selfdestruct`, no `transferFrom` of
another token, no initializer or upgrade path, no storage pointers, no shifts, and no
`abi.encodePacked` in `src/`.

Tools run for this work: `forge build`, `forge test` (with the verifier's fuzz seed) and
`forge fmt --check`, all passing, with Foundry 1.5.1 and solc 0.8.26. Slither and Mythril were not
available here and were **not** run. Passing tests are not a security audit.

## Dependencies

Vendored unmodified, as ordinary files:

| Library | Version | Files | Licence |
|---|---|---|---|
| OpenZeppelin Contracts | v5.4.0 | `ERC20.sol`, `IERC20.sol`, `IERC20Metadata.sol`, `Context.sol`, `draft-IERC6093.sol` — only what `RoutrToken` and its tests import | MIT (`lib/openzeppelin-contracts/LICENSE`) |
| forge-std | v1.9.7 | `src/` (tests only) | MIT or Apache-2.0 (`lib/forge-std/LICENSE-*`) |

## Layout

```
foundry.toml                      compiler pin, optimizer, remappings, fuzz and invariant settings
src/RoutrToken.sol                the token
test/RoutrToken.t.sol             unit and fuzz tests
test/RoutrToken.invariant.t.sol   invariant tests and their handler
test/utils/FactoryStub.sol        CREATE2 factory stand-in used by the tests
lib/                              vendored dependencies
```
