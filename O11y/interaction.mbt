///|
/// Chart interaction shared by every chart: one recognizer turns the host
/// input stream (`@UiHostCore.InputEvent`: pointer, wheel, pinch, keys)
/// into chart intents in plot fractions, and each chart applies the intents
/// it understands (`ChartTarget`). Gestures therefore behave the same on
/// every chart:
///
/// | Input | Intent |
/// | --- | --- |
/// | hover | `Hover` (cursor / tooltip); leaving the chart: `Leave` |
/// | drag | `Pan` (or `Brush` per `InteractionConfig.drag`) |
/// | Shift+drag | `Brush` (select a range, released: zoom to it) |
/// | horizontal scroll / Shift+wheel | `Pan` |
/// | pinch, Cmd/Ctrl/Option+wheel | `Zoom` around the pointer |
/// | click / double click | `Click` (clicks = 1 / 2); double click resets by default |
/// | ← / → (Shift: ×5) | `Pan`; Option+← / →: `Step` the cursor |
/// | ↑ / ↓, + / - | `Zoom` around the pointer (or the middle) |
/// | Esc | cancel a brush, else `Reset`; `0`: `Reset`; Backspace: `Back`; End: `Latest` |
///
/// Continuous gestures (a drag, a run of wheel or pinch samples) open with
/// one `GestureStart`, so a target records one undo step per gesture.

///|
/// What a drag does.
#derive(Eq, Debug)
pub(all) enum DragAction {
  /// Move the viewport with the pointer.
  Pan
  /// Select a range; on release the chart zooms to it.
  Brush
  /// Drags are ignored (clicks still work).
  Nothing
}

///|
/// What a plain vertical wheel does when the host delivers it (the host's
/// `input_wheel` capture decides whether page scrolling keeps it).
#derive(Eq, Debug)
pub(all) enum VerticalWheel {
  Zoom
  /// `Scroll` intents (row lists such as the waterfall).
  Scroll
  Ignore
}

///|
#derive(Eq, Debug)
pub(all) struct InteractionConfig {
  drag : DragAction
  shift_drag : DragAction
  vertical_wheel : VerticalWheel
  /// Double click sends `Reset` after its `Click`.
  double_click_resets : Bool
  /// Pointer travel (px) before a press becomes a drag.
  click_slop : Double
  /// Viewport fraction per arrow key press.
  key_pan : Double
  /// Zoom factor per key press.
  key_zoom : Double
  /// Zoom per point of wheel travel (`exp(rate * dy)`).
  wheel_zoom_rate : Double
}

///|
/// Time-series defaults: drag pans, Shift+drag brushes.
pub fn InteractionConfig::default() -> InteractionConfig {
  {
    drag: Pan,
    shift_drag: Brush,
    vertical_wheel: Zoom,
    double_click_resets: true,
    click_slop: 4.0,
    key_pan: 0.1,
    key_zoom: 1.5,
    wheel_zoom_rate: 0.01,
  }
}

///|
/// Overview strips (minimaps): drag selects the window, Shift+drag pans it.
pub fn InteractionConfig::overview() -> InteractionConfig {
  { ..InteractionConfig::default(), drag: Brush, shift_drag: Pan, }
}

///|
/// Chart intents. Fractions are of the plot rect width (`fx` = 0 at its
/// left edge); `x` / `y` are canvas coordinates.
#derive(Eq, Debug)
pub(all) enum ChartIntent {
  Hover(Double, Double, Double)
  Leave
  /// A new continuous gesture begins (record an undo step now).
  GestureStart
  /// Move the view by a fraction of its span (positive: later / right).
  Pan(Double)
  /// Zoom around the anchor fraction by a factor (> 1 zooms in).
  Zoom(Double, Double)
  /// Live brush between two fractions (ordered).
  Brush(Double, Double)
  BrushEnd(Double, Double)
  BrushCancel
  /// Plain vertical wheel travel in points (positive: content down).
  Scroll(Double)
  Click(Double, Double, Int32, @UiHostCore.InputModifiers)
  /// Move the cursor by whole samples (keyboard).
  Step(Int32)
  Reset
  Back
  /// Jump to the newest data and follow it.
  Latest
  Focus(Bool)
}

///|
priv enum DragState {
  Idle
  Pressed(Double, Double, Int32, @UiHostCore.InputModifiers)
  Panning(Double)
  Brushing(Double, Double)
}

