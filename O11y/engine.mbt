///|
/// Pure chart viewport engine: follow/window, zoom & pan history, cursor,
/// series visibility, thresholds, and cached auto y-range.
///
/// Reduced to the state the MVP renderer needs. No rendering, no UI types,
/// no Signal: a component shell drives this engine from `@Reactive.Signal`
/// state and pointer gestures.

///|
fn[T] copy_all(src : Array[T]) -> Array[T] {
  let out : Array[T] = []
  for v in src {
    out.push(v)
  }
  out
}

///|
fn[T] copy_range_e(src : Array[T], lo : Int32, hi : Int32) -> Array[T] {
  let out : Array[T] = []
  let mut i = lo.max(0)
  let end = hi.min(src.length())
  while i < end {
    out.push(src[i])
    i = i + 1
  }
  out
}

///|
#derive(Eq, Debug)
pub(all) struct Threshold {
  value : Double
  label : String
  dash : Bool
}

///|
#derive(Eq, Debug)
pub(all) struct Annotation {
  time : Double
  label : String
}

///|
#derive(Eq, Debug)
pub(all) struct SeriesMeta {
  label : String
  show : Bool
  span_gaps : Bool
}

///|
/// How series are drawn: lines only, or lines over a fading area wash.
#derive(Eq, Debug)
pub(all) enum ChartMark {
  Line
  Area
}

///|
pub struct ChartEngine {
  priv mut store : TimeSeriesStore?
  priv cols : Array[SeriesMeta]
  // Viewport in epoch ms. When `follow` is true the viewport tracks the
  // data tail (optionally clipped to `window_ms`) on every `sync_follow`.
  priv mut vx0 : Double
  priv mut vx1 : Double
  priv mut follow : Bool
  priv window_ms : Double
  priv mut hist : Array[(Double, Double, Bool)]
  priv mut cursor_idx : Int32
  priv mut cursor_time : Double
  priv mut sel : (Double, Double)?
  priv mut width_px : Int32
  // y-range cache, keyed by (store version, viewport, visibility signature).
  priv mut yc_ver : Int32
  priv mut yc_len : Int32
  priv mut yc_x0 : Double
  priv mut yc_x1 : Double
  priv mut yc_sig : Int32
  priv mut yc_lo : Double
  priv mut yc_hi : Double
  priv mut yc_valid : Bool
  priv mut soft_min : Double?
  priv mut soft_max : Double?
  priv thresholds : Array[Threshold]
  priv mut unit : String
  priv annotations : Array[Annotation]
  priv mut mark : ChartMark
  priv mut focus : Int32
  // Motion: y-domain and focus-dim transitions run on the clock that
  // `advance` sets; without a clock every change lands instantly.
  priv mut motion : @curve.Curve
  priv mut clock : Double?
  priv mut ya_from : (Double, Double)
  priv mut ya_to : (Double, Double)
  priv mut ya_start : Double
  priv mut ya_active : Bool
  priv mut ya_init : Bool
  priv mut focus_shown : Int32
  priv mut focus_from : Double
  priv mut focus_to : Double
  priv mut focus_start : Double
  // Last data-layer batch and what it was built from.
  priv mut plot_sig : String
  priv mut plot_theme : ChartTheme?
  priv mut plot_bytes : Bytes
  // What the last plot was drawn from besides its data, its shape (see
  // `emit_plot`), the window's first sample and the last sample drawn.
  priv mut plot_still : String
  priv mut plot_shape : String
  priv mut plot_head : (Int32, Double)?
  priv mut plot_last : Double
  priv mut plot_damage : @UiCanvas.CanvasDamage
  priv input : Interaction
}

