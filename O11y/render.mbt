///|
/// HDB1 plot & overlay renderers: `render_plot` draws the data layer (grid,
/// axes, thresholds, event markers, area washes, series lines);
/// `render_overlay` draws the interaction layer (crosshair, focus dots,
/// tooltip card, selection) as a *separate* batch, so pointer motion never
/// re-renders the data layer.
///
/// Visual language: quiet dotted horizontal hairlines at the y ticks, no
/// vertical grid or axis lines, a solid baseline, 1.5 px series strokes over
/// a vertical wash that fades out towards the baseline, and a floating
/// tooltip card next to the crosshair.
///
/// Strokes, dashes and the wash are HDB1 paths (`StrokePath` / `FillPath`
/// with a linear gradient); hosts without native paths lower them.

///|
/// Colors for well-known series roles, so the same meaning keeps the same
/// color across charts (p99 is always the warm one).
#derive(Eq, Debug)
pub(all) struct SeriesColors {
  p50 : @color.Color
  p95 : @color.Color
  p99 : @color.Color
  errors : @color.Color
  throughput : @color.Color
  ok : @color.Color
}

///|
#derive(Eq, Debug)
pub(all) struct ChartTheme {
  background : @color.Color
  text : @color.Color
  muted : @color.Color
  grid : @color.Color
  cursor : @color.Color
  selection : @color.Color
  error : @color.Color
  /// Tooltip / label pill fill.
  surface : @color.Color
  /// Hairlines: baseline, tooltip and pill borders.
  border : @color.Color
  palette : Array[@color.Color]
  series : SeriesColors
}

///|
fn hex(v : UInt32) -> @color.Color {
  @color.Color::from_rgb_hex(v)
}

///|
/// Light theme on a white surface.
pub fn ChartTheme::default() -> ChartTheme {
  {
    background: hex(0xFFFFFFU),
    text: hex(0x13110FU),
    muted: hex(0x67625DU),
    grid: @color.Color::rgba(r=19, g=17, b=15, a=38),
    cursor: hex(0x13110FU),
    selection: hex(0x1A83DBU),
    error: hex(0xD0252AU),
    surface: hex(0xFFFFFFU),
    border: hex(0xE4E3E1U),
    palette: default_palette(),
    series: {
      p50: hex(0x398AD6U),
      p95: hex(0xC96A00U),
      p99: hex(0xCC2A1BU),
      errors: hex(0xD0252AU),
      throughput: hex(0x736BC9U),
      ok: hex(0x009C50U),
    },
  }
}

///|
/// Dark theme for vibrant/desktop hosts (warm near-black surface).
pub fn ChartTheme::dark() -> ChartTheme {
  {
    background: hex(0x1A1816U),
    text: hex(0xF2F0ECU),
    muted: hex(0xA29E98U),
    grid: @color.Color::rgba(r=242, g=240, b=236, a=34),
    cursor: hex(0xF2F0ECU),
    selection: hex(0x4A9EFFU),
    error: hex(0xEF2E43U),
    surface: hex(0x201E1CU),
    border: hex(0x34312DU),
    palette: dark_palette(),
    series: {
      p50: hex(0x4A9EFFU),
      p95: hex(0xED9235U),
      p99: hex(0xE85D4BU),
      errors: hex(0xEF2E43U),
      throughput: hex(0x9281E1U),
      ok: hex(0x49A866U),
    },
  }
}

///|
/// The same theme with a different series palette (series `i` uses
/// `palette[i % len]`).
pub fn ChartTheme::with_palette(
  self : ChartTheme,
  palette : Array[@color.Color],
) -> ChartTheme {
  if palette.length() == 0 {
    return self
  }
  { ..self, palette, }
}

///|
/// Series color for index `i`.
pub fn ChartTheme::series_color(self : ChartTheme, i : Int32) -> @color.Color {
  self.palette[i % self.palette.length()]
}

