# opraying/o11y

Observability chart engines and components for MoonBit UI hosts, rendered through the standardized HDB1 canvas protocol (`opraying/ui-core/UiCanvas`). Custom drawings use the web Canvas 2D API from `opraying/ui-core/UiCanvas2D`.

- **Supported targets**: `native+js`

## Packages

| Package | Target | Role |
| --- | --- | --- |
| `opraying/o11y/O11y` | `native+js` | Pure zero-FFI observability engines (`LogStore`, `TraceModel`, `ProfileNode`), interactive views (`WaterfallView`, `FlameView`) and HDB1 renderers (`render_flame`, `render_waterfall`, `render_log_volume`) built on `opraying/charts/ChartsCore` |
| `opraying/o11y/O11yUi` | `native+js` | Domain `ViewNode` component shells (`flame_graph_chart`, `flame_view_chart`, `trace_waterfall_chart`, `trace_waterfall_view`, `log_volume_chart`, `log_list`, `trace_list`, `fill_canvas_node`) mounted on `ui:custom:canvas` (generic chart shells live in `opraying/charts/ChartsUi`) |

## Usage

Add to `moon.mod`:

```json
"import": {
  "opraying/o11y": "0.3.4"
}
```

Render a time-series chart with `ChartsCore` + `ChartsUi`:

```moonbit
let store = @ChartsCore.TimeSeriesStore::new(series=1)
store.set_data([0.0, 1000.0, 2000.0], [[1.0, 5.0, 2.0]])
let engine = @ChartsCore.ChartEngine::new(["latency"])
engine.attach(store)
let chart = @ChartsUi.time_series_chart(engine, width=320.0, height=120.0)
```

Draw custom HDB1 batches with the Canvas 2D API (`opraying/ui-core/UiCanvas2D`):

```moonbit
let ctx = @UiCanvas2D.Context2D::new()
ctx.set_fill_style("#0f172a") |> ignore
ctx.fill_rect(0.0, 0.0, 120.0, 40.0)
let batch : Bytes = ctx.to_bytes()
```

## Runtime Caveats

- `O11y` has zero `ViewNode` or OS/DOM FFI dependencies and compile on both `native` and `js`.
- Data (`emit_plot` / `render_plot`) and interactive cursor/selection overlays (`emit_overlay` / `render_overlay`) are emitted separately so pointer motion does not re-render underlying series data.
- Colors: `ChartTheme::from_design(skin.design(), dark~)` maps tailwind tokens (`foreground`, `muted-foreground`, `border`, `popover`, `primary`, `destructive`, `info`, `warning`, `success`, `chart-1..5`) onto the chart theme.
- Motion: give the engine a clock with `engine.advance(now_ms)` every display frame while `is_animating()`; the y-domain and focus dim then ease along its `MotionCurve`. Without a clock they change instantly.
- Input: interactive shells take `on_input` and set `input_enabled` on their canvas, so the host streams raw pointer / wheel / pinch / key events (`@UiHostCore.InputEvent`). Feed them to `engine.handle_input` (or `Interaction::handle` + `apply_intents` for linked charts), `WaterfallView::handle_input` / `handle_overview_input`, `FlameView::handle_input` or an `ItemHover`; each returns whether to redraw. Gestures: hover readout, drag pan, Shift+drag brush, pinch or Cmd/Ctrl+wheel zoom, horizontal wheel pan, double click / Esc / `0` reset, Backspace back, arrows pan or walk items. Hosts without the input stream show the charts statically.
- Cost: frames follow the plot width, not the data. Dense series and every area wash render as pixel-column `FillBand`s (rasterized per column on CoreGraphics), plots are cached by the samples their window draws (live appends beyond a panned view cost nothing), and heatmap / waterfall layers are memoized (`BatchMemo`) under thin hover layers. Give long traces `WaterfallView::new(max_rows~)` so the rows canvas stays one screenful. Every message a host delivers re-renders the view, so send display frames only while `is_animating()`.
- `O11yUi` charts emit `ui:custom:canvas` nodes (inside a `ui:zstack` for `time_series_canvas`); ensure your `opraying/ui-host` session registers the canvas view plugin (`register_canvas_view` or `register_default_plugins`).

## Playground

`examples/playground` is a separate, unpublished module with a live dashboard that runs every component on synthetic metrics, logs, traces and a CPU profile in a native window; see [its README](examples/playground/README.md).

## Changelog & License

See [CHANGELOG.md](CHANGELOG.md) and [LICENSE](LICENSE) (Apache-2.0).