///|
pub fn ChartEngine::new(
  labels : Array[String],
  interaction~ : InteractionConfig = InteractionConfig::default(),
  window_ms~ : Double = 0.0,
  thresholds~ : Array[Threshold] = [],
  unit~ : String = "short",
  annotations~ : Array[Annotation] = [],
  mark~ : ChartMark = Line,
  motion~ : @curve.Curve = @curve.Curve::relaxed(),
) -> ChartEngine {
  let cols : Array[SeriesMeta] = []
  for label in labels {
    cols.push({ label, show: true, span_gaps: false, })
  }
  {
    store: None,
    cols,
    vx0: 0.0,
    vx1: 1.0,
    follow: true,
    window_ms: if window_ms < 0.0 {
      0.0
    } else {
      window_ms
    },
    hist: [],
    cursor_idx: -1,
    cursor_time: 0.0,
    sel: None,
    width_px: 640,
    yc_ver: -1,
    yc_len: -1,
    yc_x0: 0.0,
    yc_x1: 0.0,
    yc_sig: -1,
    yc_lo: 0.0,
    yc_hi: 1.0,
    yc_valid: false,
    soft_min: None,
    soft_max: None,
    thresholds,
    unit,
    annotations,
    mark,
    focus: -1,
    motion,
    clock: None,
    ya_from: (0.0, 1.0),
    ya_to: (0.0, 1.0),
    ya_start: 0.0,
    ya_active: false,
    focus_shown: -1,
    focus_from: 0.0,
    focus_to: 0.0,
    focus_start: 0.0,
    plot_sig: "",
    plot_theme: None,
    plot_bytes: b"",
    plot_still: "",
    plot_shape: "",
    plot_head: None,
    plot_last: 0.0,
    plot_damage: @UiCanvas.CanvasDamage::full(0L),
    input: Interaction::new(config=interaction),
    ya_init: false,
  }
}

///|
pub fn ChartEngine::mark(self : ChartEngine) -> ChartMark {
  self.mark
}

///|
pub fn ChartEngine::set_mark(self : ChartEngine, mark : ChartMark) -> Unit {
  self.mark = mark
}

///|
/// The focused series (others draw dimmed), if any.
pub fn ChartEngine::focus(self : ChartEngine) -> Int32? {
  if self.focus >= 0 && self.focus < self.cols.length() {
    Some(self.focus)
  } else {
    None
  }
}

///|
pub fn ChartEngine::set_focus(self : ChartEngine, series : Int32?) -> Unit {
  let next = match series {
    Some(i) => i
    None => -1
  }
  if next == self.focus {
    return
  }
  self.focus = next
  let level = self.focus_level()
  if next >= 0 {
    self.focus_shown = next
  }
  match self.clock {
    Some(now) => {
      self.focus_from = level
      self.focus_to = if next >= 0 { 1.0 } else { 0.0 }
      self.focus_start = now
    }
    None => {
      self.focus_from = if next >= 0 { 1.0 } else { 0.0 }
      self.focus_to = self.focus_from
    }
  }
}

///|
/// Transition curve for y-domain and focus changes.
pub fn ChartEngine::set_motion(
  self : ChartEngine,
  curve : @curve.Curve,
) -> Unit {
  self.motion = curve
}

///|
fn ChartEngine::progress(self : ChartEngine, start : Double) -> Double {
  match self.clock {
    Some(now) => self.motion.progress((now - start) / 1000.0)
    None => 1.0
  }
}

///|
/// How far the focus dim has come in (0: no series dimmed, 1: fully).
fn ChartEngine::focus_level(self : ChartEngine) -> Double {
  let p = self.progress(self.focus_start)
  self.focus_from + (self.focus_to - self.focus_from) * p
}

///|
/// Draw opacity of series `s` under the (animated) focus dim.
pub fn ChartEngine::series_opacity(self : ChartEngine, s : Int32) -> Double {
  if s == self.focus_shown {
    return 1.0
  }
  1.0 - (1.0 - DIMMED_OPACITY) * self.focus_level().max(0.0).min(1.0)
}

