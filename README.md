# tstore-defi-engine

Solidity AMM (`Pair`) and vault (`Vault`) patterns that keep intermediate state in **transient storage** (`tload` / `tstore`) and commit to permanent storage once per transaction (or per explicit commit). Suited for **router-style batches**: many users, hops, or vault steps amortize the cost of transient work before a final persist.

[`src/core/Engine.sol`](src/core/Engine.sol) is an optional **orchestrator**: it sequences ordinary **`call`**s into modules and runs an optional second **commit** pass, with a transient **reentrancy lock**. It does not replace benchmarks—it’s how an integrator can drive the same `Pair` / `Vault` API in one transaction. Correctness of orchestration is covered in [`test/Engine.t.sol`](test/Engine.t.sol).

## Scope, non-goals, chains

| In scope | Out of scope (non-goals) |
|----------|---------------------------|
| Demonstrating **load → transient → commit** patterns for an AMM-like `Pair` and a rewards-aware `Vault` | Production **ERC-20 transfers**, custody, MEV, oracles, hooks |
| **Gas methodology** vs Uniswap V2–shaped and ERC4626-shaped **references** in [`test/Benchmark.t.sol`](test/Benchmark.t.sol) | Audited “ship to mainnet” security review |
| [`Engine`](src/core/Engine.sol) as a **trusted-target** batch caller | Permissionless routing to arbitrary contracts |
| Small **correctness** tests ([`Pair.t.sol`](test/Pair.t.sol), [`Vault.t.sol`](test/Vault.t.sol), invariant in [`PairInvariant.t.sol`](test/PairInvariant.t.sol)) | Full formal verification |

**Chain / compiler:** contracts use **`tload` / `tstore`** (EIP-1153). You need a **Cancun-or-later** (or equivalent) EVM and **Solidity ≥ 0.8.24** with transient opcodes enabled in the compiler you use to deploy. **Local testing:** Foundry’s default EVM supports these opcodes for `forge test`.

**Static analysis:** CI runs [Slither](https://github.com/crytic/slither) with a narrowed config; see [`docs/SLITHER.md`](docs/SLITHER.md) for **excluded detectors** and why (`Engine` looped calls, intentional `assembly` in `TransientState`, low-level `call` in `Engine`).

## How the pieces fit

| Piece | Role |
|-------|------|
| `TransientState` | Low-level `tstore` / `tload` helpers |
| `Pair` / `Vault` | Modules: `load*`, mutate in transient, `commit*` / `commitAll` |
| `Engine` | Batches calldata to those modules; two phases optional (`work` then `commit`) |
| `Benchmark.t.sol` | **Gas + state parity** vs Uniswap V2–style / ERC4626–style references (**calls modules directly** so numbers isolate TSTORE vs baseline, without router overhead) |
| `Engine.t.sol` | **Behavior**: routed batches match equivalent direct calls; locks, skips, and revert paths |
| `Pair.t.sol` / `Vault.t.sol` | **Unit** behavior (swap/mint/burn math, vault deposit/claim, **pool capacity on claim** aligned with OZ reference) |
| `PairInvariant.t.sol` | **Invariant**: bounded random swaps + `commit`; both reserves stay **> 0** (256 fuzz runs) |

## Reusing `TransientState`

The repo exposes a tiny, dependency-free helper in [`src/core/TransientState.sol`](src/core/TransientState.sol):

- `set` / `get` — read/write a `uint256` in a given slot
- `add` / `sub` — arithmetic on transient values (`sub` reverts on underflow)

You can copy this file into another project (same pragma / Solidity **0.8.24+** with transient opcode support) and build your own load → mutate in transient → commit pattern around it. Pair and vault here show one way to derive slots and pair that library with domain logic.

## Gas benchmarks (batch vs reference)

Benchmarks live in [`test/Benchmark.t.sol`](test/Benchmark.t.sol). They compare **TSTORE** implementations against **reference** logic that mirrors **Uniswap V2–style** reserves/math (`UniswapV2PairReference`) and **OpenZeppelin ERC4626–style** vault behavior (`OpenZeppelinVaultReference`).  
**Convention in logs:** *positive delta* = TSTORE used **less** gas than the reference run.

Below are **batch-only** scenarios (multi-user / multi-step) where TSTORE beats the references. Single-call micro-benchmarks are omitted here—those often pay extra `load` / `commit` overhead versus one-off storage updates, so the wins show up when work is **batched**.

### `testGasBenchmarks_BatchedRouterPattern`

Simulates **10 users**, **3 pairs**, **6 ops per user** (swaps across pairs + vault deposit / withdraw / reward claim). One combined workload: TSTORE finishes in **~950k gas** vs reference **~2.0M gas** (~**1.03M gas** saved, ~**52%** lower on this scenario).

### `testGasBenchmarks_BatchedRouterPatternScalingCurve`

Same router pattern at **10 / 25 / 50** users. Total gas scales roughly linearly; TSTORE stays cheaper throughout (roughly **~52%** savings in basis points logged as “Savings bps” ~**5211–5229**).

| Users | Total ops | TSTORE (gas) | Reference (gas) | Delta (gas) |
|------:|----------:|-------------:|----------------:|------------:|
| 10 | 60 | 949,738 | 1,983,349 | 1,033,611 |
| 25 | 150 | 2,335,033 | 4,889,449 | 2,554,416 |
| 50 | 300 | 4,643,858 | 9,733,759 | 5,089,901 |

### `testGasBenchmarks_UniswapV2AndOpenZeppelinReference`

Includes many single-operation rows; the **batch** row is the one aligned with Uniswap + OZ comparisons at scale: **10 users**, each running **Uniswap V2 ref** AMM ops (swap, mint, burn, sync) **and** **OpenZeppelin ERC4626 ref** vault ops (deposit, withdraw, reward update, claim, notify) in one flow. TSTORE **~1.11M gas** vs reference **~2.01M gas** (~**898k gas** saved).

### `testGasBenchmarks_UniswapV2AndOpenZeppelinReferenceScalingCurve`

Same combined AMM+vault batch at **10 / 25 / 50** users (**9 ops per user**). Savings stay in the ~**45%** range on total gas (Savings bps ~**4470–4478**).

| Users | Total ops | TSTORE (gas) | Reference (gas) | Delta (gas) |
|------:|----------:|-------------:|----------------:|------------:|
| 10 | 90 | 1,110,348 | 2,007,938 | 897,590 |
| 25 | 225 | 2,772,798 | 5,019,773 | 2,246,975 |
| 50 | 450 | 5,543,548 | 10,039,498 | 4,495,950 |

**CI:** Single workflow [`.github/workflows/ci.yml`](.github/workflows/ci.yml): `forge fmt --check`, `forge build --sizes`, `forge test`, and Slither (runs on push/PR to `main`/`master` and manual dispatch).
**License:** [MIT](LICENSE) (matches `SPDX-License-Identifier` in sources).

Run **all** tests (benchmarks + Engine + unit + invariant):

```shell
forge test -vv
```

Benchmarks only (console tables):

```shell
forge test --match-path test/Benchmark.t.sol -vv
```

Figures above were taken from that run; your machine may differ slightly.

---

## Foundry quick reference

```shell
forge build
forge test
forge fmt
```

Docs: https://book.getfoundry.sh/
