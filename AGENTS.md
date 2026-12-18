# o11y (`mbt-o11y`)

Observability domain engines and components (`opraying/o11y`, `supported_targets = "native+js"`): logs, flame graph, and trace waterfall engines rendered through the standardized HDB1 canvas protocol. Built on `opraying/charts` (`ChartsCore`/`ChartsUi`), `opraying/ui-core` (`UiCanvas`/`UiHostCore`), and `opraying/ui-kit` primitives (zero OS FFI, zero `ui-host`, zero `motion`).

## Layout

| Path | Role |
| --- | --- |
| `O11y/` | Pure engines (no ViewNode, zero FFI): columnar time-series store, chart viewport engine, HDB1 plot/overlay renderers, heatmap, flame graph, trace waterfall, log store + volume histogram |
| `O11yUi/` | ViewNode component shells mounting engines onto `ui:custom:canvas`, with pan/zoom gesture callbacks |
| `examples/playground/` | Separate dev-only module `opraying/o11y-playground` (never published, `.moonignore`d): live dashboard over seeded feeds (`Playground`, `native+js`) and its macOS window + `--smoke-test` (`cmd/Macos`). Attach as a workspace member via `--extra-member` |
| `scripts/` | `ci.sh`, `check-fmt.sh`, `setup-env.sh`, `pack-sdk.sh` |
| `README.md`, `CHANGELOG.md` | Human introduction and release notes |

## Invariants

- **Zero FFI in the engines**: `O11y` is pure MoonBit (`native+js`, no ViewNode, no OS/DOM imports); they must compile with `moon check --deny-warn` and pass tests on both targets.
- **HDB1 is the wire format**: renderers emit canonical HDB1 batches through `opraying/ui-core/UiCanvas`; the user-facing Canvas 2D API over the same batches is `opraying/ui-core/UiCanvas2D`. Data and overlay batches stay separate so pointer movement never re-renders the data layer (`plot_batch` caches it; `ChartsUi` stacks plot canvas, overlay canvas and tooltip card in a `ui:zstack`).
- **Design system first**: chart colors come from `opraying/charts` (`ChartTheme::from_design` over tailwind tokens) and transitions from `ChartCurve` (`ChartEngine::advance`); strokes, dashes, gradients and text alignment use HDB1 paths and `TextAlign`, never hand-rolled rect / segment approximations.
- **Dependency boundary**: depend only on the declared modules in `moon.mod` (`colors`, `reactive`, `ui`, `ui-core`, `ui-kit`, `tailwind`, `caps-ui`, `charts`; zero `ui-host`, zero `motion`, zero OS FFI). The `O11yUi` shells mount onto `ui:custom:canvas` using declarative `resize_enabled` `"resize"` events and take input as the host's raw `InputEvent` stream (`input_enabled` on the canvas leaf, never on a container); gesture recognition lives in `O11y` (`Interaction`, `ItemHover`) so every chart shares it. Host-specific demo code (window, timers, `ui-native`, `objc2`) lives only in the `examples/playground` module.
- **Frame cost follows pixels, not data**: renderers reduce to the plot width before emitting (M4 traces, pixel-column bands, merged heatmap cells, per-pixel overview lanes); expensive layers are memoized by their inputs (`plot_batch`, `BatchMemo`) and hover redraws only a thin layer; long lists render one screenful (`WaterfallView max_rows`). Measure perf-sensitive changes with the playground's `--perf` / `--perf-live` before and after.
- **Every component is in the playground**: a new or changed `O11yUi` component gets a panel in `examples/playground` and a step in its `--smoke-test`.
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
| R8 | Playground check + tests (workspace env, from `examples/playground`) | `moon check --deny-warn --target native Playground cmd/Macos && moon check --deny-warn --target js Playground && moon test --target native Playground && moon test --target js Playground` | adding `ui-native`/`objc2` to the library `moon.mod` |
| R9 | Live GUI check (from `examples/playground`) | `moon build --target native cmd/Macos` then run the exe with `--smoke-test --screenshots ../../scratchpad/playground` | screenshots outside `scratchpad/` |
| R14 | Clean rebuild if needed | `moon clean && ./scripts/ci.sh` | deleting `_build/` mid-loop |

## Guardrails

- **Write-if-changed**: hand-written source tree (no codegen emitter); keep `moon info` and `moonfmt` idempotent so warm `moon check` stays incremental.
- **Regression check**: after modifying build or packaging scripts, run the workspace-level `verify-script-ux.sh` gate.

## Workspace & Temporary Files

- **Shared workspace**: Build/test via `source "$HOME/.cache/mbt/workspaces/core/env.sh"` (one shared `_build/` + `ccache`). Never leave in-repo `_build/`, `.mooncakes/`, or `moon.work` (`mbt-workspace ws hygiene --clean`), and keep registry pins only in `moon.mod`.
- **Temp files (`scratchpad/`)**: Put all agent temp files, logs, screenshots, and probes in `scratchpad/` (gitignored & `.moonignore`d) — never `/tmp`, `$TMPDIR`, or `$HOME`. Never commit or import it.
- **Ephemeral workspaces (exception, must expire)**: A non-core workspace is allowed ONLY for an isolated branch override, a custom member subset absent from core, or parallel-session isolation. It MUST be named with task + date (`$HOME/.cache/mbt/workspaces/<task>-<MMDD>` or `scratchpad/<task>-ws-<MMDD>`) and MUST be deleted at task end. Backstop collector: `mbt-workspace ws gc --clean` (default expiry 48h; `core` and `proofs/` are never collected). Unnamed or undated workspaces are garbage by definition.
- **Task-end cleanup contract (proof-only retention)**: A task is NOT done until cleanup runs. Delete every build workspace/directory you created (cache workspaces, trial `*-ws` dirs, in-repo `_build/`, introduced `node_modules/`/`target/`), then run `mbt-workspace ws hygiene --clean`. Retain ONLY acceptance/handoff proof under `scratchpad/proofs/<MMDD>-<task>/`: screenshots of finished pages, trimmed logs for failures/blockers, and a short report — enough for a human to verify the result and continue the work. Limits per proof dir: at most 20 files and 100 MB total (one representative screenshot per page; tail logs and redact secrets). Everything else left in `scratchpad/` becomes garbage. The final reply MUST carry a cleanup line — `Cleanup: deleted <dirs>; proofs retained at <path> (<n> files, <size>)` — no cleanup line means the task is incomplete.
- **Recovery**: Missing/moved repo → re-run `mbt-workspace ws init ...`; isolated branch build → `mbt-workspace ws init --workspace-dir "$HOME/.cache/mbt/workspaces/<branch>" --override <mod>=<dir>`.

## Development & Release Workflow

- **Daily loop**: Load workspace env → edit across repos → run checks/tests → sync `pkg.generated.mbti` (`moon info`) → commit with Conventional Commits (`feat:`, `fix:`, `feat!:`/`BREAKING CHANGE:` for public API changes, `docs:`/`test:`/`chore:` for non-release changes).
- **No manual versioning**: Never bump `moon.mod` `version`, tag `v*`, or run `moon publish` manually; keep `.moonignore` / `.mbtx` prebuilds clean (`mbt-workspace ci package-audit`).
- **Milestones**: Versioning, `CHANGELOG.md`, `moon work sync` pins, `MOON_WORK=off` gating, consumer acceptance, and publishing are automated in `mbt-workspace` (`milestone plan` → `run` → `remote`; see `mbt-workspace/RELEASE_FLOW.md`).