///|
/// Move the motion clock to `now_ms` (a monotonic host clock). Returns
/// `true` while a transition is still running, so hosts know to keep
/// requesting frames; a host that never calls this gets instant changes.
pub fn ChartEngine::advance(self : ChartEngine, now_ms : Double) -> Bool {
  self.clock = Some(now_ms)
  // Retarget the y-domain if the data moved it.
  ignore(self.y_range())
  self.is_animating()
}

///|
/// Whether a y-domain or focus transition is in flight at the clock.
pub fn ChartEngine::is_animating(self : ChartEngine) -> Bool {
  match self.clock {
    None => false
    Some(now) => {
      let total = self.motion.total() * 1000.0
      (self.ya_active && now - self.ya_start < total) ||
      (self.focus_from != self.focus_to && now - self.focus_start < total)
    }
  }
}

///|
pub fn ChartEngine::attach(self : ChartEngine, store : TimeSeriesStore) -> Unit {
  self.store = Some(store)
  self.yc_valid = false
  self.sync_follow()
}

///|
pub fn ChartEngine::store(self : ChartEngine) -> TimeSeriesStore? {
  self.store
}

///|
pub fn ChartEngine::series(self : ChartEngine) -> Array[SeriesMeta] {
  copy_all(self.cols)
}

///|
pub fn ChartEngine::thresholds(self : ChartEngine) -> Array[Threshold] {
  copy_all(self.thresholds)
}

///|
pub fn ChartEngine::unit(self : ChartEngine) -> String {
  self.unit
}

///|
pub fn ChartEngine::set_unit(self : ChartEngine, unit : String) -> Unit {
  self.unit = unit
}

///|
pub fn ChartEngine::annotations(self : ChartEngine) -> Array[Annotation] {
  copy_all(self.annotations)
}

///|
pub fn ChartEngine::set_width_px(self : ChartEngine, w : Int32) -> Unit {
  self.width_px = if w < 1 { 1 } else { w }
}

///|
pub fn ChartEngine::width_px(self : ChartEngine) -> Int32 {
  self.width_px
}

///|
pub fn ChartEngine::set_soft_bounds(
  self : ChartEngine,
  min~ : Double?,
  max~ : Double?,
) -> Unit {
  self.soft_min = min
  self.soft_max = max
  self.yc_valid = false
}

///|
fn ChartEngine::engine_data_range(self : ChartEngine) -> (Double, Double)? {
  match self.store {
    Some(st) if st.length() > 0 => Some((st.x(0), st.x(st.length() - 1)))
    _ => None
  }
}

///|
/// Recompute the followed viewport from the data tail. No-op when not
/// following. Call before every frame in live mode.
pub fn ChartEngine::sync_follow(self : ChartEngine) -> Unit {
  if !self.follow {
    return
  }
  match self.engine_data_range() {
    Some((d0, d1)) =>
      if self.window_ms > 0.0 {
        self.vx0 = (d1 - self.window_ms).max(d0 - 500.0)
        self.vx1 = d1.max(d0 + 1.0)
        if self.vx1 - self.vx0 < 1.0 {
          self.vx1 = self.vx0 + 1.0
        }
        // A full window steps by whole plot pixels: between steps the
        // picture only grows at its right end (pixel columns, M4 buckets and
        // grid stay put), so each frame repaints just that end.
        if self.vx0 > d0 - 500.0 && self.width_px > 0 {
          let q = self.window_ms / self.width_px.to_double()
          self.vx1 = (d1 / q).ceil() * q
          self.vx0 = self.vx1 - self.window_ms
        }
      } else if d1 - d0 < 1.0 {
        self.vx0 = d0 - 500.0
        self.vx1 = d1 + 500.0
      } else {
        self.vx0 = d0
        self.vx1 = d1
      }
    None => {
      // No data yet: keep a unit viewport; follow will snap on attach/append
      // via the next sync_follow after data arrives.
      self.vx0 = 0.0
      self.vx1 = 1.0
    }
  }
}