///|
/// Light categorical palette, tuned for a white surface.
pub fn default_palette() -> Array[@color.Color] {
  [
    hex(0x1A83DBU),
    hex(0x00A091U),
    hex(0xBB8500U),
    hex(0x975AC0U),
    hex(0x008DA4U),
    hex(0xCC2A1BU),
    hex(0xC96A00U),
    hex(0x736BC9U),
  ]
}

///|
/// Dark categorical palette, tuned for a near-black surface.
pub fn dark_palette() -> Array[@color.Color] {
  [
    hex(0xED9235U),
    hex(0x4A9EFFU),
    hex(0x49A866U),
    hex(0x00AA9AU),
    hex(0xB589D6U),
    hex(0xE85D4BU),
    hex(0xEBB432U),
    hex(0x9281E1U),
  ]
}

///|
fn color_rgba(c : @color.Color) -> (Double, Double, Double, Double) {
  (
    c.r().to_double() / 255.0,
    c.g().to_double() / 255.0,
    c.b().to_double() / 255.0,
    c.a().to_double() / 255.0,
  )
}

///|
/// Wash opacity at the top of the area's bounding box and at the baseline.
pub const AREA_FILL_START : Double = 0.24

///|
pub const AREA_FILL_END : Double = 0.01

///|
/// Primary series stroke width.
pub const SERIES_STROKE_WIDTH : Double = 1.5

///|
/// Opacity of the other series while one series is focused.
pub const DIMMED_OPACITY : Double = 0.18

///|
const AXIS_FONT : Double = 11.0

///|
/// Stroke parallel axis-aligned rules as one dashed path.
fn stroke_rules(
  out : @UiCanvas.DrawBatchBuilder,
  segs : Array[(Double, Double, Double, Double)],
  dash : Array[Double],
  c : @color.Color,
  alpha~ : Double = 1.0,
) -> Unit {
  if segs.is_empty() {
    return
  }
  let path : Array[@UiCanvas.PathVerb] = Array(capacity=segs.length() * 2)
  for s in segs {
    path.push(MoveTo(s.0, s.1))
    path.push(LineTo(s.2, s.3))
  }
  let (r, g, b, a) = color_rgba(c)
  out.stroke_path(
    path,
    @UiCanvas.StrokeStyle::new(1.0, dash~),
    Solid(r, g, b, a * alpha),
  )
}

///|
/// A small rounded label (threshold value, event marker) on a pill so it
/// stays readable over grid and traces.
fn label_pill(
  out : @UiCanvas.DrawBatchBuilder,
  text : String,
  x : Double,
  y : Double,
  fg : @color.Color,
  theme : ChartTheme,
) -> Unit {
  let w = estimate_text_width(text, 10.0) + 10.0
  let (sr, sg, sb, _) = color_rgba(theme.surface)
  let (br, bg, bb, ba) = color_rgba(theme.border)
  out.fill_round_rect(x, y, w, 16.0, 4.0, 4.0, sr, sg, sb, a=0.94)
  out.stroke_round_rect(x, y, w, 16.0, 4.0, 4.0, 1.0, br, bg, bb, a=ba)
  let (r, g, b, a) = color_rgba(fg)
  out.draw_text(text, x + 5.0, y + 11.5, 10.0, r, g, b, a~, font_weight=500)
}

///|
/// Plot-space points of a trace given as plot fractions (NaN kept as
/// breaks).
fn trace_points(
  rect : @chart.PlotRect,
  fx : Array[Double],
  fy : Array[Double],
) -> (Array[Double], Array[Double]) {
  let n = fx.length().min(fy.length())
  let xs : Array[Double] = Array(capacity=n)
  let ys : Array[Double] = Array(capacity=n)
  for i in 0..<n {
    if fx[i].is_nan() || fy[i].is_nan() {
      xs.push(@double.not_a_number)
      ys.push(@double.not_a_number)
    } else {
      xs.push(rect.plot_x(fx[i]))
      ys.push(rect.plot_y(fy[i].max(-0.02).min(1.02)))
    }
  }
  (xs, ys)
}

///|
/// Sparse traces (fewer than one point per `SMOOTH_PX` pixels) are drawn as
/// monotone curves; dense ones are already pixel-exact polylines.
const SMOOTH_PX : Double = 6.0

