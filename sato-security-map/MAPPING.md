# SATO — Contract Security Mapping

**Target:** `SatoHook` — `0x0000f07d2B5F1Ddf3244b8780F972f306EFd2888`
**Chain:** Ethereum mainnet (chainId 1)
**As of:** block `25,761,147` · 2026-08-15
**Purpose:** Expand the single handed-over address into the *complete* graph an auditor needs — everything the target leans on (downstream) and everything that holds power over it (upstream) — resolved through proxies to real code, with live on-chain state recorded beside the code. This is a mapping, not an exploitability assessment.

Source for every contract reached is in [`contracts/`](contracts/); machine-readable graph in [`graph.json`](graph.json); raw on-chain reads in [`evidence/`](evidence/).

---

## 0. TL;DR — the two directions traced

The address handed over is a **Uniswap v4 hook**, not the token. It is the sole counterparty of a logarithmic ETH bonding curve and **holds ~1,233.7 ETH**. The token it prices, `sato`, is a *separate* ERC-20 contract. That separation is the whole game here, so both directions were traced.

**Downstream (what the target leans on):** Uniswap v4 `PoolManager` (canonical), the `SatoToken` ERC-20, an embedded bespoke `Curve` library over standard `prb-math`, and the one ETH/SATO pool it governs. The graph is small and stops growing quickly. Everything reached is **verified source** — no unverified/opaque contract sits in the target's dependency path.