///|
pub fn ChartEngine::viewport(self : ChartEngine) -> (Double, Double) {
  (self.vx0, self.vx1)
}

///|
pub fn ChartEngine::following(self : ChartEngine) -> Bool {
  self.follow
}

///|
fn ChartEngine::engine_push_hist(self : ChartEngine) -> Unit {
  self.hist.push((self.vx0, self.vx1, self.follow))
  if self.hist.length() > 64 {
    // Drop oldest (bounded history).
    self.hist = copy_range_e(self.hist, 1, self.hist.length())
  }
}

///|
pub fn ChartEngine::set_range(
  self : ChartEngine,
  x0 : Double,
  x1 : Double,
) -> Unit {
  if x1 <= x0 {
    return
  }
  self.engine_push_hist()
  self.vx0 = x0
  self.vx1 = x1
  self.follow = false
  self.yc_valid = false
}

///|
/// Zoom around the focus fraction `frac` of the current viewport by
/// `factor` (>1 zooms in). Unfollows, like a user wheel/pinch gesture.
pub fn ChartEngine::zoom_at(
  self : ChartEngine,
  frac : Double,
  factor : Double,
  record~ : Bool = true,
) -> Unit {
  self.sync_follow()
  if factor <= 0.0 {
    return
  }
  let span = (self.vx1 - self.vx0).max(1.0)
  let f = frac.max(0.0).min(1.0)
  let focus = self.vx0 + f * span
  let new_span = (span / factor).max(1.0)
  if record {
    self.engine_push_hist()
  }
  self.vx0 = focus - f * new_span
  self.vx1 = self.vx0 + new_span
  self.follow = false
  self.clamp_view()
  self.yc_valid = false
}

///|
/// Keep the viewport over the data: no wider than the data, never past
/// either end. Reaching the live tail resumes following.
fn ChartEngine::clamp_view(self : ChartEngine) -> Unit {
  guard self.engine_data_range() is Some((d0, d1)) else { return }
  let data_span = (d1 - d0).max(1.0)
  let span = (self.vx1 - self.vx0).max(1.0).min(data_span)
  let mut x0 = self.vx0.max(d0)
  if x0 + span >= d1 {
    x0 = d1 - span
    self.follow = if self.window_ms > 0.0 {
      span >= self.window_ms - 1.0
    } else {
      span >= data_span - 1.0
    }
  }
  self.vx0 = x0
  self.vx1 = x0 + span
}

///|
/// Pan by `df` viewport fractions (positive moves the view forward in time).
pub fn ChartEngine::pan_by(
  self : ChartEngine,
  df : Double,
  record~ : Bool = true,
) -> Unit {
  self.sync_follow()
  let span = self.vx1 - self.vx0
  let shift = df * span
  if record {
    self.engine_push_hist()
  }
  self.vx0 = self.vx0 + shift
  self.vx1 = self.vx1 + shift
  self.follow = false
  self.clamp_view()
  self.yc_valid = false
}

///|
/// Move the cursor by `n` samples (keyboard stepping); starts at the
/// newest visible sample.
pub fn ChartEngine::step_cursor(self : ChartEngine, n : Int32) -> Unit {
  guard self.store is Some(st) else { return }
  if st.length() == 0 {
    return
  }
  let base = if self.cursor_idx >= 0 {
    self.cursor_idx
  } else {
    st.nearest(self.vx1)
  }
  let i = (base + n).max(0).min(st.length() - 1)
  let t = st.x(i)
  if t < self.vx0 || t > self.vx1 {
    // Keep the stepped sample in view.
    let span = self.vx1 - self.vx0
    let x0 = if t < self.vx0 { t - span * 0.1 } else { t - span * 0.9 }
    self.vx0 = x0
    self.vx1 = x0 + span
    self.follow = false
    self.clamp_view()
    self.yc_valid = false
  }
  self.cursor_idx = i
  self.cursor_time = t
}

