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
}

///|
pub fn ChartEngine::new(
  labels : Array[String],
  window_ms~ : Double = 0.0,
  thresholds~ : Array[Threshold] = [],
  unit~ : String = "short",
  annotations~ : Array[Annotation] = [],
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
) -> Unit {
  if factor <= 0.0 {
    return
  }
  let span = (self.vx1 - self.vx0).max(1.0)
  let f = frac.max(0.0).min(1.0)
  let focus = self.vx0 + f * span
  let new_span = (span / factor).max(1.0)
  self.engine_push_hist()
  self.vx0 = focus - f * new_span
  self.vx1 = self.vx0 + new_span
  self.follow = false
  self.yc_valid = false
}

///|
/// Pan by `df` viewport fractions (positive moves the view forward in time).
pub fn ChartEngine::pan_by(self : ChartEngine, df : Double) -> Unit {
  let span = self.vx1 - self.vx0
  let shift = df * span
  self.engine_push_hist()
  self.vx0 = self.vx0 + shift
  self.vx1 = self.vx1 + shift
  self.follow = false
  self.yc_valid = false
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
pub fn ChartEngine::y_range(self : ChartEngine) -> (Double, Double) {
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
  // Small headroom so strokes are not clipped at the plot edge.
  let pad = (hi - lo) * 0.02
  lo = lo - pad
  hi = hi + pad
  match self.soft_min {
    Some(m) if m > lo => lo = m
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
