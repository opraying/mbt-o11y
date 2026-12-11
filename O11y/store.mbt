///|
/// Columnar time-series store with an 8-ary min/max pyramid and M4 tracing.
///
/// Stored as MoonBit `Array[Double]` columns, producing normalized-fraction point
/// streams that feed `@UiKitChart.emit_line_ops` (HDB1). Frame cost follows
/// the plot width, not the sample count: a full view of millions of samples
/// traces from pyramid blocks, and one-sample spikes are never lost (M4:
/// first/min/max/last per pixel column, emitted in temporal order).
/// Pure `native+js`, zero FFI, zero host imports.

///|
const PYR_FAN_BITS : Int32 = 3

///|
const PYR_FAN : Int32 = 8

///|
const PYR_MAX_LEVELS : Int32 = 10

///|
fn pyr_block_size(level : Int32) -> Int32 {
  1 << (PYR_FAN_BITS * (level + 1))
}

///|
fn is_finite_num(v : Double) -> Bool {
  !v.is_nan() && !v.is_inf()
}

///|
fn[T] copy_range(src : Array[T], lo : Int32, hi : Int32) -> Array[T] {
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
/// Columnar store: one `xs` column (epoch ms, non-decreasing) plus one `ys`
/// column per series. `NaN` marks a missing sample. `version` bumps on every
/// mutation so engines/components can cache derived state (y ranges, traces).
pub struct TimeSeriesStore {
  priv mut xs : Array[Double]
  priv ys : Array[Array[Double]]
  // Pyramid per series per level: [series][level][block]. Level 0 blocks of 8.
  priv mut mins : Array[Array[Array[Double]]]
  priv mut maxs : Array[Array[Array[Double]]]
  priv mut mini : Array[Array[Array[Int32]]]
  priv mut maxi : Array[Array[Array[Int32]]]
  priv mut levels : Int32
  priv max_points : Int32
  priv mut ver : Int32
}

///|
pub fn TimeSeriesStore::new(
  series~ : Int32 = 1,
  max_points~ : Int32 = 0,
) -> TimeSeriesStore {
  let sc = if series < 1 { 1 } else { series }
  let ys : Array[Array[Double]] = []
  let mut s = 0
  while s < sc {
    ys.push([])
    s = s + 1
  }
  {
    xs: [],
    ys,
    mins: [],
    maxs: [],
    mini: [],
    maxi: [],
    levels: 0,
    max_points: if max_points < 1 {
      0
    } else {
      max_points
    },
    ver: 0,
  }
}

///|
pub fn TimeSeriesStore::series_count(self : TimeSeriesStore) -> Int32 {
  self.ys.length()
}

///|
pub fn TimeSeriesStore::length(self : TimeSeriesStore) -> Int32 {
  self.xs.length()
}

///|
pub fn TimeSeriesStore::version(self : TimeSeriesStore) -> Int32 {
  self.ver
}

///|
pub fn TimeSeriesStore::x(self : TimeSeriesStore, i : Int32) -> Double {
  self.xs[i]
}

///|
pub fn TimeSeriesStore::y(
  self : TimeSeriesStore,
  s : Int32,
  i : Int32,
) -> Double {
  self.ys[s][i]
}

///|
fn TimeSeriesStore::store_rebuild_pyramid(self : TimeSeriesStore) -> Unit {
  let n = self.xs.length()
  let sc = self.ys.length()
  let mut levels = 0
  let mut covered = PYR_FAN
  while covered < n && levels < PYR_MAX_LEVELS {
    levels = levels + 1
    covered = covered * PYR_FAN
  }
  if n > 0 && levels == 0 && PYR_MAX_LEVELS > 0 {
    levels = 1
  }
  self.levels = levels
  self.mins = []
  self.maxs = []
  self.mini = []
  self.maxi = []
  let mut s = 0
  while s < sc {
    let smins : Array[Array[Double]] = []
    let smaxs : Array[Array[Double]] = []
    let smini : Array[Array[Int32]] = []
    let smaxi : Array[Array[Int32]] = []
    let col = self.ys[s]
    let mut lv = 0
    while lv < levels {
      let bs = pyr_block_size(lv)
      let nb = (n + bs - 1) / bs
      let bmins : Array[Double] = []
      let bmaxs : Array[Double] = []
      let bmini : Array[Int32] = []
      let bmaxi : Array[Int32] = []
      let mut b = 0
      while b < nb {
        let mut mn = @double.infinity
        let mut mx = @double.neg_infinity
        let mut mni = -1
        let mut mxi = -1
        if lv == 0 {
          let lo = b * bs
          let hi = (lo + bs).min(n)
          let mut i = lo
          while i < hi {
            let v = col[i]
            if is_finite_num(v) {
              if v < mn {
                mn = v
                mni = i
              }
              if v > mx {
                mx = v
                mxi = i
              }
            }
            i = i + 1
          }
        } else {
          let mut k = 0
          while k < PYR_FAN {
            let pb = b * PYR_FAN + k
            if pb < smins[lv - 1].length() {
              let pmn = smins[lv - 1][pb]
              let pmx = smaxs[lv - 1][pb]
              if is_finite_num(pmn) && pmn < mn {
                mn = pmn
                mni = smini[lv - 1][pb]
              }
              if is_finite_num(pmx) && pmx > mx {
                mx = pmx
                mxi = smaxi[lv - 1][pb]
              }
            }
            k = k + 1
          }
        }
        bmins.push(mn)
        bmaxs.push(mx)
        bmini.push(mni)
        bmaxi.push(mxi)
        b = b + 1
      }
      smins.push(bmins)
      smaxs.push(bmaxs)
      smini.push(bmini)
      smaxi.push(bmaxi)
      lv = lv + 1
    }
    self.mins.push(smins)
    self.maxs.push(smaxs)
    self.mini.push(smini)
    self.maxi.push(smaxi)
    s = s + 1
  }
}

///|
fn TimeSeriesStore::store_pyr_extend(
  self : TimeSeriesStore,
  s : Int32,
  idx : Int32,
) -> Unit {
  // Grow pyramid coverage so block containing `idx` exists at every level,
  // then recompute that block from its children (or raw level 0).
  let n = self.xs.length()
  let mut lv = 0
  while lv < self.levels {
    let bs = pyr_block_size(lv)
    let nb = (n + bs - 1) / bs
    while self.mins[s][lv].length() < nb {
      self.mins[s][lv].push(@double.infinity)
      self.maxs[s][lv].push(@double.neg_infinity)
      self.mini[s][lv].push(-1)
      self.maxi[s][lv].push(-1)
    }
    let b = idx / bs
    let mut mn = @double.infinity
    let mut mx = @double.neg_infinity
    let mut mni = -1
    let mut mxi = -1
    if lv == 0 {
      let lo = b * bs
      let hi = (lo + bs).min(n)
      let mut i = lo
      while i < hi {
        let v = self.ys[s][i]
        if is_finite_num(v) {
          if v < mn {
            mn = v
            mni = i
          }
          if v > mx {
            mx = v
            mxi = i
          }
        }
        i = i + 1
      }
    } else {
      let mut k = 0
      while k < PYR_FAN {
        let pb = b * PYR_FAN + k
        if pb < self.mins[s][lv - 1].length() {
          let pmn = self.mins[s][lv - 1][pb]
          let pmx = self.maxs[s][lv - 1][pb]
          if is_finite_num(pmn) && pmn < mn {
            mn = pmn
            mni = self.mini[s][lv - 1][pb]
          }
          if is_finite_num(pmx) && pmx > mx {
            mx = pmx
            mxi = self.maxi[s][lv - 1][pb]
          }
        }
        k = k + 1
      }
    }
    self.mins[s][lv][b] = mn
    self.maxs[s][lv][b] = mx
    self.mini[s][lv][b] = mni
    self.maxi[s][lv][b] = mxi
    lv = lv + 1
  }
}

///|
fn TimeSeriesStore::store_ensure_levels(self : TimeSeriesStore) -> Unit {
  let n = self.xs.length()
  let mut need = 0
  let mut covered = PYR_FAN
  while covered < n && need < PYR_MAX_LEVELS {
    need = need + 1
    covered = covered * PYR_FAN
  }
  if n > 0 && need == 0 {
    need = 1
  }
  if need > self.levels {
    self.store_rebuild_pyramid()
  }
}

///|
fn TimeSeriesStore::store_trim(self : TimeSeriesStore) -> Unit {
  if self.max_points <= 0 {
    return
  }
  let n = self.xs.length()
  if n <= self.max_points {
    return
  }
  // Batched drop of the oldest samples, then rebuild (MVP simplification;
  // amortized by the batch).
  let drop = n - self.max_points
  self.xs = copy_range(self.xs, drop, n)
  let mut s = 0
  while s < self.ys.length() {
    self.ys[s] = copy_range(self.ys[s], drop, n)
    s = s + 1
  }
  self.store_rebuild_pyramid()
}

///|
/// Replace all data. `ys` is columnar: one array per series (shorter columns
/// are NaN-padded, extra series columns are ignored).
pub fn TimeSeriesStore::set_data(
  self : TimeSeriesStore,
  xs : Array[Double],
  ys : Array[Array[Double]],
) -> Unit {
  let mut src_xs = xs
  let mut src_ys = ys
  if self.max_points > 0 && xs.length() > self.max_points {
    let skip = xs.length() - self.max_points
    src_xs = copy_range(xs, skip, xs.length())
    src_ys = []
    for col in ys {
      if col.length() > skip {
        src_ys.push(copy_range(col, skip, col.length()))
      } else {
        src_ys.push([])
      }
    }
  }
  self.xs = copy_range(src_xs, 0, src_xs.length())
  let mut s = 0
  while s < self.ys.length() {
    let col : Array[Double] = if s < src_ys.length() {
      copy_range(src_ys[s], 0, src_ys[s].length())
    } else {
      []
    }
    while col.length() < self.xs.length() {
      col.push(0.0 / 0.0)
    }
    self.ys[s] = col
    s = s + 1
  }
  self.store_rebuild_pyramid()
  self.ver = self.ver + 1
}

///|
/// Append one sample. `values` shorter than the series count is NaN-padded.
/// Times must be non-decreasing (a decreasing time is clamped to the last).
pub fn TimeSeriesStore::append(
  self : TimeSeriesStore,
  t : Double,
  values : Array[Double],
) -> Unit {
  let n = self.xs.length()
  let tt = if n > 0 && t < self.xs[n - 1] { self.xs[n - 1] } else { t }
  self.xs.push(tt)
  let mut s = 0
  while s < self.ys.length() {
    let v = if s < values.length() { values[s] } else { 0.0 / 0.0 }
    self.ys[s].push(v)
    s = s + 1
  }
  self.store_ensure_levels()
  let idx = self.xs.length() - 1
  s = 0
  while s < self.ys.length() {
    self.store_pyr_extend(s, idx)
    s = s + 1
  }
  self.store_trim()
  self.ver = self.ver + 1
}

///|
/// Append a batch: `xs` times plus columnar `ys` (one array per series).
pub fn TimeSeriesStore::append_batch(
  self : TimeSeriesStore,
  xs : Array[Double],
  ys : Array[Array[Double]],
) -> Unit {
  let mut i = 0
  while i < xs.length() {
    let col_vals : Array[Double] = []
    let mut s = 0
    while s < self.ys.length() {
      let v = if s < ys.length() && i < ys[s].length() {
        ys[s][i]
      } else {
        0.0 / 0.0
      }
      col_vals.push(v)
      s = s + 1
    }
    self.append(xs[i], col_vals)
    i = i + 1
  }
}

///|
pub fn TimeSeriesStore::clear(self : TimeSeriesStore) -> Unit {
  self.xs = []
  let mut s = 0
  while s < self.ys.length() {
    self.ys[s] = []
    s = s + 1
  }
  self.store_rebuild_pyramid()
  self.ver = self.ver + 1
}

///|
/// First index with `xs[i] >= t` (binary search over the time column).
pub fn TimeSeriesStore::lower_bound(
  self : TimeSeriesStore,
  t : Double,
) -> Int32 {
  let mut lo = 0
  let mut hi = self.xs.length()
  while lo < hi {
    let mid = (lo + hi) / 2
    if self.xs[mid] < t {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  lo
}

///|
/// First index with `xs[i] > t`.
pub fn TimeSeriesStore::upper_bound(
  self : TimeSeriesStore,
  t : Double,
) -> Int32 {
  let mut lo = 0
  let mut hi = self.xs.length()
  while lo < hi {
    let mid = (lo + hi) / 2
    if self.xs[mid] <= t {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  lo
}

///|
/// Index of the sample nearest `t`, or -1 when empty.
pub fn TimeSeriesStore::nearest(self : TimeSeriesStore, t : Double) -> Int32 {
  let n = self.xs.length()
  if n == 0 {
    return -1
  }
  let i = self.lower_bound(t)
  if i <= 0 {
    return 0
  }
  if i >= n {
    return n - 1
  }
  if t - self.xs[i - 1] <= self.xs[i] - t {
    i - 1
  } else {
    i
  }
}

///|
/// `(min, max, argmin, argmax)` over sample indices `[a, b)`, pyramid-assisted.
/// Returns `(inf, -inf, -1, -1)` when the range is empty or all-NaN.
pub fn TimeSeriesStore::range_minmax(
  self : TimeSeriesStore,
  s : Int32,
  a_in : Int32,
  b_in : Int32,
) -> (Double, Double, Int32, Int32) {
  let n = self.xs.length()
  let a = a_in.max(0)
  let b = b_in.min(n).max(a)
  let mut mn = @double.infinity
  let mut mx = @double.neg_infinity
  let mut mni = -1
  let mut mxi = -1
  if a >= b {
    return (mn, mx, mni, mxi)
  }
  // Pick the deepest level whose block fits the range; combine aligned
  // pyramid blocks in the middle and scan the two edges raw.
  let mut lv = self.levels - 1
  while lv > 0 && pyr_block_size(lv) > b - a {
    lv = lv - 1
  }
  let use_pyr = self.levels > 0 && b - a > 64 && pyr_block_size(lv) <= b - a
  // Mid section is covered by pyramid blocks only; edges [a, mid_lo) and
  // [mid_hi, b) are scanned raw. Default empty mid => full raw scan.
  let mut mid_lo = a
  let mut mid_hi = a
  if use_pyr {
    let bs = pyr_block_size(lv)
    mid_lo = (a + bs - 1) / bs * bs
    mid_hi = b / bs * bs
    if mid_lo < mid_hi {
      let mut blk = mid_lo / bs
      let blk_end = mid_hi / bs
      while blk < blk_end {
        let pmn = self.mins[s][lv][blk]
        let pmx = self.maxs[s][lv][blk]
        if is_finite_num(pmn) && pmn < mn {
          mn = pmn
          mni = self.mini[s][lv][blk]
        }
        if is_finite_num(pmx) && pmx > mx {
          mx = pmx
          mxi = self.maxi[s][lv][blk]
        }
        blk = blk + 1
      }
    }
  }
  let mut i = a
  while i < mid_lo {
    let v = self.ys[s][i]
    if is_finite_num(v) {
      if v < mn {
        mn = v
        mni = i
      }
      if v > mx {
        mx = v
        mxi = i
      }
    }
    i = i + 1
  }
  i = mid_hi
  while i < b {
    let v = self.ys[s][i]
    if is_finite_num(v) {
      if v < mn {
        mn = v
        mni = i
      }
      if v > mx {
        mx = v
        mxi = i
      }
    }
    i = i + 1
  }
  (mn, mx, mni, mxi)
}

///|
/// Visible y-extent of series `s` over time range `[x0, x1]`, ignoring NaN.
/// Falls back to `(0.0, 1.0)` when no finite sample is visible.
pub fn TimeSeriesStore::extent_range(
  self : TimeSeriesStore,
  s : Int32,
  x0 : Double,
  x1 : Double,
) -> (Double, Double) {
  let n = self.xs.length()
  if n == 0 || s < 0 || s >= self.ys.length() {
    return (0.0, 1.0)
  }
  let mut i0 = self.lower_bound(x0)
  let mut i1 = self.upper_bound(x1)
  if i0 == i1 && n > 0 {
    // Viewport sits between samples: include nearest neighbours.
    if i0 > 0 {
      i0 = i0 - 1
    }
    if i1 < n {
      i1 = i1 + 1
    }
    if i0 == i1 {
      i1 = i1 + 1
    }
  }
  let (mn, mx, _, _) = self.range_minmax(s, i0, i1)
  if !is_finite_num(mn) {
    (0.0, 1.0)
  } else {
    (mn, mx)
  }
}

///|
/// M4 trace of series `s` into normalized plot fractions: `fx` spans the
/// viewport `[x0, x1]`, `fy` spans `[y0, y1]` (0 = bottom, 1 = top, matching
/// `@UiKitChart.PlotRect`/`emit_line_ops`). Cost is O(width_px + edges):
/// dense ranges read min/max from the pyramid, sparse ranges pass through.
/// All-NaN pixel columns emit a single NaN separator so downstream emitters
/// break the polyline (gaps), unless `span_gaps` is true.
pub fn TimeSeriesStore::trace(
  self : TimeSeriesStore,
  s : Int32,
  x0 : Double,
  x1 : Double,
  y0 : Double,
  y1 : Double,
  width_px : Int32,
  span_gaps~ : Bool = false,
) -> (Array[Double], Array[Double]) {
  let out_x : Array[Double] = []
  let out_y : Array[Double] = []
  let n = self.xs.length()
  if n == 0 || s < 0 || s >= self.ys.length() || width_px <= 0 {
    return (out_x, out_y)
  }
  let span_x = x1 - x0
  let span_y = y1 - y0
  if span_x <= 0.0 || span_y <= 0.0 {
    return (out_x, out_y)
  }
  let nan = 0.0 / 0.0
  let fx_of = fn(i : Int32) -> Double { (self.xs[i] - x0) / span_x }
  let fy_of = fn(v : Double) -> Double { (v - y0) / span_y }
  let mut i0 = self.lower_bound(x0)
  if i0 > 0 {
    i0 = i0 - 1
  }
  let mut i1 = self.upper_bound(x1)
  if i1 < n {
    i1 = i1 + 1
  }
  i0 = i0.max(0)
  i1 = i1.min(n)
  if i0 >= i1 {
    return (out_x, out_y)
  }
  let emit_idx = fn(idx : Int32) -> Unit {
    let v = self.ys[s][idx]
    if is_finite_num(v) {
      out_x.push(fx_of(idx))
      out_y.push(fy_of(v))
    }
  }
  if i1 - i0 <= width_px * 2 {
    // Sparse: pass through (NaN preserved as gap separators).
    let mut i = i0
    while i < i1 {
      let v = self.ys[s][i]
      if is_finite_num(v) {
        out_x.push(fx_of(i))
        out_y.push(fy_of(v))
      } else if !span_gaps {
        out_x.push(fx_of(i))
        out_y.push(nan)
      }
      i = i + 1
    }
    return (out_x, out_y)
  }
  // Dense: one M4 step per pixel column. Walk columns left to right,
  // advancing a sample pointer so each column's index range is contiguous.
  let mut lo = i0
  let mut last_emitted_idx = -1
  let mut c = 0
  let mut prev_was_gap = false
  while c < width_px {
    let col_x0 = x0 + span_x * c.to_double() / width_px.to_double()
    let col_x1 = x0 + span_x * (c + 1).to_double() / width_px.to_double()
    let mut hi = self.lower_bound(col_x1)
    if hi < i1 {
      hi = hi.min(i1)
    }
    if c == width_px - 1 {
      hi = i1
    }
    // Include the sample straddling the left edge for continuity.
    let seg_lo = if c == 0 { lo } else { (lo - 1).max(i0) }
    if hi > seg_lo {
      let (_, _, mni, mxi) = self.range_minmax(s, seg_lo, hi)
      if mni < 0 {
        if !span_gaps && !prev_was_gap && out_x.length() > 0 {
          out_x.push((col_x0 - x0) / span_x)
          out_y.push(nan)
          prev_was_gap = true
        }
      } else {
        prev_was_gap = false
        // Temporal order: first, min, max, last (dedup by index).
        let cand : Array[Int32] = [seg_lo, mni, mxi, hi - 1]
        // Tiny insertion sort over at most 4 entries.
        let mut a = 1
        while a < cand.length() {
          let mut b = a
          while b > 0 && cand[b - 1] > cand[b] {
            let tmp = cand[b - 1]
            cand[b - 1] = cand[b]
            cand[b] = tmp
            b = b - 1
          }
          a = a + 1
        }
        let mut k = 0
        while k < cand.length() {
          let idx = cand[k]
          if idx >= seg_lo &&
            idx < hi &&
            idx != last_emitted_idx &&
            is_finite_num(self.ys[s][idx]) {
            emit_idx(idx)
            last_emitted_idx = idx
          }
          k = k + 1
        }
      }
    }
    lo = hi.max(lo)
    if hi >= i1 && c < width_px - 1 {
      // Remaining columns are beyond the data; still need trailing gap
      // handling only when span_gaps is false and data ended mid-view.
      // Break: nothing more to draw.
      break
    }
    c = c + 1
  }
  (out_x, out_y)
}