///|
/// Gesture recognizer for one chart (one per canvas).
pub struct Interaction {
  priv config : InteractionConfig
  priv mut state : DragState
  priv mut pointer : (Double, Double)?
  priv mut last_continuous_ms : Double
  priv mut focused : Bool
}

///|
pub fn Interaction::new(
  config~ : InteractionConfig = InteractionConfig::default(),
) -> Interaction {
  {
    config,
    state: Idle,
    pointer: None,
    last_continuous_ms: -1.0e18,
    focused: false,
  }
}

///|
pub fn Interaction::config(self : Interaction) -> InteractionConfig {
  self.config
}

///|
/// A drag or brush is in progress.
pub fn Interaction::dragging(self : Interaction) -> Bool {
  self.state is (Panning(_) | Brushing(_, _))
}

///|
/// Last hover position (canvas coordinates) while the pointer is over the chart.
pub fn Interaction::pointer(self : Interaction) -> (Double, Double)? {
  self.pointer
}

///|
pub fn Interaction::focused(self : Interaction) -> Bool {
  self.focused
}

///|
fn frac_in(rect : @chart.PlotRect, x : Double) -> Double {
  if rect.w <= 0.0 {
    0.5
  } else {
    (x - rect.x) / rect.w
  }
}

///|
fn clamp01(f : Double) -> Double {
  f.max(0.0).min(1.0)
}

///|
/// Open a continuous gesture unless one ran within the last 400 ms.
fn Interaction::continuous(
  self : Interaction,
  t : Double,
  out : Array[ChartIntent],
) -> Unit {
  if t - self.last_continuous_ms > 400.0 {
    out.push(GestureStart)
  }
  self.last_continuous_ms = t
}

///|
fn Interaction::anchor(self : Interaction, rect : @chart.PlotRect) -> Double {
  match self.pointer {
    Some((x, _)) => clamp01(frac_in(rect, x))
    None => 0.5
  }
}

