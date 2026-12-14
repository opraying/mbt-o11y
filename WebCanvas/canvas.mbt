///|
/// Standardized Canvas2D-style facade compiling to canonical HDB1.
///
/// The web `CanvasRenderingContext2D` vocabulary (state stack, path
/// construction, dash, text align/baseline, measure) is the user-facing
/// standard; underneath, everything becomes an HDB1 batch that every
/// platform host replays. Rules:
/// - bezier/quadratic/arc curves are subdivided at path-record time;
/// - `fill()` / `stroke()` emit one `FillPath` / `StrokePath` (dash, round
///   joins), drawn natively by hosts with paths and lowered by the rest;
/// - text align passes through to `DrawText`, so the host anchors the run
///   with its own font metrics; `measure_text` is an estimate.
/// Transforms pass through to the builder immediately; path points are
/// recorded in user space at record time, so `fill()`/`stroke()` should be
/// called before changing the transform (Canvas2D-transformed-path corner
/// cases are out of scope for the MVP).

///|
#derive(Eq, Debug)
pub(all) enum TextAlign {
  Start
  Center
  End
}

///|
#derive(Eq, Debug)
pub(all) enum TextBaseline {
  Alphabetic
  Top
  Middle
  Bottom
}

///|
pub struct CanvasCtx {
  priv builder : @UiCanvas.DrawBatchBuilder
  priv mut fill_color : @color.Color
  priv mut stroke_color : @color.Color
  priv mut line_width : Double
  priv mut dash : Array[Double]
  priv mut dash_offset : Double
  priv mut alpha : Double
  priv mut font_size : Double
  priv mut font_weight : Int32
  priv mut text_align : TextAlign
  priv mut text_baseline : TextBaseline
  // Recorded subpaths: points, plus a parallel closed-flags array.
  priv paths : Array[Array[(Double, Double)]]
  priv closed : Array[Bool]
}

///|
pub fn CanvasCtx::new() -> CanvasCtx {
  {
    builder: @UiCanvas.DrawBatchBuilder::new(),
    fill_color: @color.Color::rgba(r=0, g=0, b=0, a=255),
    stroke_color: @color.Color::rgba(r=0, g=0, b=0, a=255),
    line_width: 1.0,
    dash: [],
    dash_offset: 0.0,
    alpha: 1.0,
    font_size: 11.0,
    font_weight: 400,
    text_align: Start,
    text_baseline: Alphabetic,
    paths: [],
    closed: [],
  }
}

///|
pub fn CanvasCtx::builder(self : CanvasCtx) -> @UiCanvas.DrawBatchBuilder {
  self.builder
}

///|
pub fn CanvasCtx::to_bytes(self : CanvasCtx) -> Bytes {
  self.builder.to_bytes()
}

///|
pub fn CanvasCtx::clear(self : CanvasCtx) -> Unit {
  self.builder.clear()
  self.paths.clear()
  self.closed.clear()
}

///|
fn rgba_of(
  c : @color.Color,
  alpha : Double,
) -> (Double, Double, Double, Double) {
  (
    c.r().to_double() / 255.0,
    c.g().to_double() / 255.0,
    c.b().to_double() / 255.0,
    c.a().to_double() / 255.0 * alpha,
  )
}

///|
pub fn CanvasCtx::save(self : CanvasCtx) -> Unit {
  self.builder.save()
}

///|
pub fn CanvasCtx::restore(self : CanvasCtx) -> Unit {
  self.builder.restore()
}

///|
pub fn CanvasCtx::translate(self : CanvasCtx, x : Double, y : Double) -> Unit {
  self.builder.translate(x, y)
}

///|
pub fn CanvasCtx::scale(self : CanvasCtx, x : Double, y : Double) -> Unit {
  self.builder.scale(x, y)
}

///|
pub fn CanvasCtx::rotate(self : CanvasCtx, angle : Double) -> Unit {
  self.builder.rotate(angle)
}

///|
pub fn CanvasCtx::set_fill_style(self : CanvasCtx, c : @color.Color) -> Unit {
  self.fill_color = c
}

///|
pub fn CanvasCtx::set_stroke_style(self : CanvasCtx, c : @color.Color) -> Unit {
  self.stroke_color = c
}

///|
pub fn CanvasCtx::set_line_width(self : CanvasCtx, w : Double) -> Unit {
  self.line_width = if w <= 0.0 { 1.0 } else { w }
}

///|
pub fn CanvasCtx::set_line_dash(self : CanvasCtx, dash : Array[Double]) -> Unit {
  let copy : Array[Double] = []
  for v in dash {
    copy.push(v)
  }
  self.dash = copy
  self.dash_offset = 0.0
}