///|
fn trace_path(
  rect : @chart.PlotRect,
  xs : Array[Double],
  ys : Array[Double],
) -> Array[@UiCanvas.PathVerb] {
  if xs.length().to_double() * SMOOTH_PX < rect.w {
    @UiCanvas.path_monotone(xs, ys)
  } else {
    @UiCanvas.path_polyline(xs, ys)
  }
}

///|
/// Above this many trace points per plot pixel a series renders from
/// pixel-column bands instead of the raw polyline: one simple polygon with
/// two edges per column, so rasterizing follows the plot width rather than
/// the point count. Stroking dense M4 zigzags with round joins (and filling
/// the self-intersecting wash under them) dominated drag / zoom frames;
/// from two pixels per point down the band still reads as a line (its
/// vertical extent per column spans steep segments), so only clearly
/// sparse traces pay for a stroke.
const DENSE_POINTS_PER_PX : Double = 0.5

///|
/// One gap-free run of a dense trace, reduced to pixel columns: column
/// `k` spans canvas x `[x0 + k, x0 + k + 1)` and the trace inside it
/// covers canvas y `[tops[k], bots[k]]` (segment ends at the column edges
/// included, so neighbouring columns join).
priv struct ColumnBand {
  x0 : Double
  tops : Array[Double]
  bots : Array[Double]
}

///|
fn column_bands(
  rect : @chart.PlotRect,
  xs : Array[Double],
  ys : Array[Double],
) -> Array[ColumnBand] {
  let bands : Array[ColumnBand] = []
  let max_col = rect.w.ceil().to_int() + 1
  let mut tops : Array[Double] = []
  let mut bots : Array[Double] = []
  let mut first = 0
  let mut cur = 0
  let mut px = 0.0
  let mut py = 0.0
  let mut open = false
  let n = xs.length().min(ys.length())
  for i in 0..<n {
    let x = xs[i]
    let y = ys[i]
    if x.is_nan() || y.is_nan() {
      if open {
        bands.push({ x0: rect.x + first.to_double(), tops, bots, })
        open = false
      }
      continue
    }
    let c = (x - rect.x).floor().to_int().max(-1).min(max_col)
    if !open {
      tops = Array::make(1, y)
      bots = Array::make(1, y)
      first = c
      cur = c
      open = true
    } else if c > cur {
      // Walk the segment from the previous point across column edges.
      let dx = x - px
      for k in (cur + 1)..<=c {
        let ex = rect.x + k.to_double()
        let t = if dx > 0.0 { ((ex - px) / dx).max(0.0).min(1.0) } else { 1.0 }
        let ye = py + (y - py) * t
        let last = tops.length() - 1
        if ye < tops[last] {
          tops[last] = ye
        }
        if ye > bots[last] {
          bots[last] = ye
        }
        tops.push(ye)
        bots.push(ye)
      }
      cur = c
    }
    let last = tops.length() - 1
    if y < tops[last] {
      tops[last] = y
    }
    if y > bots[last] {
      bots[last] = y
    }
    px = x
    py = y
  }
  if open {
    bands.push({ x0: rect.x + first.to_double(), tops, bots, })
  }
  bands
}

///|
/// A column band as one `FillBand` sampled at the column centres (inside
/// the plot), thickened by `hw` px on both sides, or filled from its tops
/// down to `baseline`. A lone column becomes a `2 * hw` wide sliver.
fn emit_column_band(
  out : @UiCanvas.DrawBatchBuilder,
  rect : @chart.PlotRect,
  band : ColumnBand,
  hw : Double,
  paint : @UiCanvas.CanvasPaint,
  baseline~ : Double? = None,
) -> Unit {
  let n = band.tops.length()
  let x_of = fn(k : Int32) { band.x0 + k.to_double() + 0.5 }
  let mut s = 0
  while s < n && x_of(s) < rect.x {
    s = s + 1
  }
  let mut e = n
  while e > s && x_of(e - 1) > rect.x + rect.w {
    e = e - 1
  }
  if e <= s {
    return
  }
  let top_at = fn(k : Int32) { band.tops[k] - hw }
  let bot_at = fn(k : Int32) {
    match baseline {
      Some(y) => y
      None => band.bots[k] + hw
    }
  }
  if e - s == 1 {
    let w = (2.0 * hw).max(1.0)
    let t = top_at(s)
    let bt = bot_at(s)
    out.fill_band(x_of(s) - w / 2.0, w, [t, t], [bt, bt], paint)
    return
  }
  let tops = Array::makei(e - s, fn(k) { top_at(s + k) })
  let bots = Array::makei(e - s, fn(k) { bot_at(s + k) })
  out.fill_band(x_of(s), 1.0, tops, bots, paint)
}

