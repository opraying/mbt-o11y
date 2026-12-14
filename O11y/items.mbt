///|
/// Item charts: donut, ranked bars, histogram, scatter and sparkline. Their
/// marks are discrete items, so they share one interaction model,
/// `ItemHover`: the pointer hovers an item (readout card), a click picks
/// it, arrows walk the items, Enter picks and Esc clears. Every renderer
/// takes the hovered index and highlights it.

///|
#derive(Eq, Debug)
pub(all) enum PickAction {
  Idle
  Redraw
  Pick(Int32)
}

///|
pub struct ItemHover {
  priv input : Interaction
  priv mut hover : Int32?
  priv mut pointer : (Double, Double)?
}

///|
pub fn ItemHover::new() -> ItemHover {
  {
    input: Interaction::new(config={
      ..InteractionConfig::default(),
      drag: Nothing,
      shift_drag: Nothing,
      vertical_wheel: Ignore,
      double_click_resets: false,
    }),
    hover: None,
    pointer: None,
  }
}

///|
pub fn ItemHover::hovered(self : ItemHover) -> Int32? {
  self.hover
}

///|
pub fn ItemHover::pointer(self : ItemHover) -> (Double, Double)? {
  self.pointer
}

///|
pub fn ItemHover::clear(self : ItemHover) -> Unit {
  self.hover = None
  self.pointer = None
}

///|
/// Feed one input event. `hit` maps a canvas point to an item index and
/// `count` is the number of items (keyboard walking).
pub fn ItemHover::handle(
  self : ItemHover,
  ev : @UiHostCore.InputEvent,
  rect : @chart.PlotRect,
  count : Int32,
  hit : (Double, Double) -> Int32?,
) -> PickAction {
  match ev {
    Key({ key, down: true, .. }) if count > 0 => {
      let step = fn(d : Int32) -> PickAction {
        let i = match self.hover {
          Some(i) => (i + d + count) % count
          None => if d > 0 { 0 } else { count - 1 }
        }
        self.hover = Some(i)
        // Keyboard readouts sit at the item; the caller anchors them.
        self.pointer = None
        Redraw
      }
      return match key {
        "ArrowRight" | "ArrowDown" => step(1)
        "ArrowLeft" | "ArrowUp" => step(-1)
        "Enter" | " " =>
          match self.hover {
            Some(i) => Pick(i)
            None => Idle
          }
        "Escape" =>
          if self.hover is Some(_) {
            self.clear()
            Redraw
          } else {
            Idle
          }
        _ => Idle
      }
    }
    _ => ()
  }
  let mut out : PickAction = PickAction::Idle
  for intent in self.input.handle(ev, rect) {
    match intent {
      Hover(x, y, _) => {
        let h = hit(x, y)
        let moved = self.pointer != Some((x, y))
        self.pointer = Some((x, y))
        if h != self.hover || (moved && h is Some(_)) {
          self.hover = h
          if out is Idle {
            out = Redraw
          }
        }
      }
      Leave =>
        if self.hover is Some(_) || self.pointer is Some(_) {
          self.clear()
          if out is Idle {
            out = Redraw
          }
        }
      Click(x, y, _, _) =>
        match hit(x, y) {
          Some(i) => out = Pick(i)
          None => ()
        }
      _ => ()
    }
  }
  out
}

///|
fn ItemHover::anchor(
  self : ItemHover,
  fallback : (Double, Double),
) -> (Double, Double) {
  self.pointer.unwrap_or(fallback)
}

///|
fn rgba_of(c : @color.Color) -> (Double, Double, Double, Double) {
  color_rgba(c)
}

///|
fn item_color(theme : ChartTheme, i : Int32, c : @color.Color?) -> @color.Color {
  match c {
    Some(c) => c
    None => theme.palette[i % theme.palette.length().max(1)]
  }
}

// --- Donut -----------------------------------------------------------------

///|
pub(all) struct DonutDatum {
  label : String
  value : Double
  color : @color.Color?
}

///|
/// Angles (radians, clockwise from 12 o'clock) of each slice.
pub fn donut_angles(data : Array[DonutDatum]) -> Array[(Double, Double)] {
  let total = data.fold(init=0.0, fn(a, d) { a + d.value.max(0.0) })
  let out : Array[(Double, Double)] = []
  let mut a = 0.0
  for d in data {
    let sweep = if total > 0.0 {
      d.value.max(0.0) / total * 2.0 * @math.PI
    } else {
      0.0
    }
    out.push((a, a + sweep))
    a = a + sweep
  }
  out
}