///|
pub fn CanvasCtx::set_global_alpha(self : CanvasCtx, a : Double) -> Unit {
  self.alpha = a.max(0.0).min(1.0)
}

///|
pub fn CanvasCtx::set_font(
  self : CanvasCtx,
  size~ : Double = 11.0,
  weight~ : Int32 = 400,
) -> Unit {
  self.font_size = if size <= 0.0 { 11.0 } else { size }
  self.font_weight = weight
}

///|
pub fn CanvasCtx::set_text_align(self : CanvasCtx, align : TextAlign) -> Unit {
  self.text_align = align
}

///|
pub fn CanvasCtx::set_text_baseline(
  self : CanvasCtx,
  baseline : TextBaseline,
) -> Unit {
  self.text_baseline = baseline
}

///|
/// Estimated advance width of `text` at the current font size. HDB1 has no
/// font-metrics channel, so this is a documented approximation
/// (`0.52 * font_size` per char) — good enough for align/axis layout.
pub fn CanvasCtx::measure_text(self : CanvasCtx, text : String) -> Double {
  // Count Unicode scalar values, not bytes.
  let mut n = 0
  for _c in text {
    n = n + 1
  }
  n.to_double() * self.font_size * 0.52
}

///|
pub fn CanvasCtx::fill_rect(
  self : CanvasCtx,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> Unit {
  let (r, g, b, a) = rgba_of(self.fill_color, self.alpha)
  self.builder.fill_rect(x, y, w, h, r, g, b, a~)
}

///|
pub fn CanvasCtx::stroke_rect(
  self : CanvasCtx,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> Unit {
  let (r, g, b, a) = rgba_of(self.stroke_color, self.alpha)
  self.builder.stroke_rect(x, y, w, h, self.line_width, r, g, b, a~)
}

///|
pub fn CanvasCtx::clear_rect(
  self : CanvasCtx,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> Unit {
  self.builder.clear_rect(x, y, w, h)
}

///|
pub fn CanvasCtx::begin_path(self : CanvasCtx) -> Unit {
  self.paths.clear()
  self.closed.clear()
}

///|
fn CanvasCtx::ctx_current(self : CanvasCtx) -> Array[(Double, Double)]? {
  if self.paths.length() == 0 {
    None
  } else {
    Some(self.paths[self.paths.length() - 1])
  }
}

///|
pub fn CanvasCtx::move_to(self : CanvasCtx, x : Double, y : Double) -> Unit {
  self.paths.push([(x, y)])
  self.closed.push(false)
}

///|
pub fn CanvasCtx::line_to(self : CanvasCtx, x : Double, y : Double) -> Unit {
  match self.ctx_current() {
    Some(path) => path.push((x, y))
    None => self.move_to(x, y)
  }
}

///|
fn quad_point(
  p0 : (Double, Double),
  p1 : (Double, Double),
  p2 : (Double, Double),
  t : Double,
) -> (Double, Double) {
  let u = 1.0 - t
  (
    u * u * p0.0 + 2.0 * u * t * p1.0 + t * t * p2.0,
    u * u * p0.1 + 2.0 * u * t * p1.1 + t * t * p2.1,
  )
}

///|
fn cubic_point(
  p0 : (Double, Double),
  p1 : (Double, Double),
  p2 : (Double, Double),
  p3 : (Double, Double),
  t : Double,
) -> (Double, Double) {
  let u = 1.0 - t
  (
    u * u * u * p0.0 +
    3.0 * u * u * t * p1.0 +
    3.0 * u * t * t * p2.0 +
    t * t * t * p3.0,
    u * u * u * p0.1 +
    3.0 * u * u * t * p1.1 +
    3.0 * u * t * t * p2.1 +
    t * t * t * p3.1,
  )
}

///|
pub fn CanvasCtx::quadratic_curve_to(
  self : CanvasCtx,
  cpx : Double,
  cpy : Double,
  x : Double,
  y : Double,
) -> Unit {
  match self.ctx_current() {
    Some(path) => {
      let p0 = path[path.length() - 1]
      let steps = 16
      let mut i = 1
      while i <= steps {
        path.push(
          quad_point(p0, (cpx, cpy), (x, y), i.to_double() / steps.to_double()),
        )
        i = i + 1
      }
    }
    None => self.move_to(x, y)
  }
}

///|
pub fn CanvasCtx::bezier_curve_to(
  self : CanvasCtx,
  cp1x : Double,
  cp1y : Double,
  cp2x : Double,
  cp2y : Double,
  x : Double,
  y : Double,
) -> Unit {
  match self.ctx_current() {
    Some(path) => {
      let p0 = path[path.length() - 1]
      let steps = 24
      let mut i = 1
      while i <= steps {
        path.push(
          cubic_point(
            p0,
            (cp1x, cp1y),
            (cp2x, cp2y),
            (x, y),
            i.to_double() / steps.to_double(),
          ),
        )
        i = i + 1
      }
    }
    None => self.move_to(x, y)
  }
}

///|
/// Append an arc (subdivided) as path points. Angles in radians, measured
/// from +x axis, clockwise increasing (screen coords).
pub fn CanvasCtx::arc(
  self : CanvasCtx,
  x : Double,
  y : Double,
  radius : Double,
  start_angle : Double,
  end_angle : Double,
  counterclockwise~ : Bool = false,
) -> Unit {
  if radius <= 0.0 {
    return
  }
  let two_pi = 6.283185307179586
  let mut sweep = end_angle - start_angle
  if !counterclockwise {
    while sweep < 0.0 {
      sweep = sweep + two_pi
    }
    if sweep == 0.0 {
      sweep = two_pi
    }
  } else {
    while sweep > 0.0 {
      sweep = sweep - two_pi
    }
    if sweep == 0.0 {
      sweep = -two_pi
    }
  }
  let steps = (sweep.abs() / 0.15).ceil().to_int().max(2)
  let mut i = 0
  while i <= steps {
    let a = start_angle + sweep * i.to_double() / steps.to_double()
    let px = x + radius * @math.cos(a)
    let py = y + radius * @math.sin(a)
    if i == 0 {
      // Canvas2D arc() connects to the arc start with a line when a subpath
      // exists; a fresh subpath just moves.
      match self.ctx_current() {
        Some(_) => self.line_to(px, py)
        None => self.move_to(px, py)
      }
    } else {
      self.line_to(px, py)
    }
    i = i + 1
  }
}

///|
pub fn CanvasCtx::close_path(self : CanvasCtx) -> Unit {
  match self.ctx_current() {
    Some(path) if path.length() > 0 => {
      let first = path[0]
      path.push(first)
      self.closed[self.closed.length() - 1] = true
    }
    _ => ()
  }
}

///|
/// The recorded sub-paths as HDB1 path verbs.
fn CanvasCtx::path_verbs(self : CanvasCtx) -> Array[@UiCanvas.PathVerb] {
  let verbs : Array[@UiCanvas.PathVerb] = []
  for path in self.paths {
    if path.length() < 2 {
      continue
    }
    verbs.push(MoveTo(path[0].0, path[0].1))
    for i in 1..<path.length() {
      verbs.push(LineTo(path[i].0, path[i].1))
    }
  }
  verbs
}

///|
/// Fill the recorded path (non-zero winding, sub-paths close implicitly).
pub fn CanvasCtx::fill(self : CanvasCtx) -> Unit {
  let (r, g, b, a) = rgba_of(self.fill_color, self.alpha)
  self.builder.fill_path(self.path_verbs(), Solid(r, g, b, a))
}

///|
/// Stroke the recorded path with the current width and `set_line_dash`.
pub fn CanvasCtx::stroke(self : CanvasCtx) -> Unit {
  let (r, g, b, a) = rgba_of(self.stroke_color, self.alpha)
  self.builder.stroke_path(
    self.path_verbs(),
    @UiCanvas.StrokeStyle::new(
      self.line_width,
      join=Round,
      dash=self.dash.map(fn(d) { d.abs() }),
      dash_offset=self.dash_offset,
    ),
    Solid(r, g, b, a),
  )
}

///|
pub fn CanvasCtx::fill_text(
  self : CanvasCtx,
  text : String,
  x : Double,
  y : Double,
) -> Unit {
  let align : @UiCanvas.TextAlign = match self.text_align {
    Start => Left
    Center => Center
    End => Right
  }
  let dy = match self.text_baseline {
    Alphabetic => 0.0
    Top => self.font_size
    Middle => self.font_size / 2.0
    Bottom => self.font_size * 0.2
  }
  let (r, g, b, a) = rgba_of(self.fill_color, self.alpha)
  self.builder.draw_text(
    text,
    x,
    y + dy,
    self.font_size,
    r,
    g,
    b,
    a~,
    font_weight=self.font_weight,
    align~,
  )
}

///|
pub fn CanvasCtx::draw_bitmap_rgba(
  self : CanvasCtx,
  rgba : Bytes,
  img_w : Int32,
  img_h : Int32,
  dx : Double,
  dy : Double,
  dw : Double,
  dh : Double,
) -> Bool {
  self.builder.draw_bitmap_rgba(
    dx,
    dy,
    dw,
    dh,
    img_w,
    img_h,
    rgba,
    alpha=self.alpha,
  )
}

///|
pub fn CanvasCtx::clip_rect(
  self : CanvasCtx,
  x : Double,
  y : Double,
  w : Double,
  h : Double,
) -> Unit {
  self.builder.clip_rect(x, y, w, h)
}
