///|
/// Interactive trace waterfall: a time viewport over the trace, an overview
/// strip that brushes / drags that viewport, row hover with a span readout,
/// and click to select / fold. Input arrives as `@UiHostCore.InputEvent`s
/// through `Interaction`, like every other chart.

///|
/// What a waterfall input event asks the app to do.
#derive(Eq, Debug)
pub(all) enum WaterfallAction {
  /// Nothing changed.
  Idle
  /// The view changed (viewport, hover, brush): redraw.
  Redraw
  Select(String)
  Toggle(String)
}

///|
pub struct WaterfallView {
  priv mut model : TraceModel
  priv view : @charts.Viewport1D
  priv main : @charts.Interaction
  priv overview : @charts.Interaction
  priv mut hover : Int32?
  priv mut pointer : (Double, Double)?
  /// Live overview brush, fractions of the trace extent.
  priv mut brush : (Double, Double)?
  /// Dragging the overview window: (pointer x, view start) at the press.
  priv mut moving : (Double, Double)?
  /// Bumped whenever the shown model changes (memo key).
  priv mut gen : Int32
  priv lanes : @charts.BatchMemo[
    (Int32, (Double, Double, Double, Double), @charts.ChartTheme),
  ]
  /// First shown row when the trace has more rows than `max_rows`.
  priv mut first : Int32
  /// Wheel travel not yet turned into whole rows.
  priv mut scroll_acc : Double
  priv base : @charts.BatchMemo[
    (
      (Int32, Double, Double, String?),
      (Double, Double, Double, Double, Int32),
      @charts.ChartTheme,
    ),
  ]
  label_width : Double
  row_height : Double
  axis_height : Double
  right_gutter : Double
  /// Rows shown at once (0: all). Longer traces scroll inside the canvas,
  /// so a trace of thousands of spans still renders one screenful.
  max_rows : Int32
}

///|
pub fn WaterfallView::new(
  model : TraceModel,
  label_width~ : Double = 220.0,
  row_height~ : Double = 20.0,
  axis_height~ : Double = 18.0,
  right_gutter~ : Double = 64.0,
  max_rows~ : Int32 = 0,
) -> WaterfallView {
  let (t0, t1) = model.extent()
  {
    model,
    view: @charts.Viewport1D::new(t0, t1, min_span_frac=1.0e-3),
    main: @charts.Interaction::new(config={
      ..@charts.InteractionConfig::default(),
      vertical_wheel: Scroll,
    }),
    overview: @charts.Interaction::new(
      config=@charts.InteractionConfig::overview(),
    ),
    hover: None,
    pointer: None,
    brush: None,
    moving: None,
    gen: 0,
    first: 0,
    scroll_acc: 0.0,
    base: @charts.BatchMemo::new(),
    lanes: @charts.BatchMemo::new(),
    label_width,
    row_height,
    axis_height,
    right_gutter,
    max_rows: max_rows.max(0),
  }
}

///|
/// Show `model`: a different trace resets the viewport, a refold of the
/// same trace keeps it.
pub fn WaterfallView::set_model(
  self : WaterfallView,
  model : TraceModel,
) -> Unit {
  let (t0, t1) = model.extent()
  let (e0, e1) = self.view.extent()
  if t0 != e0 || t1 != e1 {
    self.view.set_extent(t0, t1)
    self.view.reset()
  }
  self.model = model
  self.gen = self.gen + 1
  self.first = self.first.min(model.row_count() - self.visible_rows()).max(0)
  match self.hover {
    Some(i) if i >= model.row_count() => self.hover = None
    _ => ()
  }
}

///|
pub fn WaterfallView::model(self : WaterfallView) -> TraceModel {
  self.model
}

///|
/// Shown time window (epoch ms).
pub fn WaterfallView::time_range(self : WaterfallView) -> (Double, Double) {
  self.view.range()
}

///|
pub fn WaterfallView::zoomed(self : WaterfallView) -> Bool {
  !self.view.is_full()
}

///|
pub fn WaterfallView::hover_row(self : WaterfallView) -> Int32? {
  self.hover
}

///|
/// Rows the canvas shows at once.
pub fn WaterfallView::visible_rows(self : WaterfallView) -> Int32 {
  let n = self.model.row_count()
  if self.max_rows > 0 {
    n.min(self.max_rows)
  } else {
    n
  }
}

///|
/// The trace has more rows than fit: the plain wheel scrolls them.
pub fn WaterfallView::scrollable(self : WaterfallView) -> Bool {
  self.visible_rows() < self.model.row_count()
}