///|
fn is_dense_trace(rect : @chart.PlotRect, xs : Array[Double]) -> Bool {
  xs.length().to_double() > rect.w.max(1.0) * DENSE_POINTS_PER_PX
}

///|
/// Vertical wash under a trace: one gradient-filled path per contiguous run,
/// fading from `start_opacity` at the top of the area to `end_opacity` at
/// the baseline.
pub fn emit_area_wash(
  out : @UiCanvas.DrawBatchBuilder,
  rect : @chart.PlotRect,
  fx : Array[Double],
  fy : Array[Double],
  color : @color.Color,
  start_opacity~ : Double = AREA_FILL_START,
  end_opacity~ : Double = AREA_FILL_END,
) -> Unit {
  let (xs, ys) = trace_points(rect, fx, fy)
  let base = rect.y + rect.h
  let mut top = base
  for y in ys {
    if !y.is_nan() && y < top {
      top = y
    }
  }
  if top >= base - 0.5 {
    return
  }
  let (r, g, b, a) = color_rgba(color)
  let fill = @UiCanvas.CanvasPaint::LinearGradient(0.0, top, 0.0, base, [
    @UiCanvas.GradientStop::{ offset: 0.05, r, g, b, a: a * start_opacity, },
    @UiCanvas.GradientStop::{ offset: 0.95, r, g, b, a: a * end_opacity, },
  ])
  if is_dense_trace(rect, xs) {
    // Wash under the column maxima, one band per run down to the baseline.
    for band in column_bands(rect, xs, ys) {
      emit_column_band(out, rect, band, 0.0, fill, baseline=Some(base))
    }
    return
  }
  // Sparse: the trace's own curve, sampled at the pixel-column centres.
  for run in @UiCanvas.flatten_path(trace_path(rect, xs, ys), tolerance=0.25) {
    emit_polyline_wash(out, rect, run.0, base, fill)
  }
}

///|
/// Wash under one flattened polyline (interleaved `x, y`, x ascending) as
/// a `FillBand` sampled at the pixel-column centres it spans.
fn emit_polyline_wash(
  out : @UiCanvas.DrawBatchBuilder,
  rect : @chart.PlotRect,
  pts : Array[Double],
  base : Double,
  fill : @UiCanvas.CanvasPaint,
) -> Unit {
  let n = pts.length() / 2
  if n < 2 {
    return
  }
  let xl = pts[0].max(rect.x)
  let xr = pts[2 * (n - 1)].min(rect.x + rect.w)
  // Column centres inside [xl, xr].
  let c0 = (xl - rect.x - 0.5).ceil()
  let c1 = (xr - rect.x - 0.5).floor()
  if c1 < c0 {
    return
  }
  let count = (c1 - c0).to_int() + 1
  let tops : Array[Double] = Array(capacity=count)
  let mut seg = 0
  for k in 0..<count {
    let x = rect.x + c0 + k.to_double() + 0.5
    while seg < n - 2 && pts[2 * (seg + 1)] < x {
      seg = seg + 1
    }
    let ax = pts[2 * seg]
    let ay = pts[2 * seg + 1]
    let bx = pts[2 * seg + 2]
    let by = pts[2 * seg + 3]
    let t = if bx - ax > 1.0e-9 {
      ((x - ax) / (bx - ax)).max(0.0).min(1.0)
    } else {
      1.0
    }
    tops.push(ay + (by - ay) * t)
  }
  if count == 1 {
    tops.push(tops[0])
  }
  let bots = Array::make(tops.length(), base)
  out.fill_band(rect.x + c0 + 0.5, 1.0, tops, bots, fill)
}