///|
/// Pointer, gesture and keyboard intents (see `Interaction`): hover moves
/// the cursor, pans / zooms move the viewport (one undo step per gesture),
/// a brush shows a selection and zooms to it on release.
pub impl ChartTarget for ChartEngine with fn apply(self, intent) {
  // A followed viewport is only materialized per frame; settle it first so
  // fractions map onto what is on screen.
  self.sync_follow()
  match intent {
    Hover(_, _, f) =>
      if f >= 0.0 && f <= 1.0 {
        let before = self.cursor_idx
        self.move_cursor_to_frac(f)
        before != self.cursor_idx || before < 0
      } else {
        let had = self.cursor_idx >= 0
        self.clear_cursor()
        had
      }
    Leave => {
      let had = self.cursor_idx >= 0
      self.clear_cursor()
      had
    }
    GestureStart => {
      self.engine_push_hist()
      false
    }
    Pan(df) => {
      self.pan_by(df, record=false)
      true
    }
    Zoom(f, factor) => {
      self.zoom_at(f, factor, record=false)
      true
    }
    Brush(f0, f1) => {
      self.begin_selection(f0)
      self.end_selection(f1)
      true
    }
    BrushEnd(f0, f1) => {
      let span = self.vx1 - self.vx0
      let a = self.vx0 + f0 * span
      let b = self.vx0 + f1 * span
      self.sel = None
      self.set_range(a, b)
      self.clamp_view()
      true
    }
    BrushCancel => {
      let had = self.sel is Some(_)
      self.sel = None
      had
    }
    Step(n) => {
      self.step_cursor(n)
      true
    }
    Reset | Latest => {
      self.reset()
      true
    }
    Back => self.back()
    Scroll(_) | Click(_, _, _, _) | Focus(_) => false
  }
}

///|
pub fn ChartEngine::reset(self : ChartEngine) -> Unit {
  self.hist = []
  self.follow = true
  self.sel = None
  self.sync_follow()
  self.yc_valid = false
}

///|
/// Pop one zoom-history level. Returns false when history is empty.
pub fn ChartEngine::back(self : ChartEngine) -> Bool {
  if self.hist.length() == 0 {
    return false
  }
  let (hx0, hx1, hfollow) = self.hist[self.hist.length() - 1]
  self.hist = copy_range_e(self.hist, 0, self.hist.length() - 1)
  self.vx0 = hx0
  self.vx1 = hx1
  self.follow = hfollow
  self.yc_valid = false
  true
}

///|
pub fn ChartEngine::can_back(self : ChartEngine) -> Bool {
  self.hist.length() > 0
}

///|
fn ChartEngine::engine_show_sig(self : ChartEngine) -> Int32 {
  let mut sig = 0
  let mut i = 0
  while i < self.cols.length() {
    if self.cols[i].show {
      sig = sig * 2 + 1
    } else {
      sig = sig * 2
    }
    i = i + 1
  }
  sig
}

///|
/// Auto y-range over the visible window and shown series, honoring soft
/// bounds (kept inside the auto range). Cached per (version, viewport,
/// visibility) so live frames do not rescan unchanged data.

///|
/// Displayed y-domain: `target_y_range`, approached along the motion curve
/// when the engine has a clock (see `advance`).
pub fn ChartEngine::y_range(self : ChartEngine) -> (Double, Double) {
  let target = self.target_y_range()
  guard self.clock is Some(now) else { return target }
  if !self.ya_init {
    // First frame on the clock: start where the data is.
    self.ya_init = true
    self.ya_from = target
    self.ya_to = target
    return target
  }
  let shown = self.shown_y_range()
  if target != self.ya_to {
    self.ya_from = shown
    self.ya_to = target
    self.ya_start = now
    self.ya_active = true
    return shown
  }
  shown
}

