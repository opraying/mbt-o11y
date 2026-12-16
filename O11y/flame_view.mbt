///|
/// Interactive flame graph: a horizontal viewport over the profile (click a
/// frame to zoom into it, drag to pan, pinch / wheel to zoom, double click
/// or Esc for the whole profile) and a frame readout under the pointer.

///|
#derive(Eq, Debug)
pub(all) enum FlameAction {
  Idle
  Redraw
  /// A frame was clicked (the view zoomed to it): its function name.
  Pick(String)
}

///|
pub struct FlameView {
  priv mut root : ProfileNode
  priv view : @charts.Viewport1D
  priv input : @charts.Interaction
  priv mut hover : FlameFrame?
  priv mut pointer : (Double, Double)?
  row_h : Double
}

///|
pub fn FlameView::new(root : ProfileNode, row_h~ : Double = 18.0) -> FlameView {
  {
    root,
    view: @charts.Viewport1D::new(0.0, 1.0, min_span_frac=1.0e-5),
    input: @charts.Interaction::new(config={
      ..@charts.InteractionConfig::default(),
      // Clicks zoom into frames; a double click undoes them all.
      double_click_resets: true,
    }),
    hover: None,
    pointer: None,
    row_h,
  }
}

///|
pub fn FlameView::set_root(self : FlameView, root : ProfileNode) -> Unit {
  if !physical_equal(root, self.root) {
    self.root = root
    self.view.reset()
    self.hover = None
  }
}

///|
pub fn FlameView::height(self : FlameView) -> Double {
  (profile_depth(self.root).to_double() * self.row_h + 8.0).max(24.0)
}

///|
/// Shown part of the profile as fractions of the root's width.
pub fn FlameView::range(self : FlameView) -> (Double, Double) {
  self.view.range()
}

///|
pub fn FlameView::zoomed(self : FlameView) -> Bool {
  !self.view.is_full()
}

///|
/// Frames laid out for `rect` at the current zoom, clipped to it.
pub fn FlameView::frames(
  self : FlameView,
  rect : @charts.PlotRect,
) -> Array[FlameFrame] {
  let (lo, hi) = self.view.range()
  let total = rect.w / (hi - lo).max(1.0e-9)
  let shift = lo * total
  let out : Array[FlameFrame] = []
  for f in flame_layout(self.root, total, rect_y=4.0, row_h=self.row_h) {
    let x0 = (f.x - shift).max(0.0)
    let x1 = (f.x + f.w - shift).min(rect.w)
    if x1 - x0 >= 0.5 {
      out.push({ ..f, x: x0, w: x1 - x0, })
    }
  }
  out
}

///|
fn FlameView::frame_at(
  self : FlameView,
  rect : @charts.PlotRect,
  x : Double,
  y : Double,
) -> FlameFrame? {
  let lx = x - rect.x
  let ly = y - rect.y
  self
  .frames(rect)
  .iter()
  .find_first(fn(f) {
    lx >= f.x && lx < f.x + f.w && ly >= f.y && ly < f.y + f.h
  })
}

///|
pub fn FlameView::handle_input(
  self : FlameView,
  ev : @UiHostCore.InputEvent,
  rect : @charts.PlotRect,
) -> FlameAction {
  let mut changed = false
  let mut pick : String? = None
  for intent in self.input.handle(ev, rect) {
    match intent {
      Hover(x, y, _) => {
        self.pointer = Some((x, y))
        let h = self.frame_at(rect, x, y)
        let same = match (h, self.hover) {
          (Some(a), Some(b)) =>
            a.name == b.name && a.depth == b.depth && a.x == b.x
          (None, None) => true
          _ => false
        }
        self.hover = h
        // The readout follows the pointer even over the same frame.
        if !same || h is Some(_) {
          changed = true
        }
      }
      Leave => {
        self.pointer = None
        if self.hover is Some(_) {
          self.hover = None
          changed = true
        }
      }
      Click(x, y, 1, _) =>
        match self.frame_at(rect, x, y) {
          Some(f) => {
            // Zoom to the frame: its span becomes the whole width.
            let (lo, hi) = self.view.range()
            let span = hi - lo
            let a = lo + f.x / rect.w * span
            let b = lo + (f.x + f.w) / rect.w * span
            self.view.set(a, b)
            pick = Some(f.name)
            changed = true
          }
          None => ()
        }
      other =>
        if self.view.apply(other) {
          changed = true
          self.hover = None
        }
    }
  }
  match pick {
    Some(name) => Pick(name)
    None => if changed { Redraw } else { Idle }
  }
}

///|
/// Readout of the frame under the pointer.
pub fn FlameView::tooltip(self : FlameView) -> @charts.TooltipModel? {
  guard (self.hover, self.pointer) is (Some(f), Some((x, y))) else {
    return None
  }
  let total = self.root.value.max(1.0)
  Some({
    x,
    y: Some(y),
    header: f.name,
    rows: [
      @charts.TooltipRow::detail(
        "total",
        "\{fixed1(f.value / total * 100.0)}% · \{f.value.to_int()} samples",
      ),
      @charts.TooltipRow::detail(
        "self",
        "\{fixed1(f.self_value / total * 100.0)}% · \{f.self_value.to_int()} samples",
      ),
      @charts.TooltipRow::detail("depth", f.depth.to_string()),
    ],
  })
}

///|
fn fixed1(v : Double) -> String {
  let r = (v * 10.0).round() / 10.0
  let s = r.to_string()
  if s.contains(".") {
    s
  } else {
    s + ".0"
  }
}

///|
pub fn FlameView::render(
  self : FlameView,
  rect : @charts.PlotRect,
  theme : @charts.ChartTheme,
  highlight~ : String = "",
) -> @UiCanvas.DrawBatchBuilder {
  let out = render_flame(
    self.frames(rect),
    rect,
    palette=@charts.flame_palette(),
    highlight~,
  )
  match self.hover {
    Some(f) => {
      let (r, g, b, _) = @charts.color_rgba(theme.text)
      out.stroke_round_rect(
        rect.x + f.x + 0.5,
        rect.y + f.y + 0.5,
        (f.w - 1.0).max(1.0),
        f.h - 1.0,
        2.0,
        2.0,
        1.5,
        r,
        g,
        b,
        a=0.9,
      )
    }
    None => ()
  }
  out
}