///|
/// Series stroke: one round-joined path.
fn emit_series_line(
  out : @UiCanvas.DrawBatchBuilder,
  rect : @chart.PlotRect,
  fx : Array[Double],
  fy : Array[Double],
  color : @color.Color,
  width : Double,
  alpha : Double,
) -> Unit {
  let (xs, ys) = trace_points(rect, fx, fy)
  let (r, g, b, a) = color_rgba(color)
  if is_dense_trace(rect, xs) {
    let paint = @UiCanvas.CanvasPaint::Solid(r, g, b, a * alpha)
    for band in column_bands(rect, xs, ys) {
      emit_column_band(out, rect, band, width / 2.0, paint)
    }
    return
  }
  out.stroke_path(
    trace_path(rect, xs, ys),
    @UiCanvas.StrokeStyle::new(width, cap=Round, join=Round),
    Solid(r, g, b, a * alpha),
  )
}

///|
fn series_alpha(engine : ChartEngine, s : Int32) -> Double {
  engine.series_opacity(s)
}

///|
/// Render the data layer for `engine` into `rect`. Caller owns sizing;
/// `rect` already excludes axis margins.
pub fn emit_plot(
  out : @UiCanvas.DrawBatchBuilder,
  engine : ChartEngine,
  rect : @chart.PlotRect,
  theme~ : ChartTheme = ChartTheme::default(),
) -> Unit {
  let (x0, x1) = engine.viewport()
  let (y0, y1) = engine.y_range()
  let (br, bgc, bb, ba) = color_rgba(theme.background)
  out.save()
  // A transparent background lets the plot sit directly on its card.
  if ba > 0.0 {
    out.fill_rect(rect.x, rect.y, rect.w, rect.h, br, bgc, bb, a=ba)
  }
  let xscale = @chart.TimeScale::new(x0, x1)
  let yscale = @chart.LinearScale::new(y0, y1)
  let x_ticks = relabel_time_ticks(
    xscale.ticks((rect.w / 64.0).floor().to_int().max(2)),
  )
  let y_ticks = yscale
    .ticks((rect.h / 44.0).floor().to_int().max(2).min(6))
    .map(fn(tk) { { ..tk, label: format_value(tk.value, unit=engine.unit()), } })
  // Grid: dotted hairlines at the y ticks, a solid baseline.
  let rules : Array[(Double, Double, Double, Double)] = Array(
    capacity=y_ticks.length(),
  )
  for tk in y_ticks {
    if tk.at > 0.002 && tk.at <= 1.0 {
      let gy = rect.plot_y(tk.at).round() + 0.5
      rules.push((rect.x, gy, rect.x + rect.w, gy))
    }
  }
  stroke_rules(out, rules, [2.0, 4.0], theme.grid)
  let (lr, lg, lb, la) = color_rgba(theme.border)
  out.draw_line(
    rect.x,
    rect.y + rect.h,
    rect.x + rect.w,
    rect.y + rect.h,
    1.0,
    lr,
    lg,
    lb,
    a=la,
  )
  // Axis labels: y right-aligned against the plot, x centred under ticks.
  let (mr, mg, mb, ma) = color_rgba(theme.muted)
  for tk in y_ticks {
    if tk.at < -0.001 || tk.at > 1.001 {
      continue
    }
    out.draw_text(
      tk.label,
      rect.x - 8.0,
      rect.plot_y(tk.at) + 4.0,
      AXIS_FONT,
      mr,
      mg,
      mb,
      a=ma,
      align=Right,
    )
  }
  let mut last_right = -1.0e9
  for tk in x_ticks {
    if tk.at < 0.0 || tk.at > 1.0 {
      continue
    }
    let w = estimate_text_width(tk.label, AXIS_FONT)
    let cx = rect
      .plot_x(tk.at)
      .max(rect.x + w / 2.0)
      .min(rect.x + rect.w - w / 2.0)
    if cx - w / 2.0 < last_right + 12.0 {
      continue
    }
    out.draw_text(
      tk.label,
      cx,
      rect.y + rect.h + 17.0,
      AXIS_FONT,
      mr,
      mg,
      mb,
      a=ma,
      align=Center,
    )
    last_right = cx + w / 2.0
  }
  out.clip_rect(rect.x, rect.y - 1.0, rect.w, rect.h + 2.0)
  // Thresholds: dashed rules with a value pill at the right edge.
  for th in engine.thresholds() {
    let frac = (th.value - y0) / (y1 - y0)
    if frac < 0.0 || frac > 1.0 {
      continue
    }
    let py = rect.plot_y(frac).round() + 0.5
    stroke_rules(
      out,
      [(rect.x, py, rect.x + rect.w, py)],
      if th.dash {
        [4.0, 4.0]
      } else {
        []
      },
      theme.error,
      alpha=0.75,
    )
    if !th.label.is_empty() {
      let w = estimate_text_width(th.label, 10.0) + 10.0
      label_pill(
        out,
        th.label,
        rect.x + rect.w - w - 4.0,
        py - 18.0,
        theme.error,
        theme,
      )
    }
  }
  // Washes under all series first, then every stroke on top of them.
  match engine.store() {
    Some(st) => {
      let cols = engine.series()
      let traces : Array[(Int32, Array[Double], Array[Double])] = []
      for s, col in cols {
        if s < st.series_count() && col.show {
          let (fx, fy) = st.trace(
            s,
            x0,
            x1,
            y0,
            y1,
            engine.width_px(),
            span_gaps=col.span_gaps,
          )
          if fx.length() >= 2 {
            traces.push((s, fx, fy))
          }
        }
      }
      engine.set_plot_shape(plot_shape(rect, traces, engine.mark() == Area))
      if engine.mark() == Area {
        for t in traces {
          let (s, fx, fy) = t
          let alpha = series_alpha(engine, s)
          emit_area_wash(
            out,
            rect,
            fx,
            fy,
            theme.series_color(s),
            start_opacity=AREA_FILL_START * alpha,
            end_opacity=AREA_FILL_END * alpha,
          )
        }
      }
      for t in traces {
        let (s, fx, fy) = t
        emit_series_line(
          out,
          rect,
          fx,
          fy,
          theme.series_color(s),
          SERIES_STROKE_WIDTH,
          series_alpha(engine, s),
        )
      }
    }
    None => ()
  }
  out.restore()
  // Event markers: dotted rule + a pill at the top, drawn over the traces.
  out.save()
  out.clip_rect(rect.x, rect.y, rect.w, rect.h)
  let mut pill_right = -1.0e9
  for ann in engine.annotations() {
    let fx = (ann.time - x0) / (x1 - x0)
    if fx < 0.0 || fx > 1.0 {
      continue
    }
    let px = rect.plot_x(fx).round() + 0.5
    stroke_rules(
      out,
      [(px, rect.y, px, rect.y + rect.h)],
      [2.0, 3.0],
      theme.muted,
      alpha=0.8,
    )
    if !ann.label.is_empty() {
      let w = estimate_text_width(ann.label, 10.0) + 10.0
      let lx = (px + 4.0).min(rect.x + rect.w - w - 2.0)
      if lx > pill_right + 4.0 {
        label_pill(out, ann.label, lx, rect.y + 4.0, theme.text, theme)
        pill_right = lx + w
      }
    }
  }
  out.restore()
}