///|
/// Intents for one input event over the plot rect `rect`.
pub fn Interaction::handle(
  self : Interaction,
  ev : @UiHostCore.InputEvent,
  rect : @chart.PlotRect,
) -> Array[ChartIntent] {
  let out : Array[ChartIntent] = []
  let w = rect.w.max(1.0)
  match ev {
    Pointer(p) =>
      match p.phase {
        Down => self.state = Pressed(p.x, p.y, p.clicks, p.mods)
        Move =>
          match self.state {
            Pressed(x0, y0, _, mods) => {
              let d = ((p.x - x0) * (p.x - x0) + (p.y - y0) * (p.y - y0)).sqrt()
              if d >= self.config.click_slop {
                let action = if mods.shift {
                  self.config.shift_drag
                } else {
                  self.config.drag
                }
                match action {
                  Pan => {
                    out.push(GestureStart)
                    self.last_continuous_ms = p.time_ms
                    out.push(Pan(-(p.x - x0) / w))
                    self.state = Panning(p.x)
                  }
                  Brush => {
                    let f0 = clamp01(frac_in(rect, x0))
                    let f1 = clamp01(frac_in(rect, p.x))
                    out.push(Brush(f0.min(f1), f0.max(f1)))
                    self.state = Brushing(f0, f1)
                  }
                  Nothing => ()
                }
              }
            }
            Panning(last) => {
              self.last_continuous_ms = p.time_ms
              out.push(Pan(-(p.x - last) / w))
              self.state = Panning(p.x)
            }
            Brushing(f0, _) => {
              let f1 = clamp01(frac_in(rect, p.x))
              out.push(Brush(f0.min(f1), f0.max(f1)))
              self.state = Brushing(f0, f1)
            }
            Idle => {
              self.pointer = Some((p.x, p.y))
              out.push(Hover(p.x, p.y, frac_in(rect, p.x)))
            }
          }
        Up => {
          match self.state {
            Pressed(_, _, clicks, mods) => {
              out.push(Click(p.x, p.y, clicks.max(1), mods))
              if clicks >= 2 && self.config.double_click_resets {
                out.push(Reset)
              }
            }
            Panning(_) => ()
            Brushing(f0, f1) =>
              if (f1 - f0).abs() * w >= self.config.click_slop {
                out.push(BrushEnd(f0.min(f1), f0.max(f1)))
              } else {
                out.push(BrushCancel)
              }
            Idle => ()
          }
          self.state = Idle
          self.pointer = Some((p.x, p.y))
          out.push(Hover(p.x, p.y, frac_in(rect, p.x)))
        }
        Enter => ()
        Leave =>
          // A drag keeps going outside the chart until the button is released.
          if self.state is Idle {
            self.pointer = None
            out.push(Leave)
          }
        Cancel => {
          if self.state is Brushing(_, _) {
            out.push(BrushCancel)
          }
          self.state = Idle
        }
      }
    Wheel(wh) => {
      let zoom_mod = wh.mods.primary() || wh.mods.alt
      if zoom_mod {
        self.continuous(wh.time_ms, out)
        out.push(
          Zoom(
            clamp01(frac_in(rect, wh.x)),
            @math.exp(self.config.wheel_zoom_rate * wh.dy),
          ),
        )
      } else if wh.dx.abs() >= wh.dy.abs() || wh.mods.shift {
        // Shift+wheel on a mouse arrives as dy on some devices.
        let d = if wh.dx.abs() >= wh.dy.abs() { wh.dx } else { wh.dy }
        if d != 0.0 {
          self.continuous(wh.time_ms, out)
          out.push(Pan(-d / w))
        }
      } else {
        match self.config.vertical_wheel {
          Zoom => {
            self.continuous(wh.time_ms, out)
            out.push(
              Zoom(
                clamp01(frac_in(rect, wh.x)),
                @math.exp(self.config.wheel_zoom_rate * wh.dy),
              ),
            )
          }
          Scroll => out.push(Scroll(wh.dy))
          Ignore => ()
        }
      }
    }
    Magnify(m) =>
      if m.delta != 0.0 {
        self.continuous(m.time_ms, out)
        out.push(Zoom(clamp01(frac_in(rect, m.x)), (1.0 + m.delta).max(0.2)))
      }
    Key(k) =>
      if k.down {
        let big = if k.mods.shift { 5.0 } else { 1.0 }
        match k.key {
          "ArrowLeft" =>
            if k.mods.alt {
              out.push(Step(-1))
            } else {
              out.push(GestureStart)
              out.push(Pan(-self.config.key_pan * big))
            }
          "ArrowRight" =>
            if k.mods.alt {
              out.push(Step(1))
            } else {
              out.push(GestureStart)
              out.push(Pan(self.config.key_pan * big))
            }
          "ArrowUp" | "+" | "=" => {
            out.push(GestureStart)
            out.push(Zoom(self.anchor(rect), self.config.key_zoom))
          }
          "ArrowDown" | "-" | "_" => {
            out.push(GestureStart)
            out.push(Zoom(self.anchor(rect), 1.0 / self.config.key_zoom))
          }
          "Escape" =>
            if self.state is Brushing(_, _) {
              self.state = Idle
              out.push(BrushCancel)
            } else {
              out.push(Reset)
            }
          "0" => out.push(Reset)
          "Backspace" | "Delete" => out.push(Back)
          "End" => out.push(Latest)
          _ => ()
        }
      }
    Focus(f) => {
      self.focused = f
      if !f {
        if self.state is Brushing(_, _) {
          out.push(BrushCancel)
        }
        self.state = Idle
      }
      out.push(Focus(f))
    }
  }
  out
}

///|
/// A chart that reacts to intents. `apply` returns `true` when the chart
/// changed and needs a redraw.
pub(open) trait ChartTarget {
  fn apply(Self, ChartIntent) -> Bool
}

///|
/// Apply `intents` to every target in order (linked charts share a
/// viewport and cursor by receiving the same intents).
pub fn[T : ChartTarget] apply_intents(
  targets : Array[T],
  intents : Array[ChartIntent],
) -> Bool {
  let mut changed = false
  for it in intents {
    for t in targets {
      if t.apply(it) {
        changed = true
      }
    }
  }
  changed
}

///|
/// 1-D viewport over a fixed extent (trace time, profile width): pan, zoom
/// around an anchor, brush to a range, bounded undo history.
pub struct Viewport1D {
  priv mut lo : Double
  priv mut hi : Double
  priv mut ext_lo : Double
  priv mut ext_hi : Double
  priv min_span_frac : Double
  priv hist : Array[(Double, Double)]
}

///|
pub fn Viewport1D::new(
  lo : Double,
  hi : Double,
  min_span_frac~ : Double = 1.0e-4,
) -> Viewport1D {
  let h = if hi > lo { hi } else { lo + 1.0 }
  { lo, hi: h, ext_lo: lo, ext_hi: h, min_span_frac, hist: [], }
}

