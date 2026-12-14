///|
/// Hover readout shared by the canvas tooltip (`emit_overlay`) and native
/// tooltip cards (`O11yUi`): time header plus one row per visible series.

///|
#derive(Eq, Debug)
pub(all) struct TooltipRow {
  /// Swatch color; `None` draws no swatch (detail rows).
  color : @color.Color?
  label : String
  value : String
  /// Focus dim of the series (1 = not dimmed).
  opacity : Double
}

///|
#derive(Eq, Debug)
pub(all) struct TooltipModel {
  /// Anchor x in canvas coordinates (crosshair or pointer).
  x : Double
  /// Anchor y for pointer-following cards; `None` pins the card to the
  /// top of the plot (crosshair readouts).
  y : Double?
  header : String
  rows : Array[TooltipRow]
}

///|
/// Detail row without a swatch.
pub fn TooltipRow::detail(label : String, value : String) -> TooltipRow {
  { color: None, label, value, opacity: 1.0, }
}

///|
/// Series row with a color swatch.
pub fn TooltipRow::series(
  color : @color.Color,
  label : String,
  value : String,
  opacity~ : Double = 1.0,
) -> TooltipRow {
  { color: Some(color), label, value, opacity, }
}

///|
/// Readout at the cursor, or `None` without a cursor inside the plot.
pub fn tooltip_model(
  engine : ChartEngine,
  rect : @chart.PlotRect,
  theme : ChartTheme,
) -> TooltipModel? {
  guard engine.cursor_frac() is Some(fc) && fc >= 0.0 && fc <= 1.0 else {
    return None
  }
  let values = engine.cursor_values()
  let rows : Array[TooltipRow] = []
  for s, col in engine.series() {
    if !col.show || s >= values.length() {
      continue
    }
    let value = match values[s] {
      Some(v) => format_value(v, unit=engine.unit())
      None => "—"
    }
    rows.push(
      TooltipRow::series(
        theme.series_color(s),
        col.label,
        value,
        opacity=engine.series_opacity(s),
      ),
    )
  }
  if rows.is_empty() {
    return None
  }
  let header = match engine.store() {
    Some(st) if engine.cursor_index() >= 0 &&
      engine.cursor_index() < st.length() =>
      format_time_clock(st.x(engine.cursor_index()))
    _ => ""
  }
  Some({ x: rect.plot_x(fc).round() + 0.5, y: None, header, rows, })
}

///|
/// Estimated card size `(w, h)` at `font_size` (padding 10 / 8, 16 px rows).
pub fn TooltipModel::size(
  self : TooltipModel,
  font_size~ : Double = 11.0,
) -> (Double, Double) {
  let mut label_w = estimate_text_width(self.header, font_size)
  let mut value_w = 0.0
  for row in self.rows {
    let swatch = if row.color is Some(_) { 14.0 } else { 0.0 }
    label_w = label_w.max(estimate_text_width(row.label, font_size) + swatch)
    value_w = value_w.max(estimate_text_width(row.value, font_size))
  }
  (
    20.0 + label_w + 16.0 + value_w,
    16.0 + 16.0 * (self.rows.length() + 1).to_double() - 2.0,
  )
}

///|
/// Top-left of a `w` x `h` card: right of the anchor (below it for
/// pointer cards), flipped to the other side when it would leave `bounds`.
pub fn TooltipModel::origin(
  self : TooltipModel,
  bounds : @chart.PlotRect,
  w : Double,
  h~ : Double = 0.0,
) -> (Double, Double) {
  let gap = 12.0
  let mut x = self.x + gap
  if x + w > bounds.x + bounds.w {
    x = self.x - gap - w
  }
  let x = x.max(bounds.x + 2.0)
  match self.y {
    None => (x, bounds.y + 6.0)
    Some(ay) => {
      let mut y = ay + gap
      if y + h > bounds.y + bounds.h {
        y = ay - gap - h
      }
      (x, y.max(bounds.y + 2.0))
    }
  }
}
