# o11y (`mbt-o11y`)

Observability chart engines and components (`opraying/o11y`, `supported_targets = "native+js"`): time series, heatmap, flame graph, and trace waterfall engines rendered through the standardized HDB1 canvas protocol, plus a `WebCanvas` Canvas2D-style facade. Depends on `opraying/ui-kit` primitives; independent of the ui-kit module as a whole.

## Layout

| Path | Role |
| --- | --- |
| `O11y/` | Pure engines (no ViewNode, zero FFI): columnar time-series store, chart viewport engine, HDB1 plot/overlay renderers, heatmap, flame graph, trace waterfall, log store + volume histogram |
| `WebCanvas/` | Canvas2D-style standardized facade (state, path, dash, text) compiling to canonical HDB1 batches |
| `O11yUi/` | ViewNode component shells mounting engines onto `ui:custom:canvas`, with pan/zoom gesture callbacks |
| `scripts/` | `ci.sh`, `check-fmt.sh`, `setup-env.sh`, `pack-sdk.sh` |
| `README.md`, `CHANGELOG.md` | Human introduction and release notes |

## Invariants

- **Zero FFI in the engines**: `O11y` and `WebCanvas` are pure MoonBit (`native+js`, no ViewNode, no OS/DOM imports); they must compile with `moon check --deny-warn` and pass tests on both targets.
- **HDB1 is the wire format**: renderers emit canonical HDB1 batches through `opraying/ui-host/UiCanvas`; `WebCanvas` is the user-facing vocabulary layered on top. Data and overlay batches stay separate so pointer movement never re-renders the data layer.
- **Dependency boundary**: depend only on the declared modules in `moon.mod` (`colors`, `reactive`, `ui`, `ui-host`, `ui-kit` primitives). The `O11yUi` shells mount onto `ui:custom:canvas` and wire gestures through host props/events.
- **Descriptions & comments**: name only this module, its declared dependencies, and its own concepts. No references to external projects, source repositories, or upstream file paths in descriptions, comments, or fixtures.
- **Single-process checking & loop bans**: run one `moon check --deny-warn` invocation per target; never loop `for p in ...; moon check "$p"`, never `rm -rf _build` as a first move, and never run `ci.sh` per save.
- **No machine-local paths or credentials**: resolve tools via `PATH` and `MOON_HOME`.
- **Publish target**: published to the local registry only via `mbt-workspace milestone` (never publish manually per repo or to `mooncakes.io`).

## Forced Recipes

| # | Situation | Command (from repo root) | Forbidden substitutes |
| --- | --- | --- | --- |
| R1 | Format & check after a small edit | `./scripts/check-fmt.sh` then `moon check --deny-warn --target native && moon check --deny-warn --target js` | skipping either target |
| R2 | Refresh `.mbti` interface | `moon info --target native` then `moon check --deny-warn --target native` | hand-editing `pkg.generated.mbti` |
| R3 | Whole-module 0-warning check (`native` + `js`) | `moon check --deny-warn --target native && moon check --deny-warn --target js` | per-package loops |
| R4 | Unit tests (`native` + `js`) | `moon test --target native && moon test --target js` | testing only one target |
| R5 | Formatting check | `./scripts/check-fmt.sh` | skipping the format check |
| R6 | Full CI gate (**once** at end) | `./scripts/ci.sh` | running `ci.sh` per save |
| R7 | Consumer SDK tarball | `./scripts/pack-sdk.sh --check` | packing without `--check` |
| R14 | Clean rebuild if needed | `moon clean && ./scripts/ci.sh` | deleting `_build/` mid-loop |

## Guardrails

- **Write-if-changed**: hand-written source tree (no codegen emitter); keep `moon info` and `moonfmt` idempotent so warm `moon check` stays incremental.
- **Regression check**: after modifying build or packaging scripts, run the workspace-level `verify-script-ux.sh` gate.

## Workspace, Temp Artifacts & Release

- **Shared external workspace (`mbt-workspace`)**: Develop, check, and test this repo as a member of the shared external workspace (`source "$HOME/.cache/mbt/workspaces/core/env.sh"`, initialized via `mbt-workspace ws init`) so all 32 `opraying/*` modules and consumers share one external `_build/` + `ccache`. Do not create or commit in-repo `_build/`, `.mooncakes/`, or `moon.work` (`mbt-workspace ws hygiene` enforces zero in-repo build artifacts); committed `moon.mod` keeps registry version pins only (never `path =` or machine-local paths).
- **Project-local temp & verification artifacts (`scratchpad/`)**: Place all agent-generated temporary files, verification logs, screenshots, recordings, and one-off scripts inside this repo's gitignored & `.moonignore`d `scratchpad/` directory — **never** write to `/tmp`, `$TMPDIR`, or `$HOME`. Never import from or commit `scratchpad/`.
- **Zero-bump daily dev & milestone releases**: Do **not** manually bump `version` in `moon.mod`, edit `pub fn version()`, tag `v*`, or run `moon publish` after edits. Use Conventional Commits (`feat:`, `fix:`, `feat!:` / `BREAKING CHANGE:` for public API removals or signature changes, `docs:`/`test:`/`chore:` for non-release commits) and keep `pkg.generated.mbti` synced (`moon info`). Versioning (`0.x`: breaking → minor, feat/fix → patch), `CHANGELOG.md`, downstream `moon work sync` pins, isolated `MOON_WORK=off` registry gate + `ci package-audit`, consumer acceptance (`holt`, `verx-studio`, `design-studio`), and publishing are automated at milestones via `mbt-workspace` (`milestone plan` → `milestone run` → `milestone remote`; see `mbt-workspace/RELEASE_FLOW.md`).