///|
fn donut_geometry(rect : @chart.PlotRect) -> (Double, Double, Double) {
  let r = (rect.w.min(rect.h) / 2.0 - 6.0).max(4.0)
  (rect.x + rect.w / 2.0, rect.y + rect.h / 2.0, r)
}

///|
/// Slice under canvas `(x, y)`.
pub fn donut_hit(
  data : Array[DonutDatum],
  rect : @chart.PlotRect,
  x : Double,
  y : Double,
  inner~ : Double = 0.62,
) -> Int32? {
  let (cx, cy, r) = donut_geometry(rect)
  let dx = x - cx
  let dy = y - cy
  let d = (dx * dx + dy * dy).sqrt()
  if d > r + 4.0 || d < r * inner - 2.0 {
    return None
  }
  // Clockwise from 12 o'clock.
  let mut ang = @math.atan2(dx, -dy)
  if ang < 0.0 {
    ang = ang + 2.0 * @math.PI
  }
  for i, span in donut_angles(data) {
    if ang >= span.0 && ang < span.1 {
      return Some(i)
    }
  }
  None
}

///|
fn ring_path(
  cx : Double,
  cy : Double,
  r0 : Double,
  r1 : Double,
  a0 : Double,
  a1 : Double,
) -> Array[@UiCanvas.PathVerb] {
  let n = ((a1 - a0) / 0.05).ceil().to_int().max(2)
  let pt = fn(r : Double, a : Double) {
    (cx + r * @math.sin(a), cy - r * @math.cos(a))
  }
  let out : Array[@UiCanvas.PathVerb] = []
  let (sx, sy) = pt(r1, a0)
  out.push(MoveTo(sx, sy))
  for k in 1..<=n {
    let (x, y) = pt(r1, a0 + (a1 - a0) * k.to_double() / n.to_double())
    out.push(LineTo(x, y))
  }
  for k in 0..<=n {
    let (x, y) = pt(r0, a1 - (a1 - a0) * k.to_double() / n.to_double())
    out.push(LineTo(x, y))
  }
  out.push(Close)
  out
}

///|
/// Donut chart in `rect`: one ring segment per datum (1.5 px gaps), the
/// hovered one pulled out and the rest dimmed, total (or the hovered
/// value) in the hole.
pub fn render_donut(
  data : Array[DonutDatum],
  rect : @chart.PlotRect,
  theme : ChartTheme,
  hover~ : Int32? = None,
  inner~ : Double = 0.62,
  unit~ : String = "",
  caption~ : String = "total",
) -> @UiCanvas.DrawBatchBuilder {
  let out = @UiCanvas.DrawBatchBuilder::new()
  let (cx, cy, r) = donut_geometry(rect)
  let total = data.fold(init=0.0, fn(a, d) { a + d.value.max(0.0) })
  let gap = 1.5 / r
  for i, span in donut_angles(data) {
    let (a0, a1) = span
    if a1 - a0 <= gap {
      continue
    }
    let hovered = hover == Some(i)
    let grow = if hovered { 4.0 } else { 0.0 }
    let (cr, cg, cb, ca) = rgba_of(item_color(theme, i, data[i].color))
    let alpha = match hover {
      Some(_) if !hovered => ca * 0.45
      _ => ca
    }
    out.fill_path(
      ring_path(
        cx,
        cy,
        r * inner,
        r - 4.0 + grow,
        a0 + gap / 2.0,
        a1 - gap / 2.0,
      ),
      Solid(cr, cg, cb, alpha),
    )
  }
  let (tr, tg, tb, _) = rgba_of(theme.text)
  let (mr, mg, mb, _) = rgba_of(theme.muted)
  let (value, label) = match hover {
    Some(i) if i < data.length() => {
      let share = if total > 0.0 { data[i].value / total * 100.0 } else { 0.0 }
      (
        format_value(data[i].value, unit~),
        data[i].label + " · " + fixed_1(share) + "%",
      )
    }
    _ => (format_value(total, unit~), caption)
  }
  out.draw_text(
    value,
    cx,
    cy + 2.0,
    (r * 0.28).min(22.0).max(11.0),
    tr,
    tg,
    tb,
    font_weight=600,
    align=Center,
  )
  out.draw_text(label, cx, cy + 18.0, 11.0, mr, mg, mb, align=Center)
  out
}