///|
pub fn Viewport1D::range(self : Viewport1D) -> (Double, Double) {
  (self.lo, self.hi)
}

///|
pub fn Viewport1D::extent(self : Viewport1D) -> (Double, Double) {
  (self.ext_lo, self.ext_hi)
}

///|
/// The whole extent is in view.
pub fn Viewport1D::is_full(self : Viewport1D) -> Bool {
  let span = self.ext_hi - self.ext_lo
  self.lo <= self.ext_lo + span * 1.0e-6 &&
  self.hi >= self.ext_hi - span * 1.0e-6
}

///|
/// Change the extent (new data); keeps the view when it still fits.
pub fn Viewport1D::set_extent(
  self : Viewport1D,
  lo : Double,
  hi : Double,
) -> Unit {
  let h = if hi > lo { hi } else { lo + 1.0 }
  let full = self.is_full()
  self.ext_lo = lo
  self.ext_hi = h
  if full || self.hi <= lo || self.lo >= h {
    self.lo = lo
    self.hi = h
    self.hist.clear()
  } else {
    self.clamp()
  }
}

///|
/// Value at fraction `f` of the view.
pub fn Viewport1D::at(self : Viewport1D, f : Double) -> Double {
  self.lo + f * (self.hi - self.lo)
}

///|
/// Fraction of the view at value `v`.
pub fn Viewport1D::frac(self : Viewport1D, v : Double) -> Double {
  (v - self.lo) / (self.hi - self.lo).max(1.0e-12)
}

///|
fn Viewport1D::clamp(self : Viewport1D) -> Unit {
  let ext = self.ext_hi - self.ext_lo
  let min_span = (ext * self.min_span_frac).max(1.0e-9)
  let mut span = (self.hi - self.lo).max(min_span).min(ext)
  if span <= 0.0 {
    span = ext
  }
  let mut lo = self.lo.max(self.ext_lo)
  if lo + span > self.ext_hi {
    lo = self.ext_hi - span
  }
  self.lo = lo
  self.hi = lo + span
}

///|
pub fn Viewport1D::record(self : Viewport1D) -> Unit {
  self.hist.push((self.lo, self.hi))
  if self.hist.length() > 64 {
    self.hist.remove(0) |> ignore
  }
}

///|
pub fn Viewport1D::pan(self : Viewport1D, df : Double) -> Unit {
  let d = df * (self.hi - self.lo)
  self.lo = self.lo + d
  self.hi = self.hi + d
  self.clamp()
}

///|
pub fn Viewport1D::zoom_at(
  self : Viewport1D,
  f : Double,
  factor : Double,
) -> Unit {
  if factor <= 0.0 {
    return
  }
  let focus = self.at(f)
  let span = (self.hi - self.lo) / factor
  self.lo = focus - f * span
  self.hi = self.lo + span
  self.clamp()
}

///|
/// Show `[a, b]` (values), recording an undo step.
pub fn Viewport1D::set(self : Viewport1D, a : Double, b : Double) -> Unit {
  if b <= a {
    return
  }
  self.record()
  self.lo = a
  self.hi = b
  self.clamp()
}

///|
pub fn Viewport1D::reset(self : Viewport1D) -> Unit {
  self.hist.clear()
  self.lo = self.ext_lo
  self.hi = self.ext_hi
}

///|
pub fn Viewport1D::back(self : Viewport1D) -> Bool {
  match self.hist.pop() {
    Some((a, b)) => {
      self.lo = a
      self.hi = b
      self.clamp()
      true
    }
    None => false
  }
}

///|
/// The generic viewport part of an intent: gestures, pan, zoom, brush
/// commit, reset and back. Returns `true` when the view changed.
pub fn Viewport1D::apply(self : Viewport1D, intent : ChartIntent) -> Bool {
  match intent {
    GestureStart => {
      self.record()
      false
    }
    Pan(df) => {
      let before = self.range()
      self.pan(df)
      self.range() != before
    }
    Zoom(f, factor) => {
      let before = self.range()
      self.zoom_at(f, factor)
      self.range() != before
    }
    BrushEnd(f0, f1) => {
      self.set(self.at(f0), self.at(f1))
      true
    }
    Reset | Latest => {
      let changed = !self.is_full()
      self.reset()
      changed
    }
    Back => self.back()
    _ => false
  }
}