///|
/// What decides how the traces are drawn beyond their samples: per trace
/// its dense / smooth mode and, with washes, the gradient's top.
fn plot_shape(
  rect : @chart.PlotRect,
  traces : Array[(Int32, Array[Double], Array[Double])],
  area : Bool,
) -> String {
  let sb = StringBuilder()
  for t in traces {
    let (s, fx, fy) = t
    let n = fx.length().to_double()
    sb.write_string(
      "\{s}:\{n > rect.w * DENSE_POINTS_PER_PX}:\{n * SMOOTH_PX < rect.w}",
    )
    if area {
      let mut top = -1.0e9
      for v in fy {
        if !v.is_nan() && v > top {
          top = v
        }
      }
      sb.write_string(":\{top.min(1.02)}")
    }
    sb.write_char(';')
  }
  sb.to_string()
}

///|
/// Render the data layer for `engine` into `rect` as its own HDB1 batch.
pub fn render_plot(
  engine : ChartEngine,
  rect : @chart.PlotRect,
  theme~ : ChartTheme = ChartTheme::default(),
) -> @UiCanvas.DrawBatchBuilder {
  let out = @UiCanvas.DrawBatchBuilder::new()
  emit_plot(out, engine, rect, theme~)
  out
}

///|
/// Canvas tooltip card for `model`: time header, then a row per series
/// (color square, label, right-aligned value).
fn emit_tooltip(
  out : @UiCanvas.DrawBatchBuilder,
  rect : @chart.PlotRect,
  model : TooltipModel,
  theme : ChartTheme,
) -> Unit {
  let pad_x = 10.0
  let pad_y = 8.0
  let row_h = 16.0
  let (w, h) = model.size(font_size=AXIS_FONT)
  let (x, y) = model.origin(rect, w, h~)
  // Soft shadow: a few widening, fading rounded rects.
  for i in 1..<=3 {
    let d = i.to_double()
    out.fill_round_rect(
      x - d,
      y - d + 2.0,
      w + 2.0 * d,
      h + 2.0 * d,
      8.0 + d,
      8.0 + d,
      0.0,
      0.0,
      0.0,
      a=0.07 / d,
    )
  }
  let (sr, sg, sb, _) = color_rgba(theme.surface)
  out.fill_round_rect(x, y, w, h, 8.0, 8.0, sr, sg, sb, a=0.97)
  let (br, bg, bb, ba) = color_rgba(theme.border)
  out.stroke_round_rect(x, y, w, h, 8.0, 8.0, 1.0, br, bg, bb, a=ba)
  let (mr, mg, mb, ma) = color_rgba(theme.muted)
  out.draw_text(
    model.header,
    x + pad_x,
    y + pad_y + 11.0,
    AXIS_FONT,
    mr,
    mg,
    mb,
    a=ma,
  )
  let (tr, tg, tb, ta) = color_rgba(theme.text)
  for i, row in model.rows {
    let ry = y + pad_y + row_h * (i + 1).to_double() + 11.0
    let label_x = match row.color {
      Some(c) => {
        let (cr, cg, cb, ca) = color_rgba(c)
        out.fill_round_rect(
          x + pad_x,
          ry - 8.0,
          8.0,
          8.0,
          2.0,
          2.0,
          cr,
          cg,
          cb,
          a=ca * row.opacity,
        )
        x + pad_x + 14.0
      }
      None => x + pad_x
    }
    out.draw_text(
      row.label,
      label_x,
      ry,
      AXIS_FONT,
      tr,
      tg,
      tb,
      a=ta * row.opacity,
    )
    out.draw_text(
      row.value,
      x + w - pad_x,
      ry,
      AXIS_FONT,
      tr,
      tg,
      tb,
      a=ta * row.opacity,
      font_weight=600,
      align=Right,
    )
  }
}

