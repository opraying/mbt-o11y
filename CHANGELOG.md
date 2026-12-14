# Changelog

## [Unreleased]

- `tooltip_card` fades out as well as in (presence exit); a leaving card stops being addressable by its `testid` at once.
- Breaking: charts draw with HDB1 paths. Series lines are one round-joined `StrokePath` (monotone cubic when the points are sparse), the area wash is one linear-gradient `FillPath` (`emit_area_wash` loses `bands`), grids, thresholds and annotations are dashed paths, and axis / tooltip labels use `DrawText` alignment. `WebCanvas` `fill` / `stroke` / `fill_text` emit paths and aligned text. Requires `opraying/ui-host` with `FillPath` / `StrokePath` / `TextAlign`.
- Design tokens: `ChartTheme::from_design(spec, dark~)` derives every chart color (ink, grid, popover surface, categorical palette, semantic series colors) from an `opraying/tailwind` design system, so charts follow the app skin.
- Motion: `ChartEngine` eases the y-domain and the focus dim along an `opraying/motion` curve (`new(..., motion~)`, `set_motion`, `advance(now_ms)`, `is_animating`, `series_opacity`, `target_y_range`); without a clock both change instantly.
- `ChartEngine::plot_batch(rect, theme)` caches the data layer by its inputs; `tooltip_model` / `TooltipModel` expose the cursor readout.
- Breaking (`O11yUi`): `time_series_canvas` is a `ui:zstack` of the cached plot canvas, the overlay canvas (input) and a native tooltip card (popover tokens, spring-tracked position, fade-in; removed at once when the pointer leaves); `native_tooltip=false` draws the readout on the canvas instead. New `time_series_plot_rect`, `tooltip_card`.
- Interaction model: `Interaction` turns a canvas's `@UiHostCore.InputEvent` stream into `ChartIntent`s in plot fractions: hover / leave, drag pan, Shift+drag brush (`InteractionConfig::overview` swaps them), click / double click, horizontal or Shift wheel pan, Cmd/Ctrl/Alt wheel and pinch zoom around the pointer, and keys (arrows pan, Alt+arrows step the cursor, Up/Down or `+`/`-` zoom, Esc cancels a brush or resets, `0` resets, Backspace steps back, End follows). Continuous gestures open one undo step. `ChartTarget` / `apply_intents` apply them to linked charts; `Viewport1D` is the same viewport for non-time-series charts. `ChartEngine::interaction` / `handle_input` wire an engine directly.
- Breaking (`ChartEngine`): pans and zooms are clamped to the data and resume following on reaching the live tail; gestures settle a followed viewport first, so they apply to what is on screen. New `step_cursor`.
- `WaterfallView`: an interactive waterfall with its own time viewport (rows: hover readout, click select, chevron fold, drag pan, Shift+drag brush, pinch / Cmd+wheel zoom, keys) and an overview strip (`render_overview`, `handle_overview_input`: brush a window, drag it, click to centre, wheel / pinch zoom, double click for the whole trace). `render_waterfall` gains `view~`, `hover_row~`, `axis_height~` (time axis, clipped rounded bars); breaking: `segmented~` defaults to `false`.
- `FlameView`: zoomable flame graph (click a frame to zoom into it, drag pan, pinch / wheel zoom, double click or Esc to reset) with a frame readout; frames get 1 px gutters and rounded corners.
- Heatmap cell readout: `heatmap_tooltip` (time, latency band, requests, column share, exemplar trace).
- Item charts sharing `ItemHover` (pointer hover and click, arrow keys walk items, Enter picks, Esc clears): `render_donut` / `donut_hit` / `donut_tooltip`, `render_ranked_bars` (top-N), `histogram_of` / `render_histogram` (log bins, marker lines) / `quantile`, `render_scatter` / `scatter_hit` / `scatter_position`, and `render_sparkline`.
- Breaking (`O11yUi`): `o11y_canvas_node(on_input~, wheel~, cursor~)` streams host input from the canvas leaf; `time_series_canvas` / `time_series_chart` take `on_input` / `on_change` instead of the pan / zoom / pointer callbacks. New `trace_waterfall_view` (+ `waterfall_rect`, `waterfall_overview_height`), `flame_view_chart` (+ `flame_rect`), `heatmap_chart(on_input~, pointer~)` (+ `heatmap_rect`), `item_chart` / `item_rect`, `sparkline`. Requires `opraying/ui-host` with the input stream (`input_enabled`).
- Performance: traces with more than 0.5 points per plot pixel render from pixel-column bands as one HDB1 `FillBand` per run for the line, and every area wash (dense or sparse, the sparse curve sampled per column) is a `FillBand` down to the baseline, so raster cost follows the plot width instead of the sample count and hosts can rasterize it per column (dragging a 1M-sample chart on the AppKit playground: 78 → 1.4 ms per event, release build). Requires `opraying/ui-host` with `FillBand`.
- Performance: `HeatmapStore` prunes old columns in batches (when it holds twice `max_columns`) instead of walking every column on each observation; the live metrics tick spent about a sixth of its time there. Sparkline fills are a `FillBand` like chart washes.
- Performance: a followed chart with a full window steps by whole plot pixels (`sync_follow`), so between steps new samples only change the plot's right end. `ChartEngine::plot_damage` names each `plot_batch` and, for such frames, the rect to repaint; `time_series_canvas` passes it as the canvas `damage` prop and hosts that support it (AppKit) repaint just that strip. Live ticks on the playground's metrics page went from about 4.9 to 4.0 ms. Requires `opraying/ui-host` with `CanvasDamage`. `range_minmax` covers ranges with the largest aligned pyramid blocks at every level (O(8 · levels) whatever the range), and the M4 trace reuses its scratch state per column.
- Performance: `ChartEngine::plot_batch` keys its cache on the samples the window draws (`TimeSeriesStore::window_sig`), so live data streaming in beyond a panned or zoomed view no longer re-renders it. `max_points` trims advance a logical head and compact in batches instead of copying every column on each append at the cap.
- `BatchMemo[K]`: memo for one encoded draw batch keyed by its inputs. `HeatmapStore::render_bytes` memoizes the heatmap (pixels showing the same columns merge into one cell, percentile lines reuse the aggregated columns); `WaterfallView::render_rows_bytes` / `render_hover` and `render_overview_lanes_bytes` / `render_overview_window` split the waterfall into memoized layers under thin hover and window layers. Canvases skip a fully transparent background fill.
- `WaterfallView::new(max_rows~)`: long traces show one screenful of rows and scroll inside the canvas (plain wheel; `visible_rows`, `scrollable`, `first_row`, `reveal_row`, scroll thumb); the overview paints per-pixel lane coverage once spans outnumber its pixel rows. `TraceModel::row` / `row_index` look rows up without copying them. `trace_waterfall_view` layers the memoized rows and lanes under the input canvases and captures the vertical wheel only when the rows scroll.
- Breaking (`TooltipRow`): `color` is optional (`TooltipRow::detail` rows have no swatch); `TooltipModel` gains `y` for pointer-anchored cards.

