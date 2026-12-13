# opraying/o11y

Observability chart engines and components for MoonBit UI hosts, rendered through the standardized HDB1 canvas protocol (`opraying/ui-host/UiCanvas`) and accompanied by a Canvas2D-style `WebCanvas` facade.

- **Supported targets**: `native+js`

## Packages

| Package | Target | Role |
| --- | --- | --- |
| `opraying/o11y/O11y` | `native+js` | Pure zero-FFI engines (`TimeSeriesStore`, `ChartEngine`, `HeatmapStore`, `LogStore`, `TraceModel`, `ProfileNode`) and HDB1 renderers (`render_plot`, `render_overlay`, `render_merged`, `render_bars`, `render_heatmap`, `render_flame`, `render_waterfall`, `render_log_volume`) |
| `opraying/o11y/WebCanvas` | `native+js` | Canvas2D-style facade (`CanvasCtx`, `TextAlign`, `TextBaseline`) compiling state, paths, dashes, bitmaps, and text to canonical HDB1 batches |
| `opraying/o11y/O11yUi` | `native+js` | `ViewNode` component shells (`time_series_chart`, `time_series_canvas`, `bar_chart`, `heatmap_chart`, `flame_graph_chart`, `trace_waterfall_chart`, `log_volume_chart`, `log_list`, `trace_list`) mounted on `ui:custom:canvas` |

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
- `O11yUi` charts emit `ui:custom:canvas` nodes; ensure your `opraying/ui-host` session registers the canvas view plugin (`register_canvas_view` or `register_default_plugins`).

## Changelog & License

See [CHANGELOG.md](CHANGELOG.md) and [LICENSE](LICENSE) (Apache-2.0).