///|
pub fn WaterfallView::first_row(self : WaterfallView) -> Int32 {
  self.first
}

///|
/// Scroll so row `i` is shown (no-op when it already is).
pub fn WaterfallView::reveal_row(self : WaterfallView, i : Int32) -> Unit {
  let vis = self.visible_rows()
  if i < self.first {
    self.first = i.max(0)
  } else if i >= self.first + vis {
    self.first = (i - vis + 1).min(self.model.row_count() - vis).max(0)
  }
}

///|
fn WaterfallView::scroll_rows(self : WaterfallView, dy : Double) -> Bool {
  if !self.scrollable() {
    return false
  }
  // Positive travel moves the content down, revealing earlier rows.
  self.scroll_acc = self.scroll_acc - dy
  let whole = (self.scroll_acc / self.row_height).trunc()
  if whole == 0.0 {
    return false
  }
  self.scroll_acc = self.scroll_acc - whole * self.row_height
  let before = self.first
  self.first = (self.first + whole.to_int())
    .min(self.model.row_count() - self.visible_rows())
    .max(0)
  self.first != before
}

///|
/// Canvas height for the shown rows.
pub fn WaterfallView::height(self : WaterfallView) -> Double {
  self.axis_height +
  self.visible_rows().max(1).to_double() * self.row_height +
  4.0
}

///|
/// The time-mapped part of a waterfall canvas `rect` (right of the labels).
pub fn WaterfallView::bars_rect(
  self : WaterfallView,
  rect : @charts.PlotRect,
) -> @charts.PlotRect {
  {
    x: rect.x + self.label_width,
    y: rect.y,
    w: (rect.w - self.label_width - self.right_gutter).max(1.0),
    h: rect.h,
  }
}

///|
/// Row index under canvas y.
pub fn WaterfallView::row_at(
  self : WaterfallView,
  rect : @charts.PlotRect,
  y : Double,
) -> Int32? {
  let rel = y - rect.y - self.axis_height
  if rel < 0.0 {
    return None
  }
  let k = (rel / self.row_height).floor().to_int()
  let i = self.first + k
  if k >= 0 && k < self.visible_rows() && i < self.model.row_count() {
    Some(i)
  } else {
    None
  }
}

///|
fn WaterfallView::set_hover(self : WaterfallView, h : Int32?) -> Bool {
  if self.hover == h {
    false
  } else {
    self.hover = h
    true
  }
}

///|
/// Input on the waterfall canvas (`rect` is the whole canvas).
pub fn WaterfallView::handle_input(
  self : WaterfallView,
  ev : @UiHostCore.InputEvent,
  rect : @charts.PlotRect,
) -> WaterfallAction {
  let bars = self.bars_rect(rect)
  let mut changed = false
  let mut action : WaterfallAction = Idle
  for intent in self.main.handle(ev, bars) {
    match intent {
      Hover(x, y, _) => {
        self.pointer = Some((x, y))
        if self.set_hover(self.row_at(rect, y)) {
          changed = true
        }
        // The readout follows the pointer.
        if self.hover is Some(_) {
          changed = true
        }
      }
      Leave => {
        self.pointer = None
        if self.set_hover(None) {
          changed = true
        }
      }
      Scroll(dy) =>
        if self.scroll_rows(dy) {
          changed = true
          match self.pointer {
            Some((_, y)) => ignore(self.set_hover(self.row_at(rect, y)))
            None => ()
          }
        }
      Click(x, y, clicks, _) if clicks == 1 =>
        match self.row_at(rect, y) {
          Some(i) => {
            let row = self.model.rows[i]
            let indent = row.depth.to_double() * 12.0
            action = if row.has_children && x - rect.x < indent + 16.0 {
              Toggle(row.span_id)
            } else {
              Select(row.span_id)
            }
          }
          None => ()
        }
      other => if self.view.apply(other) { changed = true }
    }
  }
  match action {
    Idle => if changed { Redraw } else { Idle }
    a => a
  }
}

///|
/// Overview strip geometry for a canvas of `width` x `height`.
pub fn waterfall_overview_rect(
  width : Double,
  height : Double,
) -> @charts.PlotRect {
  { x: 0.0, y: 0.0, w: width, h: height, }
}

