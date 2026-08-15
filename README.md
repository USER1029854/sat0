# SATO — Contract Security Mapping

Defensive-security **mapping package** for the SATO target handed over from discovery:

> **`SatoHook`** — `0x0000f07d2B5F1Ddf3244b8780F972f306EFd2888` — Ethereum mainnet

This is the pre-audit "expand the address into the full picture" step. It does **not** assess exploitability. It resolves the target's complete contract graph in **both** directions — everything it depends on (downstream) and everything that holds power over it (upstream) — follows every proxy through to the code that actually runs, gathers real verified source for everything reached, and records the **live on-chain state** that decides what is currently true. It ends with an explicit list of blind spots so the audit knows where its own map is thin.

## Read this first

- **[`sato-security-map/MAPPING.md`](sato-security-map/MAPPING.md)** — the full report (target · downstream · upstream authorities · live state · surroundings · complete address registry · blind spots).
- **[`sato-security-map/graph.json`](sato-security-map/graph.json)** — machine-readable graph + live state snapshot.

## What's in the box

```
sato-security-map/
├── MAPPING.md                     the report — start here
├── graph.json                     machine-readable nodes/edges/authorities/state
├── contracts/
│   ├── project/                   the 6 bespoke project contracts (real verified source)
│   │   ├── SatoHook.sol           TARGET — immutable v4 hook + bonding curve
│   │   ├── SatoToken.sol          ERC-20 (minter locked to the hook)
│   │   ├── Curve.sol              bespoke UD60x18 bonding-curve math
│   │   ├── SatoSwapRouter.sol     reference router
│   │   ├── SatoFaucet.sol         signature-gated 1-SATO faucet (trusted signer)
│   │   └── SatoManifest.sol       informational address registry
│   └── dependencies/              exact verified library source the project compiles against
│       └── PoolManager/           canonical Uniswap v4 PoolManager verified source
└── evidence/                      raw on-chain reads (hook/token/pool state, manifesto)
```

## One-paragraph verdict (details in the report)

The handed-over address is a **hook that holds ~1,233.7 ETH**, not the token. That ETH can leave **only** through the bonding curve's sell path, which is gated behind the authority to mint SATO. That mint authority — which is also, at the token layer, a **burn-from-any-holder** authority — is **locked to the hook, which is immutable and has no admin, owner, upgrade, or withdraw path.** So the top authority over the token is controlled by no key at all. The only "separate contract + secret signer" authority found (a `SatoFaucet` with an off-chain `SIGNER`) is real but capped to the faucet's own **1,000 SATO** and holds no allowance to pull more. Uniswap governance retains the usual ≤0.1% protocol-fee lever over the shared PoolManager but cannot mint SATO or touch the reserve. Everything in the target's direct control graph is verified source with live state read; the remaining blind spots (faucet key custody, four third-party secondary-pool hooks, a few unverified DEX-aggregator spenders, the sampled approval history) sit at the periphery and cannot reach the mint authority or the ETH reserve. See [`MAPPING.md`](sato-security-map/MAPPING.md) §7 for the full blind-spot list.

---
*Chain data resolved via Etherscan V2 API (Ethereum mainnet) as of block 25,761,147 · 2026-08-15. No exploitability assessment — mapping only.*