///|
fn ChartEngine::shown_y_range(self : ChartEngine) -> (Double, Double) {
  if !self.ya_active {
    return self.ya_to
  }
  let p = self.progress(self.ya_start)
  if p >= 1.0 {
    self.ya_active = false
    return self.ya_to
  }
  let (a0, a1) = self.ya_from
  let (b0, b1) = self.ya_to
  (a0 + (b0 - a0) * p, a1 + (b1 - a1) * p)
}

///|
/// The y-domain the visible data asks for (nice-rounded, with headroom).
pub fn ChartEngine::target_y_range(self : ChartEngine) -> (Double, Double) {
  let ver = match self.store {
    Some(st) => st.version()
    None => -1
  }
  let len = match self.store {
    Some(st) => st.length()
    None => 0
  }
  let sig = self.engine_show_sig()
  if self.yc_valid &&
    self.yc_ver == ver &&
    self.yc_len == len &&
    self.yc_x0 == self.vx0 &&
    self.yc_x1 == self.vx1 &&
    self.yc_sig == sig {
    return (self.yc_lo, self.yc_hi)
  }
  let mut lo = @double.infinity
  let mut hi = @double.neg_infinity
  match self.store {
    Some(st) => {
      let mut s = 0
      while s < self.cols.length() && s < st.series_count() {
        if self.cols[s].show {
          let (slo, shi) = st.extent_range(s, self.vx0, self.vx1)
          if slo < lo {
            lo = slo
          }
          if shi > hi {
            hi = shi
          }
        }
        s = s + 1
      }
    }
    None => ()
  }
  if !(!lo.is_nan() && !lo.is_inf()) {
    lo = 0.0
    hi = 1.0
  }
  match self.soft_min {
    Some(m) if m > lo => lo = m
    _ => ()
  }
  match self.soft_max {
    Some(m) if m < hi => hi = m
    _ => ()
  }
  if hi <= lo {
    hi = lo + 1.0
  }
  // Small headroom so strokes are not clipped at the plot edge, then round
  // out to tick steps so the top gridline frames the data.
  let pad = (hi - lo) * 0.02
  lo = lo - pad
  hi = hi + pad
  match self.soft_min {
    Some(m) if m > lo => lo = m
    _ => ()
  }
  let nice = @chart.LinearScale::new(lo, hi).nice(5)
  lo = nice.lo
  hi = nice.hi
  match self.soft_min {
    Some(m) if m > lo => lo = m
    _ => ()
  }
  match self.soft_max {
    Some(m) if m < hi => hi = m
    _ => ()
  }
  if hi <= lo {
    hi = lo + 1.0
  }
  self.yc_ver = ver
  self.yc_len = len
  self.yc_x0 = self.vx0
  self.yc_x1 = self.vx1
  self.yc_sig = sig
  self.yc_lo = lo
  self.yc_hi = hi
  self.yc_valid = true
  (lo, hi)
}

///|
pub fn ChartEngine::toggle_series(self : ChartEngine, i : Int32) -> Unit {
  if i < 0 || i >= self.cols.length() {
    return
  }
  self.cols[i] = {
    label: self.cols[i].label,
    show: !self.cols[i].show,
    span_gaps: self.cols[i].span_gaps,
  }
  self.yc_valid = false
}

///|
/// Move the cursor to viewport fraction `frac`; snaps to the nearest sample.
pub fn ChartEngine::move_cursor_to_frac(
  self : ChartEngine,
  frac : Double,
) -> Unit {
  let f = frac.max(0.0).min(1.0)
  self.cursor_time = self.vx0 + f * (self.vx1 - self.vx0)
  match self.store {
    Some(st) => self.cursor_idx = st.nearest(self.cursor_time)
    None => self.cursor_idx = -1
  }
}

///|
pub fn ChartEngine::clear_cursor(self : ChartEngine) -> Unit {
  self.cursor_idx = -1
}

///|
pub fn ChartEngine::cursor_index(self : ChartEngine) -> Int32 {
  self.cursor_idx
}