///|
/// Input on the overview strip: drag outside the window brushes a new one,
/// drag inside moves it, click centres it, wheel / pinch zoom it, double
/// click shows the whole trace.
pub fn WaterfallView::handle_overview_input(
  self : WaterfallView,
  ev : @UiHostCore.InputEvent,
  rect : @charts.PlotRect,
) -> Bool {
  let (e0, e1) = self.view.extent()
  let ext = (e1 - e0).max(1.0e-9)
  let frac = fn(x : Double) {
    ((x - rect.x) / rect.w.max(1.0)).max(0.0).min(1.0)
  }
  // Window drag: handled here, before brush recognition.
  match (ev, self.moving) {
    (Pointer({ phase: Down, x, .. }), None) => {
      let (v0, v1) = self.view.range()
      let f = frac(x)
      let w0 = (v0 - e0) / ext
      let w1 = (v1 - e0) / ext
      if self.zoomed() && f >= w0 && f <= w1 {
        self.view.record()
        self.moving = Some((x, v0))
        return false
      }
    }
    (Pointer({ phase: Move, x, pressed: true, .. }), Some((x0, v0))) => {
      let (a, b) = self.view.range()
      let span = b - a
      let start = v0 + (x - x0) / rect.w.max(1.0) * ext
      self.view.pan((start - a) / span.max(1.0e-9))
      return true
    }
    (Pointer({ phase: Up | Cancel, .. }), Some(_)) => {
      self.moving = None
      return true
    }
    _ => ()
  }
  let mut changed = false
  for intent in self.overview.handle(ev, rect) {
    match intent {
      Brush(f0, f1) => {
        self.brush = Some((f0, f1))
        changed = true
      }
      BrushEnd(f0, f1) => {
        self.brush = None
        self.view.set(e0 + f0 * ext, e0 + f1 * ext)
        changed = true
      }
      BrushCancel => {
        self.brush = None
        changed = true
      }
      Click(x, _, 1, _) => {
        // Centre the window on the click.
        let (a, b) = self.view.range()
        let c = e0 + frac(x) * ext
        self.view.record()
        self.view.pan((c - (a + b) / 2.0) / (b - a).max(1.0e-9))
        changed = true
      }
      // Overview pans move the window with the pointer.
      Pan(df) => {
        let (a, b) = self.view.range()
        self.view.pan(-df * ext / (b - a).max(1.0e-9))
        changed = true
      }
      Zoom(f, factor) => {
        let (a, b) = self.view.range()
        let anchor = (e0 + f * ext - a) / (b - a).max(1.0e-9)
        self.view.zoom_at(anchor.max(0.0).min(1.0), factor)
        changed = true
      }
      Hover(_, _, _) | Leave | Focus(_) | Scroll(_) | Step(_) => ()
      other => if self.view.apply(other) { changed = true }
    }
  }
  changed
}

///|
/// Span readout under the pointer.
pub fn WaterfallView::tooltip(self : WaterfallView) -> @charts.TooltipModel? {
  guard (self.hover, self.pointer) is (Some(i), Some((x, y))) else {
    return None
  }
  let row = self.model.rows[i]
  let (t0, _) = self.model.extent()
  let rows = [
    @charts.TooltipRow::detail("service", row.service),
    @charts.TooltipRow::detail(
      "duration",
      @charts.format_value(row.duration_ms, unit="ms"),
    ),
    @charts.TooltipRow::detail(
      "self time",
      @charts.format_value(row.self_ms, unit="ms"),
    ),
    @charts.TooltipRow::detail(
      "starts at",
      "+" + @charts.format_value(row.start_ms - t0, unit="ms"),
    ),
    @charts.TooltipRow::detail(
      "status",
      if row.is_error {
        "error"
      } else {
        "ok"
      },
    ),
  ]
  if row.on_critical_path {
    rows.push(@charts.TooltipRow::detail("critical path", "yes"))
  }
  if row.events.length() > 0 {
    rows.push(
      @charts.TooltipRow::detail("events", row.events.length().to_string()),
    )
  }
  Some({ x, y: Some(y), header: row.name, rows, })
}

///|
/// Waterfall canvas batch for `rect` (the whole canvas).
pub fn WaterfallView::render(
  self : WaterfallView,
  rect : @charts.PlotRect,
  theme : @charts.ChartTheme,
  selected_id~ : String? = None,
) -> @UiCanvas.DrawBatchBuilder {
  let out = render_waterfall(
    self.model,
    rect,
    label_width=self.label_width,
    row_height=self.row_height,
    first_row=self.first,
    row_count=self.visible_rows(),
    selected_id~,
    minimap_height=0.0,
    right_gutter=self.right_gutter,
    palette=theme.palette,
    view=Some(self.view.range()),
    hover_row=self.hover,
    axis_height=self.axis_height,
    bg=theme.background,
    label_color=theme.text,
    error_color=theme.error,
  )
  if self.scrollable() {
    // Scroll thumb along the right edge of the rows.
    let total = self.model.row_count().to_double()
    let track_y = rect.y + self.axis_height
    let track_h = self.visible_rows().to_double() * self.row_height
    let thumb_h = (track_h * self.visible_rows().to_double() / total).max(16.0)
    let thumb_y = track_y +
      (track_h - thumb_h) *
      self.first.to_double() /
      (total - self.visible_rows().to_double()).max(1.0)
    let (r, g, b, _) = @charts.color_rgba(theme.muted)
    out.fill_round_rect(
      rect.x + rect.w - 5.0,
      thumb_y,
      3.0,
      thumb_h,
      1.5,
      1.5,
      r,
      g,
      b,
      a=0.55,
    )
  }
  out
}

