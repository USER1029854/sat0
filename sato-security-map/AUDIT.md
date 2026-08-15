# SATO — Adversarial Protocol Audit

**Target:** `SatoHook` (`0x0000f07d2B5F1Ddf3244b8780F972f306EFd2888`) + `SatoToken`, `Curve`, `SatoSwapRouter`, `SatoFaucet` · Ethereum mainnet
**Scope:** code affecting execution, asset movement, accounting, pricing, permissions, v4 integration.
**Live state anchor:** block 25,761,147 (see `evidence/`).
**Decisive criterion:** attacker gain relative to attacker cost (disproportionality), reachability from an unprivileged/low-capital actor, in-scope.

---

## Verdict

**Zero qualifying findings.** Against the current live deployment, no unprivileged, low-capital attacker can extract protocol‑scale value or seize control. The reserve (~1,233 ETH) leaves **only** through the bonding-curve sell path at curve‑exact prices; mint/burn authority is locked to the immutable, admin‑less hook; and all fixed‑point rounding is biased in the protocol's favor, so no atomic round trip can profit and the reserve is always over‑collateralized against the total sell‑side liability.

The single genuine design flaw — the launch‑window *entropy multiplier* — is a real, high‑severity value leak **but is permanently unreachable**: its window (`block.number < GENESIS_BLOCK + 100`) closed ~746,000 blocks before the audit anchor and cannot recur. It is documented in full under Coverage.

This is a "correct and valuable zero" per the audit's own gate — the bar was not lowered to manufacture a finding.

---

## 1. System model

**What it is.** A Uniswap v4 hook that *is* the market maker for an ETH/SATO pool. The pool holds **no AMM liquidity** (`beforeAddLiquidity` reverts forever; live `liquidity = 0`). Every swap is taken over by the hook via `BeforeSwapDelta`:

- **Buy (ETH→SATO):** hook mints SATO on a forward bonding curve and takes the buyer's ETH into its own balance.
- **Sell (SATO→ETH):** hook burns the seller's SATO and pays ETH out of its accumulated reserve on the inverse curve.
- A 0.3% LP fee is skimmed on both directions into `feesAccrued` (never withdrawable — no admin).

**Curve** (`Curve.sol`, UD60x18):
- forward `totalMinted(eth) = K·(1 − e^{−eth/S})`, `mintFor(before, e) = totalMinted(before+e) − totalMinted(before)`
- inverse `burnFor(total, s) = S·ln((K−total+s)/(K−total))`, `ethAt(total) = S·ln(K/(K−total))`
- `K = 21,000,000e18`, `S = 500e18`.

**Accounting identities the code maintains.**
- `address(this).balance == ethCum + feesAccrued` — verified **exactly** on-chain (1133.3114 + 100.4201 = 1233.7315 ETH). No un‑accounted ETH ever entered (open `receive()` was not abused).
- `ethCum ≈ ethAt(totalMintedFair)` by construction, **biased so `ethCum ≥ ethAt(tf)`** (see §2/§4).

**Value in/out.**
- IN: buyers' ETH (`take(ETH, hook, ethIn)`), curve‑minted SATO to buyers.
- OUT: sellers' ETH (`settle{value: ethOut}`) bounded by `burnFor`; nothing else. No withdraw, no `selfdestruct`, no `delegatecall`, no `call`.

**Authority model.**
- `SatoToken.minter` is **locked to the hook** (`token_state.json`: `minter() = hook`), set once by `DEPLOYER` via `setMinter` and now immutable (`minter != 0` blocks re‑set). `DEPLOYER` has **no remaining power**.
- The hook is **immutable**: no owner, pause, upgrade, admin, or ETH‑withdraw path (grep‑confirmed across `contracts/project`).
- Only the hook can `mint`/`burn`; it only ever burns `address(this)` (its own just‑received tokens).
- `SatoFaucet` has an off‑chain `SIGNER` but can only move its **own pre‑minted balance** (≤ ~1,000 SATO) and holds no allowance to pull more.

---

## 2. Invariants (targets)

1. **Solvency:** `balance ≥ ethOut` for every sell, and total sell‑side liability `≤ balance`. *(Holds — see §4.)*
2. **Backing identity:** `balance − feesAccrued == ethCum`. *(Holds exactly on-chain.)*
3. **Reserve floor:** `ethCum ≥ ethAt(totalMintedFair)` — reserve never below what the inverse curve can owe. *(Structurally maintained by rounding bias.)*
4. **No free mint:** SATO minted only against ETH added to `ethCum`; `totalMintedFair` never inflated without backing.
5. **No free burn of others:** hook burns only its own balance; no third‑party token can be burned/griefed.
6. **Curve‑exact pricing:** buys priced at `ethCum` position, sells at `tf` position, both curve‑exact (post‑window).
7. **Round‑trip non‑profit:** for any single actor, `sell(buy(x)) ≤ x` (minus fees). *(Holds — buy position ≥ sell position always.)*
8. **Authority lock:** mint/burn permanently bound to the immutable hook; no reachable privilege transfer.
9. **Delta neutrality:** hook nets exactly zero currency delta per swap; unlockers must backfill their own inputs or the tx reverts.
10. **Supply/backing coupling:** `totalSupply` reducible only via the hook's sell burn; not cheaply manipulable to skew the `tf/supply` conversion.