///|
fn fixed_1(v : Double) -> String {
  let r = (v * 10.0).round() / 10.0
  let s = r.to_string()
  if s.contains(".") {
    s
  } else {
    s + ".0"
  }
}

///|
/// Readout for donut slice `i`.
pub fn donut_tooltip(
  data : Array[DonutDatum],
  rect : @chart.PlotRect,
  hover : ItemHover,
  theme : ChartTheme,
  unit~ : String = "",
) -> TooltipModel? {
  guard hover.hovered() is Some(i) && i < data.length() else { return None }
  let total = data.fold(init=0.0, fn(a, d) { a + d.value.max(0.0) })
  let (cx, cy, r) = donut_geometry(rect)
  let mid = {
    let s = donut_angles(data)[i]
    (s.0 + s.1) / 2.0
  }
  let (x, y) = hover.anchor((cx + r * @math.sin(mid), cy - r * @math.cos(mid)))
  let d = data[i]
  Some({
    x,
    y: Some(y),
    header: d.label,
    rows: [
      TooltipRow::series(
        item_color(theme, i, d.color),
        "value",
        format_value(d.value, unit~),
      ),
      TooltipRow::detail(
        "share",
        fixed_1(if total > 0.0 { d.value / total * 100.0 } else { 0.0 }) + "%",
      ),
    ],
  })
}

// --- Ranked bars -----------------------------------------------------------

///|
pub(all) struct RankedBar {
  label : String
  value : Double
  /// Extra readout rows (label, value).
  details : Array[(String, String)]
  color : @color.Color?
}

///|
fn ranked_geometry(
  items : Array[RankedBar],
  rect : @chart.PlotRect,
  label_width : Double,
) -> (Double, Double, Double) {
  let n = items.length().max(1).to_double()
  let row = (rect.h / n).min(28.0)
  let bar_x = rect.x + label_width
  let bar_w = (rect.w - label_width - 64.0).max(10.0)
  (row, bar_x, bar_w)
}

///|
pub fn ranked_hit(
  items : Array[RankedBar],
  rect : @chart.PlotRect,
  x : Double,
  y : Double,
  label_width~ : Double = 160.0,
) -> Int32? {
  let (row, _, _) = ranked_geometry(items, rect, label_width)
  if x < rect.x || x > rect.x + rect.w || y < rect.y {
    return None
  }
  let i = ((y - rect.y) / row).floor().to_int()
  if i >= 0 && i < items.length() {
    Some(i)
  } else {
    None
  }
}

///|
/// Horizontal ranked bars (top-N): label, a bar scaled to the largest
/// value, the value at the bar end. The hovered row gets a band.
pub fn render_ranked_bars(
  items : Array[RankedBar],
  rect : @chart.PlotRect,
  theme : ChartTheme,
  hover~ : Int32? = None,
  unit~ : String = "",
  label_width~ : Double = 160.0,
) -> @UiCanvas.DrawBatchBuilder {
  let out = @UiCanvas.DrawBatchBuilder::new()
  let (row, bar_x, bar_w) = ranked_geometry(items, rect, label_width)
  let max_v = items.fold(init=0.0, fn(a, it) { a.max(it.value) }).max(1.0e-9)
  let (tr, tg, tb, _) = rgba_of(theme.text)
  let (mr, mg, mb, _) = rgba_of(theme.muted)
  let (gr, gg, gb, ga) = rgba_of(theme.grid)
  for i, it in items {
    let y = rect.y + i.to_double() * row
    if hover == Some(i) {
      out.fill_round_rect(rect.x, y, rect.w, row, 4.0, 4.0, tr, tg, tb, a=0.06)
    }
    out.fill_round_rect(
      bar_x,
      y + row * 0.25,
      bar_w,
      row * 0.5,
      3.0,
      3.0,
      gr,
      gg,
      gb,
      a=ga * 0.6,
    )
    let w = (it.value / max_v * bar_w).max(2.0)
    let (cr, cg, cb, ca) = rgba_of(item_color(theme, i, it.color))
    let alpha = match hover {
      Some(h) if h != i => ca * 0.55
      _ => ca
    }
    out.fill_round_rect(
      bar_x,
      y + row * 0.25,
      w,
      row * 0.5,
      3.0,
      3.0,
      cr,
      cg,
      cb,
      a=alpha,
    )
    out.draw_text(
      truncate_label(it.label, (label_width / 6.5).to_int().max(4)),
      rect.x + 6.0,
      y + row / 2.0 + 4.0,
      11.0,
      tr,
      tg,
      tb,
    )
    out.draw_text(
      format_value(it.value, unit~),
      bar_x + bar_w + 58.0,
      y + row / 2.0 + 4.0,
      11.0,
      mr,
      mg,
      mb,
      align=Right,
    )
  }
  out
}

