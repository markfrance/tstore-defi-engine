# Slither (static analysis)

CI runs [Slither](https://github.com/crytic/slither) on **`src/`** only (`lib/` and `test/` are filtered in [`slither.config.json`](../slither.config.json)).

## Exclusions in `slither.config.json`

These detectors are disabled **for this demo repo** after manual review (see table). CI uses the same config so runs are green while `src/` remains fully analyzed.

| Detector | Reason |
|----------|--------|
| `calls-loop` | `Engine` sequences many module calls by design (router / batch orchestrator). |
| `assembly` | [`TransientState.sol`](../src/core/TransientState.sol) must use raw `tload` / `tstore`. |
| `low-level-calls` | `Engine` uses `call` for module dispatch; trust model = **trusted targets + calldata** (documented in contract NatSpec). |

Re-run locally after installing Slither:

```bash
pipx install slither-analyzer   # or pip install in a venv
forge build
slither . --config-file slither.config.json
```

If you expand `filter_paths`, re-add exclusions or triage new findings explicitly.