///|
/// Render the interaction layer (selection, crosshair, focus dots, tooltip).
/// Cheap enough to rebuild on every pointer move.
pub fn emit_overlay(
  out : @UiCanvas.DrawBatchBuilder,
  engine : ChartEngine,
  rect : @chart.PlotRect,
  theme~ : ChartTheme = ChartTheme::default(),
  tooltip~ : Bool = true,
) -> Unit {
  if engine.selection_fracs() is None && engine.cursor_frac() is None {
    return
  }
  let (y0, y1) = engine.y_range()
  out.save()
  out.clip_rect(rect.x - 1.0, rect.y - 1.0, rect.w + 2.0, rect.h + 2.0)
  match engine.selection_fracs() {
    Some((fa, fb)) => {
      let (r, g, b, a) = color_rgba(theme.selection)
      let sx = rect.plot_x(fa.max(0.0).min(1.0))
      let sw = rect.plot_x(fb.max(0.0).min(1.0)) - sx
      if sw > 0.0 {
        out.fill_rect(sx, rect.y, sw, rect.h, r, g, b, a=0.10)
        out.draw_line(sx, rect.y, sx, rect.y + rect.h, 1.0, r, g, b, a=a * 0.7)
        out.draw_line(
          sx + sw,
          rect.y,
          sx + sw,
          rect.y + rect.h,
          1.0,
          r,
          g,
          b,
          a=a * 0.7,
        )
      }
    }
    None => ()
  }
  match engine.cursor_frac() {
    Some(fc) if fc >= 0.0 && fc <= 1.0 => {
      let px = rect.plot_x(fc).round() + 0.5
      let (r, g, b, a) = color_rgba(theme.cursor)
      out.draw_line(px, rect.y, px, rect.y + rect.h, 1.0, r, g, b, a=a * 0.32)
      let values = engine.cursor_values()
      let cols = engine.series()
      let ring = if theme.background.a() > 0 {
        theme.background
      } else {
        theme.surface
      }
      let (bgr, bgg, bgb, _) = color_rgba(ring)
      for s, col in cols {
        if !col.show || s >= values.length() {
          continue
        }
        if values[s] is Some(v) {
          let fy = (v - y0) / (y1 - y0)
          if fy >= 0.0 && fy <= 1.0 {
            let alpha = series_alpha(engine, s)
            let (cr, cg, cb, ca) = color_rgba(theme.series_color(s))
            let py = rect.plot_y(fy)
            out.fill_circle(px, py, 5.0, bgr, bgg, bgb, a=alpha)
            out.fill_circle(px, py, 3.5, cr, cg, cb, a=ca * alpha)
          }
        }
      }
      if tooltip && tooltip_model(engine, rect, theme) is Some(model) {
        emit_tooltip(out, rect, model, theme)
      }
    }
    _ => ()
  }
  out.restore()
}