///|
pub fn ranked_tooltip(
  items : Array[RankedBar],
  rect : @chart.PlotRect,
  hover : ItemHover,
  theme : ChartTheme,
  unit~ : String = "",
  label_width~ : Double = 160.0,
) -> TooltipModel? {
  guard hover.hovered() is Some(i) && i < items.length() else { return None }
  let (row, bar_x, _) = ranked_geometry(items, rect, label_width)
  let it = items[i]
  let (x, y) = hover.anchor(
    (bar_x + 40.0, rect.y + (i.to_double() + 0.5) * row),
  )
  let rows = [
    TooltipRow::series(
      item_color(theme, i, it.color),
      "value",
      format_value(it.value, unit~),
    ),
  ]
  for d in it.details {
    rows.push(TooltipRow::detail(d.0, d.1))
  }
  Some({ x, y: Some(y), header: it.label, rows, })
}

// --- Histogram -------------------------------------------------------------

///|
pub(all) struct Histogram {
  /// Bin edges, `counts.length() + 1` of them, ascending.
  edges : Array[Double]
  counts : Array[Int32]
}

///|
/// Bin `values` into `bins` buckets over [min, max] (log-spaced with
/// `log`, the usual choice for latencies).
pub fn histogram_of(
  values : Array[Double],
  bins~ : Int32 = 30,
  log~ : Bool = false,
) -> Histogram {
  let vs = values.filter(fn(v) {
    !v.is_nan() && !v.is_inf() && (!log || v > 0.0)
  })
  let n = bins.max(1)
  if vs.length() == 0 {
    return { edges: [0.0, 1.0], counts: [0], }
  }
  let lo = vs.fold(init=vs[0], fn(a, v) { a.min(v) })
  let hi0 = vs.fold(init=vs[0], fn(a, v) { a.max(v) })
  let hi = if hi0 <= lo { lo + 1.0 } else { hi0 }
  let edges : Array[Double] = []
  for k in 0..<=n {
    let t = k.to_double() / n.to_double()
    edges.push(
      if log {
        @math.exp(@math.ln(lo) + t * (@math.ln(hi) - @math.ln(lo)))
      } else {
        lo + t * (hi - lo)
      },
    )
  }
  let counts = Array::make(n, 0)
  for v in vs {
    let t = if log {
      (@math.ln(v) - @math.ln(lo)) / (@math.ln(hi) - @math.ln(lo)).max(1.0e-12)
    } else {
      (v - lo) / (hi - lo)
    }
    let b = (t * n.to_double()).floor().to_int().max(0).min(n - 1)
    counts[b] = counts[b] + 1
  }
  { edges, counts, }
}

///|
/// Value at quantile `q` of a sample (nearest rank).
pub fn quantile(values : Array[Double], q : Double) -> Double {
  if values.length() == 0 {
    return 0.0
  }
  let s = values.copy()
  s.sort()
  let i = (q.max(0.0).min(1.0) * (s.length() - 1).to_double()).round().to_int()
  s[i]
}

///|
pub fn histogram_hit(
  h : Histogram,
  rect : @chart.PlotRect,
  x : Double,
  y : Double,
) -> Int32? {
  let n = h.counts.length()
  if n == 0 ||
    x < rect.x ||
    x >= rect.x + rect.w ||
    y < rect.y ||
    y > rect.y + rect.h {
    return None
  }
  Some(
    ((x - rect.x) / rect.w * n.to_double()).floor().to_int().max(0).min(n - 1),
  )
}

