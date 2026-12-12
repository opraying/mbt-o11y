# Changelog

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