A vulnerability would be a reachable state breaking one of these *and* clearing the disproportionality gate. None found live.

---

## 3. Triage (where the money is)

| Contract | Custody / power | Depth spent |
|---|---|---|
| `SatoHook` | **~1,233 ETH** reserve; sole minter/burner; all pricing & v4 accounting | **maximum** |
| `Curve` | pricing math (over/under‑payment, rounding, overflow) | high |
| `SatoToken` | mint/burn authority, supply | high |
| v4 `PoolManager` glue | delta/settle/take correctness | high |
| `SatoSwapRouter` | no custody; reference only | low |
| `SatoFaucet` | ≤ ~1,000 SATO, sig‑gated | low (out of scope by size) |
| `SatoManifest` | informational constants; no logic/custody | trivial |

---

## 4. Why the core is robust (the falsification results)

**Rounding is biased toward the protocol, maintaining `ethCum ≥ ethAt(tf)`.** `mintFor` (buys) truncates *down*, so `tf` grows slightly less than `ethCum` warrants; `burnFor` (sells) truncates *down*, so `ethCum` is reduced slightly less than `tf`. Both directions preserve `ethCum ≥ ethAt(tf)`. A 200k‑tx integer simulation of the exact `_mul/_div/exp/ln` math never once produced `ethCum < ethAt(tf)`; drift is always in the safe (over‑collateralized) direction, matching the live reads (`ethCum = 1133.31` vs `ethAt(tf) = 667.16`).

**Consequence — no profitable round trip.** Buys reference the `ethCum` position; sells reference the `tf` position. Because `ethCum ≥ ethAt(tf)`, the buy marginal price ≥ sell marginal price *always*. Simulated atomic buy→sell in the live state (cooldown bypassed, see Coverage): **−61%** at 0.001 / 0.1 / 5 ETH. Flash loans and Sybil recycling don't help — the spread is against the round‑tripper and there is no external oracle to move.

**Consequence — always solvent / over‑collateralized.** Selling the *entire* fair supply yields `burnFor(tf, tf) = ethAt(tf) = 667.16 ETH` against a `1,233.73 ETH` balance. Max extractable by all sellers combined is 667 ETH; the rest is structurally unreachable. No seller, whale or otherwise, redeems more than their curve‑fair share, which cost strictly more to acquire.

**v4 accounting is delta‑neutral.** Traced both directions through `PoolManager.swap` → `Hooks.beforeSwap/afterSwap` → `_accountPoolBalanceDelta`: the hook's internal `sync/settle/take` deltas exactly cancel the returned `BeforeSwapDelta`, netting the hook to **zero** in both currencies. The unlocker's residual delta forces it to pay its own input (ETH for buys, SATO for sells) or the whole tx reverts on non‑zero delta. The 611,097 SATO resting in the PoolManager is inert — v4 does not credit pre‑`sync` balances on `settle`, so it cannot be swept and cannot backfill a "sell" that provided no tokens.

**No reentrancy into hook state.** SATO is a plain OZ ERC‑20 (no transfer callbacks on mint/burn); `receive()` is empty; `PoolManager` is trusted and the swap runs inside its own lock. No external call re‑enters the hook between its state reads and writes.

**No overflow.** All products bounded well under 2²⁵⁶ (worst case `satoIn·tf ≈ 4e50`); Solidity 0.8.26 checks the rest.

---

## 5. Coverage — candidates considered and dismissed

