# opraying/o11y

Observability chart engines and components for MoonBit UI hosts, rendered through the standardized HDB1 canvas protocol (`opraying/ui-host/UiCanvas`) and accompanied by a Canvas2D-style `WebCanvas` facade.

- **Supported targets**: `native+js`

## Packages

| Package | Target | Role |
| --- | --- | --- |
| `opraying/o11y/O11y` | `native+js` | Pure zero-FFI engines (`TimeSeriesStore`, `ChartEngine`, `HeatmapStore`, `LogStore`, `TraceModel`, `ProfileNode`), the input model (`Interaction` → `ChartIntent`, `ChartTarget` / `apply_intents`, `Viewport1D`, `ItemHover`), interactive views (`WaterfallView`, `FlameView`) and HDB1 renderers (`render_plot`, `render_overlay`, `render_merged`, `render_bars`, `render_heatmap`, `render_flame`, `render_waterfall`, `render_log_volume`, `render_donut`, `render_ranked_bars`, `render_histogram`, `render_scatter`, `render_sparkline`) |
| `opraying/o11y/WebCanvas` | `native+js` | Canvas2D-style facade (`CanvasCtx`, `TextAlign`, `TextBaseline`) compiling state, paths, dashes, bitmaps, and text to canonical HDB1 batches |
| `opraying/o11y/O11yUi` | `native+js` | `ViewNode` component shells (`time_series_chart`, `time_series_canvas`, `bar_chart`, `heatmap_chart`, `flame_graph_chart`, `flame_view_chart`, `trace_waterfall_chart`, `trace_waterfall_view`, `item_chart`, `sparkline`, `log_volume_chart`, `log_list`, `trace_list`) mounted on `ui:custom:canvas` |

## Usage

Add to `moon.mod`:

```json
"import": {
  "opraying/o11y": "0.3.4"
}
```

Render a time-series chart with `O11y` + `O11yUi`:

```moonbit
let store = @O11y.TimeSeriesStore::new(series=1)
store.set_data([0.0, 1000.0, 2000.0], [[1.0, 5.0, 2.0]])
let engine = @O11y.ChartEngine::new(["latency"])
engine.attach(store)
let chart = @O11yUi.time_series_chart(engine, width=320.0, height=120.0)
```

Draw directly to HDB1 bytes using `WebCanvas`:

```moonbit
let ctx = @WebCanvas.CanvasCtx::new()
ctx.set_fill_style(bg_color)
ctx.fill_rect(0.0, 0.0, 120.0, 40.0)
let batch : Bytes = ctx.to_bytes()
```

## Runtime Caveats

- `O11y` and `WebCanvas` have zero `ViewNode` or OS/DOM FFI dependencies and compile on both `native` and `js`.
- Data (`emit_plot` / `render_plot`) and interactive cursor/selection overlays (`emit_overlay` / `render_overlay`) are emitted separately so pointer motion does not re-render underlying series data.
- Colors: `ChartTheme::from_design(skin.design(), dark~)` maps tailwind tokens (`foreground`, `muted-foreground`, `border`, `popover`, `primary`, `destructive`, `info`, `warning`, `success`, `chart-1..5`) onto the chart theme.
- Motion: give the engine a clock with `engine.advance(now_ms)` every display frame while `is_animating()`; the y-domain and focus dim then ease along its `MotionCurve`. Without a clock they change instantly.
- Input: interactive shells take `on_input` and set `input_enabled` on their canvas, so the host streams raw pointer / wheel / pinch / key events (`@UiHostCore.InputEvent`). Feed them to `engine.handle_input` (or `Interaction::handle` + `apply_intents` for linked charts), `WaterfallView::handle_input` / `handle_overview_input`, `FlameView::handle_input` or an `ItemHover`; each returns whether to redraw. Gestures: hover readout, drag pan, Shift+drag brush, pinch or Cmd/Ctrl+wheel zoom, horizontal wheel pan, double click / Esc / `0` reset, Backspace back, arrows pan or walk items. Hosts without the input stream show the charts statically.
- Cost: frames follow the plot width, not the data. Dense series and every area wash render as pixel-column `FillBand`s (rasterized per column on CoreGraphics), plots are cached by the samples their window draws (live appends beyond a panned view cost nothing), and heatmap / waterfall layers are memoized (`BatchMemo`) under thin hover layers. Give long traces `WaterfallView::new(max_rows~)` so the rows canvas stays one screenful. Every message a host delivers re-renders the view, so send display frames only while `is_animating()`.
- `O11yUi` charts emit `ui:custom:canvas` nodes (inside a `ui:zstack` for `time_series_canvas`); ensure your `opraying/ui-host` session registers the canvas view plugin (`register_canvas_view` or `register_default_plugins`).

## Playground

`cmd/playground` is a separate, unpublished module with a live dashboard that runs every component on synthetic metrics, logs, traces and a CPU profile in a native window; see [its README](cmd/playground/README.md).

## Changelog & License

See [CHANGELOG.md](CHANGELOG.md) and [LICENSE](LICENSE) (Apache-2.0).