///|
/// Histogram bars in `rect` (bins equally wide on screen) with a value
/// axis below and labelled marker lines (e.g. p50 / p95 / p99).
pub fn render_histogram(
  h : Histogram,
  rect : @chart.PlotRect,
  theme : ChartTheme,
  hover~ : Int32? = None,
  unit~ : String = "",
  markers~ : Array[(String, Double)] = [],
  color~ : @color.Color? = None,
) -> @UiCanvas.DrawBatchBuilder {
  let out = @UiCanvas.DrawBatchBuilder::new()
  let n = h.counts.length().max(1)
  let bw = rect.w / n.to_double()
  let max_c = h.counts.fold(init=1, fn(a, c) { a.max(c) }).to_double()
  let (cr, cg, cb, ca) = rgba_of(color.unwrap_or(theme.palette[0]))
  let (gr, gg, gb, ga) = rgba_of(theme.grid)
  let (mr, mg, mb, _) = rgba_of(theme.muted)
  let (tr, tg, tb, _) = rgba_of(theme.text)
  out.draw_line(
    rect.x,
    rect.y + rect.h + 0.5,
    rect.x + rect.w,
    rect.y + rect.h + 0.5,
    1.0,
    gr,
    gg,
    gb,
    a=ga,
  )
  for i, c in h.counts {
    let bh = c.to_double() / max_c * (rect.h - 14.0)
    let x = rect.x + i.to_double() * bw
    let alpha = match hover {
      Some(j) if j != i => ca * 0.5
      _ => ca * 0.9
    }
    if c > 0 {
      out.fill_round_rect(
        x + 0.5,
        rect.y + rect.h - bh,
        (bw - 1.0).max(1.0),
        bh,
        2.0,
        2.0,
        cr,
        cg,
        cb,
        a=alpha,
      )
    }
    if hover == Some(i) {
      out.fill_rect(x, rect.y, bw, rect.h, tr, tg, tb, a=0.05)
    }
  }
  // Value axis: the outer edges plus every sixth edge.
  let lo = h.edges[0]
  let hi = h.edges[h.edges.length() - 1]
  let log = h.edges.length() > 2 &&
    (h.edges[2] - h.edges[1] - (h.edges[1] - h.edges[0])).abs() >
    1.0e-9 * hi.abs().max(1.0)
  let pos = fn(v : Double) -> Double {
    let t = if log && lo > 0.0 {
      (@math.ln(v.max(lo)) - @math.ln(lo)) /
      (@math.ln(hi) - @math.ln(lo)).max(1.0e-12)
    } else {
      (v - lo) / (hi - lo).max(1.0e-12)
    }
    rect.x + t.max(0.0).min(1.0) * rect.w
  }
  let step = (n / 5).max(1)
  let mut k = 0
  while k <= n {
    let x = rect.x + k.to_double() * bw
    out.draw_text(
      format_value(h.edges[k], unit~),
      x,
      rect.y + rect.h + 14.0,
      10.0,
      mr,
      mg,
      mb,
      align=if k == 0 { Left } else if k == n { Right } else { Center },
    )
    k = k + step
  }
  for i, mk in markers {
    let (name, v) = mk
    let x = pos(v)
    let (pr, pg, pb, _) = rgba_of(
      theme.palette[(i + 1) % theme.palette.length().max(1)],
    )
    out.stroke_path(
      [MoveTo(x, rect.y + 10.0), LineTo(x, rect.y + rect.h)],
      @UiCanvas.StrokeStyle::new(1.0, dash=[3.0, 3.0]),
      Solid(pr, pg, pb, 0.9),
    )
    let text = name + " " + format_value(v, unit~)
    // Flip the label to the left of its line near the right edge.
    let room = rect.x + rect.w - x
    let (tx, align) : (Double, @UiCanvas.TextAlign) = if room <
      text.length().to_double() * 6.0 + 6.0 {
      (x - 3.0, Right)
    } else {
      (x + 3.0, Left)
    }
    out.draw_text(
      text,
      tx,
      rect.y + 8.0 + i.to_double() * 12.0,
      10.0,
      pr,
      pg,
      pb,
      font_weight=600,
      align~,
    )
  }
  out
}

///|
pub fn histogram_tooltip(
  h : Histogram,
  rect : @chart.PlotRect,
  hover : ItemHover,
  theme : ChartTheme,
  unit~ : String = "",
) -> TooltipModel? {
  guard hover.hovered() is Some(i) && i < h.counts.length() else { return None }
  let total = h.counts.fold(init=0, fn(a, c) { a + c }).max(1)
  let mut below = 0
  for j in 0..<i {
    below = below + h.counts[j]
  }
  let n = h.counts.length()
  let (x, y) = hover.anchor(
    (
      rect.x + (i.to_double() + 0.5) * rect.w / n.to_double(),
      rect.y + rect.h / 2.0,
    ),
  )
  Some({
    x,
    y: Some(y),
    header: format_value(h.edges[i], unit~) +
    " – " +
    format_value(h.edges[i + 1], unit~),
    rows: [
      TooltipRow::series(theme.palette[0], "count", h.counts[i].to_string()),
      TooltipRow::detail(
        "share",
        fixed_1(h.counts[i].to_double() / total.to_double() * 100.0) + "%",
      ),
      TooltipRow::detail(
        "faster than",
        fixed_1((below + h.counts[i]).to_double() / total.to_double() * 100.0) +
        "%",
      ),
    ],
  })
}