## [0.3.4] - 2026-12-12

_Milestone m1: pin-update._

## [0.3.3] - 2026-12-12

_Milestone m0: pin-update._

## [0.3.2] - 2026-12-12

_Milestone m0: pin-update, unpublished._

## 0.3.2

- `sync_o11y_canvas` sizes the batch from the canvas `stats` reply when the node has no layout frame (new `o11y_canvas_size`). Hosts that leave layout to the platform, such as the browser, never give the fill canvas a frame, so the chart stayed blank there. Requires `opraying/ui-host` 0.1.63 (`canvas_stats_size`).

## 0.3.1

- List components accept a `width=0` fill mode.

## 0.3.0

- Trace summaries and log/trace lists.
- Segmented waterfall with tree guides and collapse.

## 0.2.3

- New `render_bars` engine.
- Fill canvas node and the `sync_o11y_canvas` helper.

## 0.2.2

- Label contrast by background luminance.
- Waterfall shell minimap height fixes.

## 0.2.1

- Log volume chart shell.

## 0.2.0

- Unit formatting, annotations, and cursor readout.
- Log store + histogram, heatmap exemplars, waterfall minimap, pointermove.

## 0.1.5

- `range_minmax` raw-scan path for sub-pyramid ranges.

## 0.1.4

- Aligned dependency pins (`ui-host@0.1.46`, `ui-kit@0.7.31`).

## 0.1.3

- Aligned dependency pins (`ui-host@0.1.43`, `ui-kit@0.7.28`).

## 0.1.2

- Bar chart shell for categorical counts.

## 0.1.1

- First release: observability chart engines, the `WebCanvas` facade, and UI shells
  (time series, heatmap, flame graph, trace waterfall).