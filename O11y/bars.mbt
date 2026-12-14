///|
/// Categorical bar chart renderer (positive/negative values, zero
/// baseline, value + category labels). Extracted from the O11yUi shell so
/// host sync paths can rebuild batches at the laid-out frame size.

///|
fn truncate_bar_label(s : String, max_chars : Int32) -> String {
  if max_chars <= 0 {
    return ""
  }
  let sb = StringBuilder()
  let mut n = 0
  for c in s {
    if n >= max_chars - 1 {
      sb.write_string("…")
      return sb.to_string()
    }
    sb.write_char(c)
    n = n + 1
  }
  sb.to_string()
}

///|
/// Render `(label, value)` bars into a `width`×`height` plot filling
/// `rect`. Label ink adapts to `bg` luminance (dark text on light bg).
pub fn render_bars(
  entries : Array[(String, Double)],
  rect : @chart.PlotRect,
  palette~ : Array[@color.Color] = [],
  bg~ : @color.Color = @color.Color::rgba(r=24, g=24, b=27, a=255),
) -> @UiCanvas.DrawBatchBuilder {
  let b = @UiCanvas.DrawBatchBuilder::new()
  let (br, bgc, bb, ba) = (
    bg.r().to_double() / 255.0,
    bg.g().to_double() / 255.0,
    bg.b().to_double() / 255.0,
    bg.a().to_double() / 255.0,
  )
  if ba > 0.0 {
    b.fill_rect(rect.x, rect.y, rect.w, rect.h, br, bgc, bb, a=ba)
  }
  let lum = 0.299 * br + 0.587 * bgc + 0.114 * bb
  let (lr2, lg2, lb2) = if lum > 0.6 {
    (0.15, 0.15, 0.18)
  } else {
    (1.0, 1.0, 1.0)
  }
  let pal = if palette.length() == 0 { flame_palette() } else { palette }
  let mut max_v = 0.0
  let mut min_v = 0.0
  for (_, v) in entries {
    if v > max_v {
      max_v = v
    }
    if v < min_v {
      min_v = v
    }
  }
  let range_v = (max_v - min_v).max(1.0e-9)
  let zero_y = rect.y + rect.h * (max_v / range_v)
  b.draw_line(
    rect.x,
    zero_y,
    rect.x + rect.w,
    zero_y,
    1.0,
    lr2,
    lg2,
    lb2,
    a=0.35,
  )
  let n = entries.length().max(1)
  let slot_w = rect.w / n.to_double()
  let bar_w = (slot_w * 0.62).max(2.0)
  let mut i = 0
  while i < entries.length() {
    let (label, v) = entries[i]
    let h = (v.abs() / range_v * rect.h).max(0.0)
    let x = rect.x + i.to_double() * slot_w + (slot_w - bar_w) / 2.0
    let y = if v >= 0.0 { zero_y - h } else { zero_y }
    let col = pal[i % pal.length()]
    if h > 0.0 {
      b.fill_rect(
        x,
        y,
        bar_w,
        h.max(1.0),
        col.r().to_double() / 255.0,
        col.g().to_double() / 255.0,
        col.b().to_double() / 255.0,
        a=col.a().to_double() / 255.0,
      )
    }
    let val_text = v.round().to_int().to_string()
    let vw = val_text.length().to_double() * 6.0
    let vy = if v >= 0.0 { y - 3.0 } else { y + h + 12.0 }
    b.draw_text(
      val_text,
      x + (bar_w - vw) / 2.0,
      vy,
      10.0,
      lr2,
      lg2,
      lb2,
      a=0.9,
    )
    let max_chars = (slot_w / 6.0).floor().to_int().max(1)
    let lab = truncate_bar_label(label, max_chars)
    let lw = lab.length().to_double() * 6.0
    b.draw_text(
      lab,
      x + (bar_w - lw) / 2.0,
      rect.y + rect.h + 12.0,
      10.0,
      lr2,
      lg2,
      lb2,
      a=0.75,
    )
    i = i + 1
  }
  b
}