///|
/// Render the interaction layer for `engine` into `rect` as its own batch.
pub fn render_overlay(
  engine : ChartEngine,
  rect : @chart.PlotRect,
  theme~ : ChartTheme = ChartTheme::default(),
  tooltip~ : Bool = true,
) -> @UiCanvas.DrawBatchBuilder {
  let out = @UiCanvas.DrawBatchBuilder::new()
  emit_overlay(out, engine, rect, theme~, tooltip~)
  out
}

///|
/// Plot + overlay merged into one HDB1 batch for single-canvas hosts
/// (MVP component shell). Prefer separate batches when the host can stack
/// two canvas views (pointer moves then only redraw the overlay).
pub fn render_merged(
  engine : ChartEngine,
  rect : @chart.PlotRect,
  theme~ : ChartTheme = ChartTheme::default(),
) -> @UiCanvas.DrawBatchBuilder {
  let out = @UiCanvas.DrawBatchBuilder::new()
  emit_plot(out, engine, rect, theme~)
  emit_overlay(out, engine, rect, theme~)
  out
}

///|
/// Rough advance width of `text` at `font_size` for layout decisions made
/// before the host measures (digits and lowercase average ~0.56 em).
pub fn estimate_text_width(text : String, font_size : Double) -> Double {
  @UiCanvas.estimate_text_advance(text, font_size)
}

///|
/// Day-or-longer time ticks get calendar dates ("Dec 03") instead of the
/// generic day-offset labels; finer ticks keep their clock labels.
fn relabel_time_ticks(ticks : Array[@chart.Tick]) -> Array[@chart.Tick] {
  if ticks.length() < 2 {
    return ticks
  }
  let step = ticks[1].value - ticks[0].value
  if step < 86400000.0 - 1.0 {
    return ticks
  }
  ticks.map(fn(tk) { { ..tk, label: format_date_short(tk.value), } })
}