///|
/// The rows without the hover highlight, memoized: hovering re-encodes
/// only `render_hover`, and the rows re-render only when the trace, the
/// window, the selection, the size or the theme change.
pub fn WaterfallView::render_rows_bytes(
  self : WaterfallView,
  rect : @charts.PlotRect,
  theme : @charts.ChartTheme,
  selected_id~ : String? = None,
) -> Bytes {
  let (v0, v1) = self.view.range()
  self.base.get(
    (
      (self.gen, v0, v1, selected_id),
      (rect.x, rect.y, rect.w, rect.h, self.first),
      theme,
    ),
    fn() {
      let hover = self.hover
      self.hover = None
      let out = self.render(rect, theme, selected_id~)
      self.hover = hover
      out.to_bytes()
    },
  )
}

///|
/// Hover layer drawn over `render_rows_bytes`: a tint across the hovered
/// row.
pub fn WaterfallView::render_hover(
  self : WaterfallView,
  rect : @charts.PlotRect,
  theme : @charts.ChartTheme,
) -> @UiCanvas.DrawBatchBuilder {
  let out = @UiCanvas.DrawBatchBuilder::new()
  match self.hover {
    Some(i) => {
      let y = rect.y +
        self.axis_height +
        (i - self.first).to_double() * self.row_height
      let (r, g, b, _) = @charts.color_rgba(theme.text)
      out.fill_rect(rect.x, y, rect.w, self.row_height, r, g, b, a=0.06)
    }
    None => ()
  }
  out
}

///|
/// Overview strip: every span compressed into the strip over the whole
/// trace, the shown window outlined and the rest dimmed, plus the live
/// brush while one is dragged (`render_overview_lanes_bytes` under
/// `render_overview_window`).
pub fn WaterfallView::render_overview(
  self : WaterfallView,
  rect : @charts.PlotRect,
  theme : @charts.ChartTheme,
) -> @UiCanvas.DrawBatchBuilder {
  let out = @UiCanvas.DrawBatchBuilder::new()
  self.emit_overview_lanes(out, rect, theme)
  self.emit_overview_window(out, rect, theme)
  out
}

///|
/// The span lanes of the overview, memoized per trace, size and theme.
pub fn WaterfallView::render_overview_lanes_bytes(
  self : WaterfallView,
  rect : @charts.PlotRect,
  theme : @charts.ChartTheme,
) -> Bytes {
  self.lanes.get((self.gen, (rect.x, rect.y, rect.w, rect.h), theme), fn() {
    let out = @UiCanvas.DrawBatchBuilder::new()
    self.emit_overview_lanes(out, rect, theme)
    out.to_bytes()
  })
}

///|
/// The overview's window, dimming and live brush (cheap; redrawn on every
/// view change).
pub fn WaterfallView::render_overview_window(
  self : WaterfallView,
  rect : @charts.PlotRect,
  theme : @charts.ChartTheme,
) -> @UiCanvas.DrawBatchBuilder {
  let out = @UiCanvas.DrawBatchBuilder::new()
  self.emit_overview_window(out, rect, theme)
  out
}

