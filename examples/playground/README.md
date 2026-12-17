# o11y playground

A live checkout-service dashboard that drives every `opraying/o11y` component
from seeded synthetic feeds, in a native window or a browser. Development-only: this
directory is its own module (`opraying/o11y-playground`), is excluded from the
published `opraying/o11y` archive (`.moonignore` → `/examples/`), and depends on
`opraying/ui-native` and the platform bindings (`objc2`, `linux`, `win32`,
`jni`, `js`) so the library itself does not.

| Package | Target | Role |
| --- | --- | --- |
| `Playground` | `native+js` | Feeds (`ServiceMetrics`, `RequestLatencies`, `ServiceLogs`, `checkout_trace`, `checkout_profile`, `random_walk`), the `Playground` model + `Msg` update, and the view (`playground_app`) |
| `PlaygroundAppKit` | `native` | macOS entry: window, wall-clock `Tick` timer, window-size `Resize` polling, scheme sync, scripted `--smoke-test`, `--perf` / `--perf-live` timings |
| `PlaygroundGtk` | `native` (Linux) | GTK 4 entry (`UiGtk`): same timers and flags as the macOS entry; `--geometry-at` / `--quit-after` for scripted runs |
| `PlaygroundIOS` | `native` (iOS) | UIKit entry (`UiUIKit`): scene delegate, NSTimer ticks and frames, scheme sync; `--smoke-test [--screenshots DIR]` in a Simulator |
| `PlaygroundWinUI3` | `native` (Windows 11) | WinUI 3 entry (`UiWinUI3`): one loop on the host's frame clock (frames, 250 ms tick with resize polling, a `status …` line), scheme sync; `--shot ms:file.bmp`, `--tab-at ms:tab`, `--quit-after ms` for scripted runs |
| `PlaygroundAndroid` | `native` (Android, `foreign_library`) | Android entry (`UiAndroid`, loaded by `mbt.runtime.MbtActivity`): Choreographer frames, 250 ms tick with resize polling and a logcat `status …` line (tag `o11y-playground`), scheme sync, lifecycle (pause stops the loop) |
| `PlaygroundWeb` | `js` | Browser entry (`UiNativeDom`): mounts the same `playground_app` into `#app`, `Tick` / `Resize` timer, `requestAnimationFrame` frames, scheme sync; `#light` / `#paused` in the URL |

## Pages

- **Metrics** — stat cards with sparklines (rate, error rate, p99 vs SLO, CPU), requests / latency / CPU charts sharing one viewport and cursor (hover = linked cursor + readout card, drag = pan, ⇧drag = zoom to range, pinch or ⌘-scroll = zoom, ← → pan, + − zoom, Backspace back, 0 reset), latency percentiles ⇄ per-request heatmap with a cell readout and exemplars, legend toggles, and a 100k / 1M / 5M-sample random walk.
- **Logs** — level chips with counts, message filter, stacked volume histogram, paged stream, row expansion, "Open trace" jump.
- **Traces** — recent traces (errors-only toggle; "2k / 10k spans" open a synthetic export-job trace for stress), an overview strip (brush or drag the time window, wheel zoom, double click / Esc for the whole trace) over the waterfall (time axis, span readout on hover, click to select, ▸ to fold, drag / pinch / ⇧drag on the rows too; long traces show 30 rows and scroll with the wheel), span details (self time, critical path, events).
- **Profiles** — zoomable flame graph (click a frame to zoom into it, double click / Esc back out, frame readout) with search highlight driven by the top-functions table.
- **Analysis** — item charts over the last 300 traces: spans by service (donut; click a slice to filter the other three), slowest operations by p95 (ranked bars; click opens the slowest trace), trace duration distribution (log histogram with p50 / p95 / p99), and duration over time (scatter; click a dot to open the trace). Arrows walk the items, Enter picks.

Header: tabs, Light/Dark, Pause/Resume (paused data backfills on resume), Reset zoom.

## Run

The module is a workspace member (attach it once):

```bash
mbt-workspace ws init <your usual flags> --extra-member <path-to>/mbt-o11y/examples/playground
source "$HOME/.cache/mbt/workspaces/core/env.sh"
cd examples/playground
moon build --target native PlaygroundAppKit
"$HOLT_MOON_TARGET/native/debug/build/opraying/o11y-playground/PlaygroundAppKit/PlaygroundAppKit.exe"
```

Browser (same app through `UiNativeDom`; serve the build output next to `PlaygroundWeb/index.html`):

```bash
moon build --target js PlaygroundWeb
mkdir -p ../../scratchpad/web
cp PlaygroundWeb/index.html "$HOLT_MOON_TARGET/js/debug/build/opraying/o11y-playground/PlaygroundWeb/PlaygroundWeb.js" ../../scratchpad/web/
python3 -m http.server 8471 --bind 127.0.0.1 --directory ../../scratchpad/web   # open http://127.0.0.1:8471/ (#light, #paused)
```