// --- Scatter ---------------------------------------------------------------

///|
pub(all) struct ScatterPoint {
  x : Double
  y : Double
  id : String
  label : String
  is_error : Bool
}

///|
/// Scatter view: x range (epoch ms) and y max (log y when `log_y`).
pub(all) struct ScatterView {
  x0 : Double
  x1 : Double
  y_max : Double
  log_y : Bool
}

///|
pub fn scatter_view_of(
  points : Array[ScatterPoint],
  log_y~ : Bool = false,
) -> ScatterView {
  if points.length() == 0 {
    return { x0: 0.0, x1: 1.0, y_max: 1.0, log_y, }
  }
  let mut x0 = points[0].x
  let mut x1 = points[0].x
  let mut ym = 0.0
  for p in points {
    x0 = x0.min(p.x)
    x1 = x1.max(p.x)
    ym = ym.max(p.y)
  }
  let pad = ((x1 - x0) * 0.03).max(500.0)
  { x0: x0 - pad, x1: x1 + pad, y_max: ym * 1.1, log_y, }
}

///|
/// Canvas position of point `p`.
pub fn scatter_position(
  v : ScatterView,
  rect : @chart.PlotRect,
  p : ScatterPoint,
) -> (Double, Double) {
  let x = rect.x + (p.x - v.x0) / (v.x1 - v.x0).max(1.0) * rect.w
  let t = if v.log_y {
    @math.ln(1.0 + p.y.max(0.0)) / @math.ln(1.0 + v.y_max.max(1.0))
  } else {
    p.y / v.y_max.max(1.0e-9)
  }
  (x, rect.y + rect.h - t.max(0.0).min(1.0) * rect.h)
}

///|
/// Nearest point within 10 px of canvas `(x, y)`.
pub fn scatter_hit(
  points : Array[ScatterPoint],
  v : ScatterView,
  rect : @chart.PlotRect,
  x : Double,
  y : Double,
) -> Int32? {
  let mut best : Int32? = None
  let mut best_d = 100.0
  for i, p in points {
    let (px, py) = scatter_position(v, rect, p)
    let d = (px - x) * (px - x) + (py - y) * (py - y)
    if d < best_d {
      best_d = d
      best = Some(i)
    }
  }
  best
}

///|
/// Scatter of points (e.g. trace duration over time): time axis below,
/// value grid on the left, errors in the error colour, the hovered point
/// ringed.
pub fn render_scatter(
  points : Array[ScatterPoint],
  v : ScatterView,
  rect : @chart.PlotRect,
  theme : ChartTheme,
  hover~ : Int32? = None,
  unit~ : String = "",
) -> @UiCanvas.DrawBatchBuilder {
  let out = @UiCanvas.DrawBatchBuilder::new()
  let (gr, gg, gb, ga) = rgba_of(theme.grid)
  let (mr, mg, mb, _) = rgba_of(theme.muted)
  // Y grid: 4 lines.
  for k in 0..<=4 {
    let f = k.to_double() / 4.0
    let y = rect.y + rect.h - f * rect.h
    let val = if v.log_y {
      @math.exp(f * @math.ln(1.0 + v.y_max.max(1.0))) - 1.0
    } else {
      f * v.y_max
    }
    out.draw_line(
      rect.x,
      y + 0.5,
      rect.x + rect.w,
      y + 0.5,
      1.0,
      gr,
      gg,
      gb,
      a=ga * 0.6,
    )
    out.draw_text(
      format_value(val, unit~),
      rect.x - 6.0,
      y + 4.0,
      10.0,
      mr,
      mg,
      mb,
      align=Right,
    )
  }
  // Time ticks.
  let ts = @chart.TimeScale::new(v.x0, v.x1)
  for t in ts.ticks(5) {
    let x = rect.x + (t.value - v.x0) / (v.x1 - v.x0).max(1.0) * rect.w
    if x >= rect.x && x <= rect.x + rect.w {
      out.draw_text(
        t.label,
        x,
        rect.y + rect.h + 14.0,
        10.0,
        mr,
        mg,
        mb,
        align=Center,
      )
    }
  }
  let (er, eg, eb, _) = rgba_of(theme.error)
  let (pr, pg, pb, _) = rgba_of(theme.palette[0])
  for i, p in points {
    let (x, y) = scatter_position(v, rect, p)
    let dim = match hover {
      Some(h) => h != i
      None => false
    }
    let a = if dim { 0.45 } else { 0.85 }
    if p.is_error {
      out.fill_circle(x, y, 3.5, er, eg, eb, a~)
    } else {
      out.fill_circle(x, y, 3.0, pr, pg, pb, a~)
    }
  }
  match hover {
    Some(i) if i < points.length() => {
      let (x, y) = scatter_position(v, rect, points[i])
      let (tr, tg, tb, _) = rgba_of(theme.text)
      out.stroke_circle(x, y, 6.0, 1.5, tr, tg, tb, a=0.9)
    }
    _ => ()
  }
  out
}