///|
fn WaterfallView::emit_overview_lanes(
  self : WaterfallView,
  out : @UiCanvas.DrawBatchBuilder,
  rect : @charts.PlotRect,
  theme : @charts.ChartTheme,
) -> Unit {
  let (e0, e1) = self.view.extent()
  let ext = (e1 - e0).max(1.0e-9)
  let rows = self.model.rows
  let (gr, gg, gb, ga) = @charts.color_rgba(theme.grid)
  out.fill_round_rect(
    rect.x,
    rect.y,
    rect.w,
    rect.h,
    4.0,
    4.0,
    gr,
    gg,
    gb,
    a=ga * 0.5,
  )
  let n = rows.length().max(1)
  let inner_h = rect.h - 6.0
  let pal_n = theme.palette.length().max(1)
  // Service colors resolved once per service, not per span.
  let colors : Map[String, Int32] = Map([])
  let color_of = fn(row : WaterfallRow) -> Int32 {
    if row.is_error {
      return pal_n
    }
    match colors.get(row.service) {
      Some(c) => c
      None => {
        let c = hash_str(row.service) % pal_n
        colors.set(row.service, c)
        c
      }
    }
  }
  let paint = fn(c : Int32) -> (Double, Double, Double, Double) {
    @charts.color_rgba(if c >= pal_n { theme.error } else { theme.palette[c] })
  }
  let max_lanes = (inner_h / 0.75).floor().to_int().max(1)
  if n <= max_lanes {
    let lane = inner_h / n.to_double()
    for i, row in rows {
      let x = rect.x + (row.start_ms - e0) / ext * rect.w
      let w = (row.duration_ms / ext * rect.w).max(1.0)
      let (r, g, b, a) = paint(color_of(row))
      out.fill_rect(
        x,
        rect.y + 3.0 + i.to_double() * lane,
        w,
        lane.min(3.0).max(0.75),
        r,
        g,
        b,
        a=a * 0.9,
      )
    }
    return
  }
  // More spans than pixel lanes: paint each lane's pixel coverage (errors
  // win), then emit one rect per run of equal color.
  let lanes = (inner_h / 1.0).floor().to_int().max(1)
  let cols = rect.w.ceil().to_int().max(1)
  let cover : FixedArray[Int32] = FixedArray::make(lanes * cols, -1)
  for i, row in rows {
    let lane = i * lanes / n
    let c = color_of(row)
    let a = ((row.start_ms - e0) / ext * rect.w).floor().to_int().max(0)
    let b = ((row.start_ms + row.duration_ms - e0) / ext * rect.w)
      .ceil()
      .to_int()
      .max(a + 1)
      .min(cols)
    for px in a..<b {
      let k = lane * cols + px
      if cover[k] < pal_n {
        cover[k] = c
      }
    }
  }
  let lane_h = inner_h / lanes.to_double()
  for lane in 0..<lanes {
    let y = rect.y + 3.0 + lane.to_double() * lane_h
    let mut px = 0
    while px < cols {
      let c = cover[lane * cols + px]
      let mut end = px + 1
      while end < cols && cover[lane * cols + end] == c {
        end = end + 1
      }
      if c >= 0 {
        let (r, g, b, a) = paint(c)
        out.fill_rect(
          rect.x + px.to_double(),
          y,
          (end - px).to_double(),
          lane_h,
          r,
          g,
          b,
          a=a * 0.9,
        )
      }
      px = end
    }
  }
}

///|
fn WaterfallView::emit_overview_window(
  self : WaterfallView,
  out : @UiCanvas.DrawBatchBuilder,
  rect : @charts.PlotRect,
  theme : @charts.ChartTheme,
) -> Unit {
  let (e0, e1) = self.view.extent()
  let ext = (e1 - e0).max(1.0e-9)
  let (v0, v1) = self.view.range()
  let wx0 = rect.x + (v0 - e0) / ext * rect.w
  let wx1 = rect.x + (v1 - e0) / ext * rect.w
  let (br, bgc, bb, _) = @charts.color_rgba(theme.surface)
  if wx0 > rect.x {
    out.fill_rect(rect.x, rect.y, wx0 - rect.x, rect.h, br, bgc, bb, a=0.6)
  }
  if wx1 < rect.x + rect.w {
    out.fill_rect(
      wx1,
      rect.y,
      rect.x + rect.w - wx1,
      rect.h,
      br,
      bgc,
      bb,
      a=0.6,
    )
  }
  let (sr, sg, sb, _) = @charts.color_rgba(theme.selection)
  if self.zoomed() {
    out.stroke_round_rect(
      wx0 + 0.5,
      rect.y + 0.5,
      (wx1 - wx0 - 1.0).max(2.0),
      rect.h - 1.0,
      3.0,
      3.0,
      1.5,
      sr,
      sg,
      sb,
      a=0.9,
    )
  }
  match self.brush {
    Some((f0, f1)) => {
      let bx = rect.x + f0 * rect.w
      let bw = (f1 - f0) * rect.w
      out.fill_rect(bx, rect.y, bw, rect.h, sr, sg, sb, a=0.18)
      out.draw_line(bx, rect.y, bx, rect.y + rect.h, 1.0, sr, sg, sb, a=0.9)
      out.draw_line(
        bx + bw,
        rect.y,
        bx + bw,
        rect.y + rect.h,
        1.0,
        sr,
        sg,
        sb,
        a=0.9,
      )
    }
    None => ()
  }
}