///|
/// Per-series value at the cursor (`None` for hidden/missing samples).
pub fn ChartEngine::cursor_values(self : ChartEngine) -> Array[Double?] {
  let out : Array[Double?] = []
  match self.store {
    Some(st) if self.cursor_idx >= 0 && self.cursor_idx < st.length() => {
      let mut s = 0
      while s < self.cols.length() {
        if s < st.series_count() {
          let v = st.y(s, self.cursor_idx)
          if v.is_nan() || v.is_inf() {
            out.push(None)
          } else {
            out.push(Some(v))
          }
        } else {
          out.push(None)
        }
        s = s + 1
      }
    }
    _ => {
      let mut s = 0
      while s < self.cols.length() {
        out.push(None)
        s = s + 1
      }
    }
  }
  out
}

///|
/// Cursor viewport fraction, for overlay rendering.
pub fn ChartEngine::cursor_frac(self : ChartEngine) -> Double? {
  if self.cursor_idx < 0 {
    return None
  }
  match self.store {
    Some(st) if self.cursor_idx < st.length() => {
      let span = self.vx1 - self.vx0
      if span <= 0.0 {
        None
      } else {
        Some((st.x(self.cursor_idx) - self.vx0) / span)
      }
    }
    _ => None
  }
}

///|
pub fn ChartEngine::begin_selection(self : ChartEngine, frac : Double) -> Unit {
  let f = frac.max(0.0).min(1.0)
  let t = self.vx0 + f * (self.vx1 - self.vx0)
  self.sel = Some((t, t))
}

///|
pub fn ChartEngine::end_selection(self : ChartEngine, frac : Double) -> Unit {
  let f = frac.max(0.0).min(1.0)
  let t = self.vx0 + f * (self.vx1 - self.vx0)
  match self.sel {
    Some((a, _)) => self.sel = Some((a.min(t), a.max(t)))
    None => self.sel = Some((t, t))
  }
}

///|
/// Selection as viewport fractions `(fx0, fx1)`, `fx0 < fx1`, if non-empty.
pub fn ChartEngine::selection_fracs(self : ChartEngine) -> (Double, Double)? {
  match self.sel {
    Some((a, b)) if b > a => {
      let span = self.vx1 - self.vx0
      if span <= 0.0 {
        None
      } else {
        Some(((a - self.vx0) / span, (b - self.vx0) / span))
      }
    }
    _ => None
  }
}

///|
pub fn ChartEngine::clear_selection(self : ChartEngine) -> Unit {
  self.sel = None
}