| # | Candidate | Why dismissed |
|---|---|---|
| 1 | **Entropy multiplier dilution** — during `block < GENESIS+100`, grind `swapper`/`ethIn` for the deterministic 1.1× bonus, then dump into a large existing supply. Simulated **+2.4% → +9.0%** profit per 5‑ETH round trip as pre‑existing supply grows, recyclable. | **Unreachable (out per gate).** Window closed ~746k blocks before anchor; `block.number` monotonic ⇒ "state that cannot occur." Also requires concurrent third‑party supply during the window ("victims depositing mid‑exploit"). Lingering effect is `totalSupply − totalMintedFair = 0.0128 SATO` (≈1e‑6 ETH) — washed out. **The one true design flaw; would be Critical on any fresh redeploy.** |
| 2 | **Cooldown bypass** — buy with `swapper=A`, sell with fresh `swapper=B` (`lastBuyBlock=0`) in the same block; `hookData` swapper is attacker‑chosen. | Real, but **no profitable round trip exists** (item in §4). Bypassing a 1‑block cooldown yields nothing monetizable. |
| 3 | **Buy‑cheap / sell‑dear via curve desync** | Desync is structurally in the **safe** direction (`ethCum ≥ ethAt(tf)`); rounding bias makes the reverse unreachable. Round trips lose ~61% live. |
| 4 | **Dust/rounding sells** to push `tf/supply` ratio > 1 and over‑pay future sells | `satoFairIn` floors; to keep it 0 you may burn only **1 wei/sell**; moving the ratio needs ~10²³ txs. Infeasible; also burns attacker's own tokens for nothing. |
| 5 | **Sweep 611,097 SATO stuck in PoolManager** | v4 `settle` credits only post‑`sync` balance increases; donated/claim balances aren't sweepable and can't settle a token‑less "sell." Inert. |
| 6 | **Free ETH via `take`/`settle`** | Final unlock delta check forces the attacker to settle every input they consumed; hook nets zero. No cross‑pool ETH reachable. |
| 7 | **Native‑settle currency confusion** (`settle{value}` with wrong synced currency) | Worst case: the attacker's *own* tx reverts (`NonzeroNativeValue`). No cross‑user effect, no value moved. |
| 8 | **Reentrancy on mint/burn/ETH transfer** | Plain ERC‑20 (no hooks), empty `receive()`, trusted PoolManager under lock. No re‑entry vector. |
| 9 | **Inflate `totalMintedFair` to raise sell payouts** | `tf` rises only via buys that add matching `ethCum` backing; `mintFor` rounds down ⇒ never over‑inflates. |
| 10 | **Manipulate `totalSupply` down before selling** | Supply reducible only via the hook's own sell burn (proportional, ratio‑preserving); token has no public burn; transfer‑to‑zero reverts (OZ). |
| 11 | **Faucet signature bypass / Sybil drain** | Bounded to ≤ ~1,000 SATO (≈0.09 ETH); faucet cannot mint or pull beyond its balance. Fails disproportionality regardless of signature correctness. |
| 12 | **Trigger `selfDeprecated` to grief buys** | Requires pushing `tf` from 15.47M → 20.79M (thousands of ETH at the steep curve tail); no attacker gain. |
| 13 | **Donate ETH via `receive()`** | Attacker loses ETH; only over‑collateralizes further. No gain. |
| 14 | **Re‑init / hijack pool** (`beforeInitialize`) | `poolInitialized` one‑way; PoolManager blocks double‑init; key pinned to ETH/SATO/3000/this hook. |
| 15 | **Seize mint/burn authority** | `setMinter` locked (`minter != 0`); hook immutable; `DEPLOYER` powerless. No reachable path. |
| 16 | **MEV / sandwich / spot‑price manipulation** | Out of scope; also inapplicable — pricing is internal curve state, not an external oracle. |

---

## 6. Assumptions & limitations

- **Deployed bytecode vs repo source.** I audited the repo source against live *storage* reads. The repo's exact integer math reproduces the **direction** of the live `ethCum` vs `ethAt(tf)` desync (always safe: `ethCum ≥ ethAt(tf)`), and `balance − feesAccrued == ethCum` holds to the wei. The **magnitude** at only ~73% saturation (466 ETH over‑collateralization) is larger than moderate‑level rounding alone predicts, which is consistent with a heavy historical tail of near‑saturation buys (each adding ETH for near‑zero minted tokens) and/or minor deployed‑vs‑repo differences. In every case the drift is protocol‑favorable and creates no attacker edge. I could **not** diff the deployed bytecode directly. *If the deployed code drifted the opposite way (`ethCum < ethAt(tf)`), round trips would become profitable — but the live reads and the repo math both show the safe direction.*
- **Stranded value (not a finding).** Because of the over‑collateralization, holders collectively can redeem only `ethAt(tf) ≈ 667 ETH` of the `1,133 ETH` paid into `ethCum`; ~466 ETH (plus 100 ETH fees) is permanently unretrievable. This is a protocol inefficiency/latent holder loss with **no attacker beneficiary**, so it does not clear the "attacker gain vs cost" gate — reported here only for completeness.
- **Faucet `SIGNER` custody** is off‑chain and unverifiable; irrelevant to the verdict given the ≤1,000 SATO cap and absence of any allowance/mint power.
- **`pool_key.json` anomaly** (`fee 930000`, `hooks 0x0`) appears to describe a *different* pool than the SATO hook pool; the hook pool is the `lpFee 3000, liquidity 0` entry in `pool_state.json`. Immaterial to the analysis.
- I did not exhaustively audit the vendored Uniswap v4 `PoolManager`/`prb-math`/OpenZeppelin libraries beyond the paths the hook actually exercises (swap deltas, settle/take, ERC‑20 mint/burn, UD60x18 exp/ln), treating them as canonical.

---

## 7. Calibration

- **Severity scale:** by disproportionality. No live path shows attacker gain that is large *and* roughly independent of contributed capital ⇒ nothing reaches reportable severity.
- **Confidence:** high, after falsification. Solvency, backing identity, and round‑trip non‑profit were confirmed both algebraically and by exact‑integer simulation over the live state; authority immutability is grep‑ and storage‑confirmed.
- **Entropy** is called out as the one real design weakness *precisely because* confidence was not used to pre‑seed the search — it is excluded solely on reachability, not on doubt about its mechanism.

*Method: value/authority modeling → invariant derivation → adversarial search under hostile token/oracle/ordering assumptions → falsification with exact‑integer curve simulation → disproportionality/reachability/scope gate. No exploit was executed against any live system; analysis used only the repo source and the recorded on‑chain reads in `evidence/`.*
