# opraying/o11y — Consumer Guide

## Architecture

`opraying/o11y` splits pure data/rendering engines (`O11y`) and a Canvas2D-compatible command encoder (`WebCanvas`) from `Ui`-ready chart shells (`O11yUi`). All rendering targets the canonical HDB1 binary protocol (`opraying/ui-host/UiCanvas`), keeping data layers and interactive cursor/selection overlays separate.

## Packages

- `opraying/o11y/O11y` (`native+js`): `TimeSeriesStore`, `ChartEngine`, `HeatmapStore`, `LogStore`, `TraceModel`, `ProfileNode`, `ChartTheme`, `render_plot`, `render_overlay`, `render_merged`, `render_bars`, `render_heatmap`, `render_flame`, `render_waterfall`, `render_log_volume`.
- `opraying/o11y/WebCanvas` (`native+js`): `CanvasCtx`, `TextAlign`, `TextBaseline`.
- `opraying/o11y/O11yUi` (`native+js`): `time_series_chart`, `time_series_canvas`, `bar_chart`, `heatmap_chart`, `flame_graph_chart`, `trace_waterfall_chart`, `log_volume_chart`, `log_list`, `trace_list`, `sync_o11y_canvas`, `o11y_canvas_size`.

## Common Usage Patterns

```moonbit
// Time-series engine + ViewNode chart with pan/zoom callbacks
let store = @O11y.TimeSeriesStore::new(series=1)
store.set_data([0.0, 1000.0, 2000.0], [[12.0, 18.0, 15.0]])
let engine = @O11y.ChartEngine::new(["p50"])
engine.attach(store)
let node = @O11yUi.time_series_chart(
  engine,
  width=400.0,
  height=160.0,
  on_pan_move=Some(fn(g) { engine.pan_by(g.dx) }),
  on_zoom=Some(fn(g) { engine.zoom_at(g.factor, g.anchor_x) }),
)
```

- Use `WebCanvas::CanvasCtx::new()` when writing custom HDB1 drawings with Canvas2D calls (`begin_path`, `move_to`, `line_to`, `stroke`, `fill_text`, `to_bytes`).

## Consumer Invariants & Pitfalls

- **Register the canvas view**: `O11yUi` mounts onto `ui:custom:canvas`; register the host canvas plugin on your `UiHostSession` or `MockNativeHost` (`register_canvas_view` / `register_default_plugins`) before flushing.
- **Keep plot and overlay passes separate**: call `render_plot` when data or viewport changes and `render_overlay` on pointer movement instead of rebuilding both on every hover event.
- **Update pixel width before sampling**: call `engine.set_width_px(w)` so `TimeSeriesStore::trace` M4 downsampling matches the canvas width.
- **Use `sync_o11y_canvas` for resize-driven redraws**: query `o11y_canvas_size(session, id)` when rendering directly into host sessions.