///|
/// HDB1 bytes of the data layer for `rect` and `theme`, rebuilt only when
/// something it depends on changed (data, viewport, displayed y-domain,
/// visibility, focus dim, mark, size or theme). Pointer moves therefore
/// never re-render the plot. `plot_damage` names the result for the canvas.
pub fn ChartEngine::plot_batch(
  self : ChartEngine,
  rect : @chart.PlotRect,
  theme : ChartTheme,
) -> Bytes {
  let (y0, y1) = self.y_range()
  // Keyed on the samples the window draws, not the store version: data
  // streaming in beyond a panned / zoomed view does not re-render it.
  let (ver, wsig) = match self.store {
    Some(st) => {
      let (g, n, a, b) = st.window_sig(self.vx0, self.vx1)
      ("\{g}:\{n}:\{a}:\{b}", Some((g, n, a, b)))
    }
    None => ("-", None)
  }
  let mut opac = ""
  for s in 0..<self.cols.length() {
    opac = opac + "\{self.series_opacity(s)},"
  }
  // Everything but the data: equal between two frames whose only change is
  // samples appended at the tail (a followed view between two steps of its
  // pixel grid).
  let dense = match wsig {
    Some((_, n, _, _)) => n > self.width_px * 2
    None => false
  }
  let still = "\{self.vx0}|\{self.vx1}|\{y0}|\{y1}|\{self.engine_show_sig()}|\{opac}|\{self.mark == Area}|\{self.width_px}|\{rect.x},\{rect.y},\{rect.w},\{rect.h}|\{self.annotations.length()}|\{dense}"
  let sig = "\{ver}|\{still}"
  let same_theme = match self.plot_theme {
    Some(t) => t == theme
    None => false
  }
  if sig != self.plot_sig || !same_theme || self.plot_bytes.length() == 0 {
    let shape = self.plot_shape
    let had = self.plot_bytes.length() > 0 && same_theme
    self.plot_bytes = render_plot(self, rect, theme~).to_bytes()
    self.plot_sig = sig
    self.plot_theme = Some(theme)
    let frame = next_plot_frame()
    let tail = match (self.store, wsig) {
      (Some(st), Some((g, _, a, _))) if had &&
        still == self.plot_still &&
        shape == self.plot_shape &&
        Some((g, a)) == self.plot_head => plot_tail_damage(self, st, rect)
      _ => None
    }
    self.plot_damage = match (tail, self.plot_damage) {
      (Some((x, y, w, h)), prev) =>
        @UiCanvas.CanvasDamage::partial(frame, prev.frame, x, y, w, h)
      (None, _) => @UiCanvas.CanvasDamage::full(frame)
    }
    self.plot_still = still
    self.plot_head = match wsig {
      Some((g, _, a, _)) => Some((g, a))
      None => None
    }
    self.plot_last = match wsig {
      Some((_, _, _, b)) => b
      None => 0.0
    }
  }
  self.plot_bytes
}

///|
fn ChartEngine::set_plot_shape(self : ChartEngine, shape : String) -> Unit {
  self.plot_shape = shape
}

///|
/// Names the current `plot_batch` for the canvas (`@UiCanvas.CANVAS_DAMAGE_PROP`):
/// when the only change since the previous batch is data appended at the
/// tail, the rect it repaints at the plot's right end.
pub fn ChartEngine::plot_damage(self : ChartEngine) -> @UiCanvas.CanvasDamage {
  self.plot_damage
}

///|
/// Process-wide plot frame counter (frame ids must not repeat across views).
let plot_frames : Ref[Int64] = { val: 0L, }

///|
fn next_plot_frame() -> Int64 {
  plot_frames.val = plot_frames.val + 1L
  plot_frames.val
}

///|
/// Canvas rect (points) a frame with samples appended after the previous
/// tail redraws: from two samples before that tail (curves bend through
/// their neighbours) to the plot's right edge, widened by a stroke and the
/// pixel-column interpolation. `None` when that is most of the plot.
fn plot_tail_damage(
  engine : ChartEngine,
  st : TimeSeriesStore,
  rect : @chart.PlotRect,
) -> (Double, Double, Double, Double)? {
  let span = engine.vx1 - engine.vx0
  if span <= 0.0 || st.length() == 0 {
    return None
  }
  let i = (st.lower_bound(engine.plot_last) - 2).max(0).min(st.length() - 1)
  let xa = rect.x + (st.x(i) - engine.vx0) / span * rect.w
  let x = (xa - SERIES_STROKE_WIDTH - 3.0).max(rect.x - 2.0)
  let right = rect.x + rect.w + 2.0
  if right - x > rect.w * 0.5 {
    return None
  }
  Some((x, rect.y - 2.0, right - x, rect.h + 4.0))
}

///|
/// The chart's gesture recognizer (one per chart; linked charts apply its
/// intents to each other with `apply_intents`).
pub fn ChartEngine::interaction(self : ChartEngine) -> Interaction {
  self.input
}

///|
/// Handle one input event over the plot rect `rect`; `true` when the
/// chart changed and needs a redraw.
pub fn ChartEngine::handle_input(
  self : ChartEngine,
  ev : @UiHostCore.InputEvent,
  rect : @chart.PlotRect,
) -> Bool {
  apply_intents([self], self.input.handle(ev, rect))
}