///|
pub fn scatter_tooltip(
  points : Array[ScatterPoint],
  v : ScatterView,
  rect : @chart.PlotRect,
  hover : ItemHover,
  theme : ChartTheme,
  unit~ : String = "",
) -> TooltipModel? {
  guard hover.hovered() is Some(i) && i < points.length() else { return None }
  let p = points[i]
  let (x, y) = scatter_position(v, rect, p)
  Some({
    x,
    y: Some(y),
    header: p.label,
    rows: [
      TooltipRow::series(
        if p.is_error {
          theme.error
        } else {
          theme.palette[0]
        },
        "duration",
        format_value(p.y, unit~),
      ),
      TooltipRow::detail("at", format_time_clock(p.x)),
      TooltipRow::detail("trace", truncate_label(p.id, 12)),
      TooltipRow::detail("status", if p.is_error { "error" } else { "ok" }),
    ],
  })
}

// --- Sparkline -------------------------------------------------------------

///|
/// Sparkline of the last values in `rect`: a line with a soft fill and a
/// dot on the newest value.
pub fn render_sparkline(
  values : Array[Double],
  rect : @chart.PlotRect,
  color : @color.Color,
  min~ : Double? = None,
) -> @UiCanvas.DrawBatchBuilder {
  let out = @UiCanvas.DrawBatchBuilder::new()
  let vs = values.filter(fn(v) { !v.is_nan() && !v.is_inf() })
  if vs.length() < 2 {
    return out
  }
  let lo = match min {
    Some(m) => m
    None => vs.fold(init=vs[0], fn(a, v) { a.min(v) })
  }
  let hi = vs.fold(init=vs[0], fn(a, v) { a.max(v) }).max(lo + 1.0e-9)
  let n = vs.length()
  let pt = fn(i : Int32) {
    (
      rect.x + i.to_double() / (n - 1).to_double() * rect.w,
      rect.y + 2.0 + (1.0 - (vs[i] - lo) / (hi - lo)) * (rect.h - 4.0),
    )
  }
  let line : Array[@UiCanvas.PathVerb] = []
  let pts : Array[Double] = Array(capacity=2 * n)
  for i in 0..<n {
    let (x, y) = pt(i)
    line.push(if i == 0 { MoveTo(x, y) } else { LineTo(x, y) })
    pts.push(x)
    pts.push(y)
  }
  let (r, g, b, a) = rgba_of(color)
  // The soft fill is a column band down to the bottom edge, like a chart
  // wash (cheaper to rasterize than a gradient-clipped path).
  emit_polyline_wash(
    out,
    rect,
    pts,
    rect.y + rect.h,
    LinearGradient(rect.x, rect.y, rect.x, rect.y + rect.h, [
      { offset: 0.0, r, g, b, a: a * 0.28, },
      { offset: 1.0, r, g, b, a: 0.0, },
    ]),
  )
  out.stroke_path(
    line,
    @UiCanvas.StrokeStyle::new(1.5, cap=Round, join=Round),
    Solid(r, g, b, a),
  )
  let (lx, ly) = pt(n - 1)
  out.fill_circle(lx, ly, 2.5, r, g, b, a~)
  out
}
