# opraying/o11y

Observability charts for MoonBit UI hosts, rendered through the
standardized HDB1 canvas protocol (`opraying/ui-host/UiCanvas`,
replayed by Apple CG / Android Canvas / Windows D2D / Linux Cairo / Web
Canvas2D drivers).

Packages:

- `O11y` — pure engines (no ViewNode, zero FFI, `native+js`):
  `TimeSeriesStore` (columnar + min/max pyramid + M4 trace), `ChartEngine`
  (follow/zoom/pan/cursor viewport), HDB1 plot/overlay renderers,
  `HeatmapStore`, flame-graph profile layout, trace waterfall model.
- `WebCanvas` — a Canvas2D-style standardized facade
  (path/fill/stroke/dash/text-state) that compiles to HDB1 batches, so chart
  code is written once against familiar web-canvas vocabulary.
- `O11yUi` — ViewNode component shells (`time_series_chart`, `heatmap`,
  `flame_graph`, `trace_waterfall`) mounting engines onto
  `ui:custom:canvas`, with pan/zoom gesture callbacks.