**Upstream (who holds power over the target's value) — the direction that hides the worst cases:**

| Authority | Can it move SATO value? | Live status |
|---|---|---|
| **SatoHook** (mint/burn SATO) | Yes — unlimited mint & burn | Controlled by **no one**: immutable, no admin, no upgrade, no withdraw. Operator-free claim holds. |
| **SatoToken.DEPLOYER** (`0xc1d3…c3ec`, EOA) | Could once set the minter | **SPENT** — minter already locked to the hook; `setMinter` now reverts `MinterAlreadySet`. |
| **SatoFaucet.SIGNER** (`0x3e02…c4c2`, EOA) | Signs releases of faucet SATO | **LIVE but capped** to the faucet's own **1,000 SATO** (1 per address). No approval to pull more; not the minter. |
| **Uniswap governance** (timelock + fee controller) | Set ≤0.1% protocol fee; swap fee controller | LIVE, canonical Uniswap. **Cannot** mint SATO or drain the hook's ETH. |

**The specific worst-case the brief warned about — a separate contract holding a secret key and permission to sell the token cheaply — was found in shape but neutered in reach.** The deployer built a `SatoFaucet` that dispenses SATO on an off-chain **`SIGNER`'s** signature. But (a) it only ever moves its *own* 1,000-SATO balance via `transfer`, (b) it holds no allowance to pull SATO from anyone, and (c) it is not the minter. So the signer key's blast radius is 1,000 SATO, not the 1,233 ETH reserve. **The path from any secret key to the ETH reserve is closed because the mint authority is locked to admin-less code.** Verify that locking yourself: it is the load-bearing fact.

---

## 1. The target — `SatoHook`

`0x0000f07d2B5F1Ddf3244b8780F972f306EFd2888` · [`contracts/project/SatoHook.sol`](contracts/project/SatoHook.sol)

- **What it is:** a Uniswap v4 hook whose address bits encode `beforeInitialize | beforeAddLiquidity | beforeSwap | beforeSwapReturnDelta`. It takes over the entire swap via `BeforeSwapDelta` and acts as counterparty:
  - **Buy (ETH→SATO):** mints SATO to the PoolManager via the forward curve `K·(1−e^(−eth/S))`, takes the buyer's ETH into its own reserve, skims a 0.3% fee.
  - **Sell (SATO→ETH):** burns the seller's SATO, pays ETH from its reserve via the inverse curve `S·ln((K−T+in)/(K−T))`, skims 0.3%.
  - `beforeAddLiquidity` **reverts forever** → the pool can never hold AMM liquidity; the hook is the only market maker.
- **Locked parameters (constants):** `K_SUPPLY = 21,000,000e18`, `S = 500 ETH`, `MAX_BUY_WEI = 5 ETH`, `POOL_FEE = 3000` (0.3%), `COOLDOWN_BLOCKS = 1`, `ENTROPY_BLOCKS = 100`, self-deprecation at 99% of K.
- **Immutables (verified live):** `POOL_MANAGER = 0x0000…08A90`, `SATO_TOKEN = 0x829f…7f09`, `ETH_CURRENCY = 0x0`, `SATO_CURRENCY = 0x829f…7f09`, `GENESIS_BLOCK = 25015094`, `GENESIS_HASH = 0xdbb34f…79f4`.
- **Privileged surface:** **none.** No `Ownable`, no admin, no upgrade, no pause, no withdraw. The full external selector set is the IHooks interface plus view getters — there is no function that lets anyone extract ETH except the curve's sell path. This matches the project's manifesto (stored on-chain, readable via `philosophy()`): *"code that runs without an operator … the contract that exists at block zero is the contract that will exist forever."*
- **Deployment:** CREATE2 via the canonical Arachnid singleton factory `0x4e59…4956c` (vanity-mined for the permission bits), by EOA `0xc1d3…c3ec`, block 25015094.
- **Value at risk it custodies:** **1,233.73 ETH** (see §4).

**Trust relationships out of the hook:**
- It **trusts the PoolManager** as its only caller (`onlyPoolManager` on every entrypoint) and as escrow for `sync/settle/take`. This is the standard v4 counterparty relationship, not a project-specific grant.
- It **holds mint/burn authority over SatoToken** — so the hook is itself the top upstream authority over the token. That authority is broad: mint-to-any-address **and burn-from-any-holder** (see §2.2 and §3).
- **The identity used for cooldown/entropy is self-declared, not manager-vouched.** `beforeSwap` ignores the authenticated caller (the router) and reads `swapper` from `hookData` via `abi.decode` (`SatoHook.sol:263`); the PoolManager does not attest to it. The same-block sell cooldown (`:393`) and the historical entropy multiplier (`:356`→`:436`) key off this spoofable field. Not an authority over value, but a trust boundary worth labelling precisely rather than treating as PoolManager-backed.

---

## 2. Downstream — everything the target leans on

The dependency graph is deliberately shallow. It stopped growing after one hop of real external contracts.

### 2.1 Uniswap v4 `PoolManager` — `0x000000000004444c5dc75cB358380D2e3dE08A90`
- **Canonical** mainnet v4 singleton; verified as `PoolManager` (same compiler `v0.8.26`). **Not a proxy** — the running code is the code.
- The hook calls `sync`, `settle`, `settle{value}`, `take`, and `SATO_TOKEN.mint(poolManager,…)` against it, and receives `beforeInitialize`/`beforeAddLiquidity`/`beforeSwap` callbacks from it.
- **Its own authorities (resolved to live values):** `owner()` = `0x1a9c8182c09f50c8318d769245bea52c32be35bc` (Uniswap governance timelock); `protocolFeeController()` = `0x89a5d5bf00a27d55c02951e49078a5c5771051db`. These control shared infra only (see §3, item 4). v4 has **no pause**.

### 2.2 `SatoToken` — `0x829f4b62eebe12af653b4dd4ffc480966f7d7f09`
[`contracts/project/SatoToken.sol`](contracts/project/SatoToken.sol) · verified · not a proxy
- Plain OpenZeppelin ERC-20 (`name/symbol = "sato"`, 18 decimals). Runtime bytecode = standard OZ transfer/approve/transferFrom + a minter-gated `mint`/`burn`. **No owner, no pause, no blacklist, no fee-on-transfer, no upgrade, no transfer hooks** — a vanilla token with no callbacks, which is why the approval surface (§5.3) is inert to third parties.
- **`minter` (verified live) = `0x0000f07d…2888` = the hook.** Set once by `DEPLOYER` and locked; `setMinter` reverts thereafter (`MinterAlreadySet`).
- **The minter role is broader than "mint":** `burn(address from, uint256 amount)` (`SatoToken.sol:69-72`) calls `_burn(from, …)` with an **arbitrary `from`** — the minter can destroy **any holder's** SATO. The hook's fixed code only ever calls `burn(address(this), satoIn)` during sells, so this reach is **dormant**, but the token-layer authority the minter holds is *mint-to-anyone + burn-from-any-holder*. It is safe here **only** because the minter is the immutable, admin-less hook that never invokes the broad form — it would be catastrophic if `minter` were ever a mutable/controllable contract.
- `DEPLOYER = 0xc1d3…c3ec` (the same EOA that deployed the hook).
- `RESTRICTIONS_FORBIDDEN = true`, `GENESIS_BLOCK = 25015094`.

### 2.3 `Curve` library (embedded) — [`contracts/project/Curve.sol`](contracts/project/Curve.sol)
- Bespoke fixed-point math (`mintFor`, `burnFor`, `marginalPrice`, `ethAt`) built on `prb-math` `UD60x18` `exp`/`ln`. Inlined into the hook's bytecode — no external call, no separate address. Bespoke code, but self-contained; the only shared building block underneath is prb-math.

### 2.4 `prb-math UD60x18` (embedded) & OZ ERC-20 (embedded)
- Standard, widely-used libraries, compiled into the hook and token respectively. Included in the verified source tree; no separate deployed address; nothing altered relative to their public originals in the parts exercised (see §5.4).

### 2.5 The bonding-curve pool (inside the PoolManager)
- `poolId = 0xf11e374fcd9300b0f8729e2b96506a6a7030200ce3fc858ec6ea7d5adaf8a259`, key = `{currency0: ETH(0x0), currency1: SATO, fee: 3000, tickSpacing: 60, hooks: SatoHook}`, initialized at block 25015097.
- **Live state:** `liquidity = 0`, `protocolFee = 0`, `lpFee = 3000`, `sqrtPriceX96 = 16236941611222525911420294830250` (tick 106459, i.e. the init price, never moved because the AMM never swaps). **Genuine and behaving exactly as designed** — zero AMM liquidity, hook is the sole counterparty.

---

## 3. Upstream — who holds power over the target (the direction that hides the worst cases)

Every entity that can mint SATO, move it, drain the hook's ETH, or change the rules — even if the target's own code never names it.

**1. The hook itself — the top mint authority.** SATO can only be created or destroyed by the hook (`SatoToken.mint`/`burn` are `onlyMinter`, minter = hook). **That role is broad — mint to any address *and burn from any holder's balance* (`SatoToken.sol:69-72`, arbitrary `from`).** The hook never exercises the burn-from-anyone form (its code only burns its own balance mid-sell), so the reach is dormant; but the authority exists at the token layer and would be catastrophic if the minter were ever a mutable contract. Here it is frozen to admin-less, immutable code with **no admin/owner/upgrade/withdraw** — so the single most powerful authority over the token is controlled by no key at all. *This is the fact the whole security posture rests on; §2.2's live minter read is the proof.*

**2. `SatoToken.DEPLOYER` — `0xc1d3…c3ec` (EOA, holds 2.14 ETH).** Had a one-shot `setMinter`. **Already spent** — minter is non-zero and locked, so this EOA has **no remaining power** over the token. (It is also the deployer of the hook, faucet, router, and manifest, but none of those grant it standing power either — all are admin-less or the power is spent.)

**3. `SatoFaucet.SIGNER` — `0x3e02892086c1783aad74f775e6007742c08bc4c2` (EOA, 0 ETH).** A **trusted off-chain signer**: the `SatoFaucet` (`0x7cd5…1755`) releases SATO to anyone presenting an EIP-712 `Claim(recipient,deadline)` signed by this key. **This is the "separate contract + secret key that can hand out the token" pattern in the flesh — surfaced deliberately.** Its reach is bounded:
   - It only moves the faucet's **own balance (1,000 SATO)** via `SATO.transfer`; **holds no allowance** to pull SATO from any holder; is **not** the minter.
   - `AMOUNT_PER_CLAIM = 1 SATO`, one claim per address ⇒ ≤1,000 addresses. `claimCount = 0` today (nothing dispensed yet).
   - Whoever controls the signer key can therefore give away up to 1,000 SATO. That does **not** touch the 1,233 ETH reserve. Flag it, bound it, move on.

**4. Uniswap governance over the shared PoolManager.** `owner` (timelock `0x1a9c…35bc`) and `protocolFeeController` (`0x89a5…51db`) can set a protocol fee on the pool (v4-capped at 0.1%) and replace the fee controller. This is authority over the *infrastructure the hook runs on*, not over SATO minting or the hook's ETH. Canonical, low concern — but it *is* a party that can change a rule the target runs by, so it is on the list.

**No other standing authority found.** No other address holds a role, a mint right, a token allowance usable against third parties, an exemption, or a config switch over the target or token. In particular, the router (§5.1) and the many approved DEX spenders (§5.3) confer no third-party power.

---

## 4. Live on-chain reality (the ground truth, recorded beside the code)

Read directly at block 25,761,147.

**Hook ETH (`0x0000f07d…2888`):** `1,233,731,533,761,951,550,814` wei = **1,233.73 ETH**, split by the contract's own accounting into:
- `curveReserveEth` = **1,133.31 ETH** — the *view* the hook reports as backing sells (= `balance − feesAccrued`).
- `feesAccrued` = **100.42 ETH** — 0.3% fees skimmed on every trade, tracked by a **counter only**. **There is no dedicated withdrawal function** — but this ETH is **not segregated and not code-locked.** The sell payout guards on total `address(this).balance` (`SatoHook.sol:409`), *not* on `curveReserveEth()`, and the full gross `ethIn` (fee included) is pulled into the hook's own balance on every buy (`:364`). So fee ETH is **fungible with the curve reserve and reachable by the ordinary sell path** down to a zero balance. The "100 ETH" is therefore a *nominal accounting figure, not an enforced lockbox*: no operator can pull it out through a back door, but it is spendable as ordinary sell payouts. (Corollary: if cumulative sells ever drove `balance` below `feesAccrued`, `curveReserveEth()` at `:208-210` would underflow and revert.)
- **Open value-in path:** `receive()` (`SatoHook.sol:445`) accepts ETH from **any** sender (the NatSpec's "do not send ETH directly" is advisory, not enforced). Donated ETH raises `balance`/`curveReserveEth()` but is **never added to `ethCum`**, so the backing pool is not fully curve-tracked; donated ETH can later leave via the sell path like any other reserve.

**Hook curve state:** `ethCum = 1,133.31 ETH`, `totalMintedFair = 15,469,878.47 SATO`, `selfDeprecated = false` (buys still open), `poolInitialized = true`. Curve is **73.67% of the 21M cap**; live marginal price ≈ **2.297e-4 ETH/SATO** (~4,354 SATO/ETH).

**SatoToken (`0x829f…7f09`):** `totalSupply = 15,469,878.485 SATO` (fractionally above `totalMintedFair` — the residue of the early entropy-window bonuses, a 0.9×–1.1× multiplier keyed off `blockhash(block.number-1)` that gave the block proposer weak influence over bonus size during the first `ENTROPY_BLOCKS = 100` blocks; that window closed ~746k blocks ago and is historical only). Distribution:
- **611,097.53 SATO (~4.0%) held inside the PoolManager** — this is *not* bonding-curve liquidity (that pool has 0 liquidity). It is SATO custodied in the v4 singleton on behalf of the **41 secondary ETH/SATO pools' LPs and any ERC-6909 claim holders** (§5.2). Redeemable by those LPs/claimants, not by any admin.
- **1,000 SATO** in the faucet.
- **~14,857,781 SATO** in EOAs/other wallets.

**Bonding-curve pool:** liquidity 0, protocol fee 0 — see §2.5.

---

## 5. Surroundings & genuineness

### 5.1 `SatoSwapRouter` — `0x06a645079cd4f3bb38ffad47f92180b8041145e3`
[`contracts/project/SatoSwapRouter.sol`](contracts/project/SatoSwapRouter.sol) · verified · deployed by `0xc1d3…c3ec`
- Reference router: `buy` pre-settles `msg.value` then swaps; `sell` does `transferFrom(msg.sender,…)` then swaps. No owner, no admin, no privileged function.
- **Standing approvals to it are not third-party-exploitable:** the sell path pulls SATO only from `msg.sender` (the consenting caller), never from an arbitrary `from`. 272 users hold unlimited approvals to it — all safe.
- Holds 0.111 ETH dust with no sweep function (stuck, harmless).

### 5.2 The 41 *other* ETH/SATO pools (impostor / secondary-market surface)
- Scanning v4 `Initialize` events, **42** ETH/SATO pools exist. **Exactly one** is the official bonding-curve pool (§2.5). The other **41** are ordinary AMM pools at assorted fee tiers (some junk: 25%, 88%, 90%, 93%), created by third parties. They hold real SATO liquidity (the bulk of the 611K in the PoolManager).
- **Four carry third-party hooks**, all verified: `UniswapV4KEMHook` (`0x4440…c0c4`), `LendingHookV3` (`0x3cc9…bacc`), `SpudsHook` (`0x80d1…af40`), `LendingHookV4` (`0x09fb…facc`). These have authority over the SATO **deposited into their own pools**, **not** over the target hook, the token's minting, or the ETH reserve. They are separate venues — flagged so the audit knows "the SATO/ETH pool" is ambiguous and only `0xf11e37…` is canonical.

### 5.3 Approval landscape on SATO (standing approvals)
- Sample of 1,000 `Approval` events. Top current spenders: **SatoSwapRouter** (272), **Permit2** `0x0000…8ba3` (243), **1inch AggregationRouterV6** `0x1111…2a65`, **0x AllowanceHolder** `0x0000…2734`, **OKX TokenApprove** `0x40aa…cd7f`, **Uniswap SwapRouter02** `0x68b3…fc45`, a `Diamond` aggregator `0xb300…028d`, plus several unverified aggregator/MEV router contracts (`0xef6f…5042`, `0xda70…b4d4`, `0x5039…4bec`, `0xb263…fffb`).
- All are **user-granted trading infrastructure**; each only moves the approving user's own tokens. Because SATO is a vanilla ERC-20 with no transfer hooks and the only project contract that calls `transferFrom` (the router) pulls from `msg.sender`, **no approval grants any third party mint or drain power.**

### 5.4 Shared-code / genuineness checks
- **PoolManager** = the canonical v4 singleton (verified, owner = Uniswap timelock, fee controller = Uniswap's) — matches its known-good original.
- **CREATE2 factory** `0x4e59…4956c` = Arachnid's deterministic-deployment-proxy (canonical keyless factory) — bytecode matches.
- **OZ ERC-20 / OZ ECDSA / prb-math** appear as standard library sources in the verified trees, unmodified in the exercised paths. The only bespoke logic is `Curve.sol` and the two hook/faucet contracts themselves.
- **`SatoManifest`** `0xfe2f…c878` (verified, informational only) independently re-declares every canonical address (token/hook/PoolManager/router/faucet) and `website = https://sat0.org` — a useful cross-check that the addresses mapped here are the project's own.

---

## 6. Complete address registry

| Address | Role | In graph | Verified | Proxy | Admin / key |
|---|---|---|---|---|---|
| `0x0000f07d…2888` | **SatoHook (TARGET)** | — | ✅ | no | none (immutable) |
| `0x829f…7f09` | SatoToken ERC-20 | downstream | ✅ | no | minter=hook (locked); no owner |
| `0x0000…08A90` | Uniswap v4 PoolManager | downstream | ✅ | no | Uniswap timelock `0x1a9c…35bc` |
| `0x89a5…51db` | Uniswap protocolFeeController | upstream (infra) | — | — | Uniswap gov |
| `0x1a9c…35bc` | Uniswap governance timelock | upstream (infra) | — | — | Uniswap gov |
| `0x06a6…45e3` | SatoSwapRouter | sibling | ✅ | no | none |
| `0x7cd5…1755` | SatoFaucet (1,000 SATO) | upstream (bounded) | ✅ | no | SIGNER `0x3e02…c4c2` |
| `0x3e02…c4c2` | Faucet signer (EOA) | upstream (bounded) | EOA | — | off-chain key |
| `0xfe2f…c878` | SatoManifest (info) | sibling | ✅ | no | none |
| `0xc1d3…c3ec` | Deployer (EOA) | upstream (spent) | EOA | — | setMinter spent |
| `0x4e59…4956c` | CREATE2 factory (Arachnid) | deploy infra | canonical | no | keyless |
| `0x4440…c0c4` | UniswapV4KEMHook (2ndary pool) | surroundings | ✅ | — | — |
| `0x3cc9…bacc` | LendingHookV3 (2ndary pool) | surroundings | ✅ | — | — |
| `0x80d1…af40` | SpudsHook (2ndary pool) | surroundings | ✅ | — | — |
| `0x09fb…facc` | LendingHookV4 (2ndary pool) | surroundings | ✅ | — | — |

---

## 7. Blind spots & unresolved items (where the audit should point its own light)

Nothing in the **target's direct control graph** is unresolved — the hook, token, curve, PoolManager, and pool are all verified with live state read. The gaps are at the periphery:

1. **Faucet signer key custody (off-chain).** `SIGNER = 0x3e02…c4c2` is an EOA; who holds its private key and whether it is reused elsewhere is unknowable on-chain. *Hiding:* nothing beyond the capped 1,000 SATO, unless the same key also controls other assets off-map.
2. **The 611K SATO inside the PoolManager was characterized, not fully itemized.** It is attributed to secondary-pool liquidity + ERC-6909 claims but the exact per-pool / per-claimant breakdown was not enumerated. *Hiding:* nothing that touches the target (that pool has 0 liquidity); relevant only to secondary-market holders.
3. **Four third-party secondary-pool hooks were confirmed verified but not audited by this pass** (`UniswapV4KEMHook`, `LendingHookV3`, `SpudsHook`, `LendingHookV4`). *Hiding:* risk to LPs who deposit SATO into *those* pools — not to the target, token minting, or ETH reserve.
4. **A handful of approved DEX spenders are unverified contracts** (`0xef6f…5042`, `0xda70…b4d4`, `0x5039…4bec`, `0xb263…fffb`). They are generic aggregator/MEV routers users opted into; each can move only its approvers' own SATO. *Hiding:* nothing against the target — but their bytecode was not decompiled.
5. **Approval scan is a 1,000-event sample**, not the full history. The dominant spenders are established (routers/Permit2), but a long-tail approval to an unusual contract could exist beyond the sample. *Hiding:* at most a user-scoped allowance; cannot reach mint authority or the reserve given the vanilla-ERC20 + msg.sender-only-router facts.
6. **Uniswap-governance internals** (timelock membership, `protocolFeeController` logic) were treated as canonical and not resolved to their own source. *Hiding:* the ≤0.1% protocol-fee lever already named in §3, nothing more over SATO.

**Bottom line for the next step:** the entire 1,233 ETH (curve reserve *and* commingled fees) can leave the hook **only** via the curve's sell path, which is gated behind SATO's mint authority — and that authority (which is also a burn-from-any-holder authority) is locked to admin-less, immutable code that never wields its broad form. The only "secret key + separate contract" authority that exists (the faucet signer) is capped at 1,000 SATO. Confirm the three load-bearing facts — (1) `SatoToken.minter` is the hook and its lock is truly one-way, (2) the hook has no ETH exit other than `_executeSell`, and (3) the faucet holds no pull-allowance — and the upstream surface is genuinely as small as it looks.