Linux (GTK 4; on Linux itself, or in a container with GTK 4 and Xvfb):

```bash
moon build --target native PlaygroundGtk
"$HOLT_MOON_TARGET/native/debug/build/opraying/o11y-playground/PlaygroundGtk/PlaygroundGtk.exe"
```

iOS Simulator (cross-compiled with the `mbt-objc2` Apple C wrapper):

```bash
export MOON_CC=<path-to>/mbt-objc2/scripts/apple-cc/cc OBJC2_TARGET=ios-sim MBT_TARGET=ios-sim
moon build --target native --target-dir ../../scratchpad/ios-sim PlaygroundIOS
xcrun simctl spawn booted ../../scratchpad/ios-sim/native/debug/build/opraying/o11y-playground/PlaygroundIOS/PlaygroundIOS.exe --smoke-test --screenshots ../../scratchpad/ios
```

Windows 11 (MSVC toolchain; run it in an interactive desktop session — a
disconnected remote session composites nothing, so captures come out black):

```bat
moon build --target native PlaygroundWinUI3
PlaygroundWinUI3.exe --shot 4000:metrics.bmp --tab-at 4300:analysis --shot 6000:analysis.bmp --quit-after 6800
```

Android (arm64 emulator or device; `JNI_ANDROID_ENV` names your SDK / NDK /
JDK env script as in `mbt-jni`). Build the static library, link it into
`libmbt_o11y_playground.so` and pack it with `PlaygroundAndroid/AndroidManifest.xml`
the way `mbt-ui-native/scripts/ui-native.sh demo-android` packs its example
(`JNI_LIB_NAME=mbt_o11y_playground`):

```bash
export JNI_TARGET=android MBT_TARGET=android ANDROID_ABI=arm64-v8a ANDROID_MIN_API=28
export MOON_CC=<path-to>/mbt-jni/scripts/android-cc/cc MOON_AR=<path-to>/mbt-jni/scripts/android-cc/ar
moon build --target native --release --target-dir ../../scratchpad/android PlaygroundAndroid
adb install -r ../../scratchpad/android/o11y-playground.apk
adb shell am start -n dev.opraying.o11y.playground/mbt.runtime.MbtActivity
adb logcat -s o11y-playground   # status t=… tab=… ticks=… gestures=… tooltip=…
```

Narrow windows (under 760 pt, phones) go to one column: the header's tabs sit under the title, panel pairs stack, and the stat cards form a 2 x 2 grid.

Flags: `--tab metrics|logs|traces|profiles|analysis`, `--light`, `--paused`,
`--width W --height H`, `--fps N` (tick rate, default 4).

Scripted check (drives every page with real window events — mouse moves,
drags, ⌘/⇧ modifiers, wheel, keys — asserts on the model, the mounted tree
and the native view tree, prints the per-frame cost of a live tick, then
quits):

```bash
PlaygroundAppKit.exe --smoke-test --screenshots ../../scratchpad/playground  # also compares live partial plot repaints with full ones
```

Timings (real window events; each line is the main-thread cost per event,
including update, view, reconcile, layout and display):

```bash
PlaygroundAppKit.exe --perf                       # every chart: hover / drag / wheel zoom, 1M + 5M walk, 10k-span trace, live tick
PlaygroundAppKit.exe --perf --perf-filter walk    # sections whose name contains "walk"
PlaygroundAppKit.exe --perf --perf-loops 5        # repeat (sample with `sample <pid>` meanwhile)
PlaygroundAppKit.exe --perf-live 6                # run live for 6 s: renders, mean / max ms and busy % per tick and frame
PlaygroundAppKit.exe --perf --perf-filter raster  # rasterize each chart's plot layer alone, split by command kind, at 1x / 4x / 16x zoom
PlaygroundAppKit.exe --perf --perf-filter raster --cg-paths  # the same with CoreGraphics' own path fill and stroke (A/B)
```

Time a release build (`moon build --target native --release PlaygroundAppKit`,
`…/native/release/…/PlaygroundAppKit.exe`): debug builds run the MoonBit side
about twice as slow, while CoreGraphics costs the same.

The frame timer only sends `Frame` while a chart transition runs
(`Playground::wants_frame`), and a paused dashboard skips ticks: every
delivered message re-renders the view.

Headless tests (`native` + `js`): `moon test --target native Playground && moon test --target js Playground`.

## Adding a component

1. Port the engine into `O11y` and its shell into `O11yUi` (with tests there).
2. Give it data: extend a feed in `Playground/feeds.mbt` (seeded, clock passed in).
3. Add state + `Msg` cases in `model.mbt` (route the canvas's `InputEvent`s to the chart's `Interaction` / `ItemHover` / view), a panel in `view.mbt`, and a step in the `--smoke-test` script that uses `send_mouse_testid` / `drag_testid` / `send_wheel_testid` / `send_key`.