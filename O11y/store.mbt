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
  // NaN - NaN and inf - inf are NaN; every finite value gives 0.
  v - v == 0.0
}

///|
fn[T] copy_range(src : Array[T], lo : Int32, hi : Int32) -> Array[T] {
  let start = lo.max(0)
  let end = hi.min(src.length())
  let len = (end - start).max(0)
  let out : Array[T] = Array(capacity=len)
  let mut i = start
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
  /// Bumped when samples are replaced rather than appended (set_data, clear).
  priv mut gen : Int32
  /// Physical index of the oldest live sample: `max_points` trims advance
  /// it, and the dropped prefix is compacted away in batches, so appending
  /// at the cap stays O(levels) instead of copying every column.
  priv mut head : Int32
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
    gen: 0,
    head: 0,
  }
}

///|
pub fn TimeSeriesStore::series_count(self : TimeSeriesStore) -> Int32 {
  self.ys.length()
}

///|
pub fn TimeSeriesStore::length(self : TimeSeriesStore) -> Int32 {
  self.xs.length() - self.head
}

///|
pub fn TimeSeriesStore::version(self : TimeSeriesStore) -> Int32 {
  self.ver
}

///|
pub fn TimeSeriesStore::x(self : TimeSeriesStore, i : Int32) -> Double {
  self.xs[self.head + i]
}

///|
pub fn TimeSeriesStore::y(
  self : TimeSeriesStore,
  s : Int32,
  i : Int32,
) -> Double {
  self.ys[s][self.head + i]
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
  self.mins = Array(capacity=sc)
  self.maxs = Array(capacity=sc)
  self.mini = Array(capacity=sc)
  self.maxi = Array(capacity=sc)
  let mut s = 0
  while s < sc {
    let smins : Array[Array[Double]] = Array(capacity=levels)
    let smaxs : Array[Array[Double]] = Array(capacity=levels)
    let smini : Array[Array[Int32]] = Array(capacity=levels)
    let smaxi : Array[Array[Int32]] = Array(capacity=levels)
    let col = self.ys[s]
    let mut lv = 0
    while lv < levels {
      let bs = pyr_block_size(lv)
      let nb = (n + bs - 1) / bs
      let bmins : Array[Double] = Array(capacity=nb)
      let bmaxs : Array[Double] = Array(capacity=nb)
      let bmini : Array[Int32] = Array(capacity=nb)
      let bmaxi : Array[Int32] = Array(capacity=nb)
      if lv == 0 {
        let mut b = 0
        while b < nb {
          let mut mn = @double.infinity
          let mut mx = @double.neg_infinity
          let mut mni = -1
          let mut mxi = -1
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
          bmins.push(mn)
          bmaxs.push(mx)
          bmini.push(mni)
          bmaxi.push(mxi)
          b = b + 1
        }
      } else {
        let prev_mins = smins[lv - 1]
        let prev_maxs = smaxs[lv - 1]
        let prev_mini = smini[lv - 1]
        let prev_maxi = smaxi[lv - 1]
        let prev_len = prev_mins.length()
        let mut b = 0
        while b < nb {
          let mut mn = @double.infinity
          let mut mx = @double.neg_infinity
          let mut mni = -1
          let mut mxi = -1
          let pb0 = b * PYR_FAN
          let mut k = 0
          while k < PYR_FAN {
            let pb = pb0 + k
            if pb < prev_len {
              let pmn = prev_mins[pb]
              let pmx = prev_maxs[pb]
              if is_finite_num(pmn) && pmn < mn {
                mn = pmn
                mni = prev_mini[pb]
              }
              if is_finite_num(pmx) && pmx > mx {
                mx = pmx
                mxi = prev_maxi[pb]
              }
            }
            k = k + 1
          }
          bmins.push(mn)
          bmaxs.push(mx)
          bmini.push(mni)
          bmaxi.push(mxi)
          b = b + 1
        }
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
  if n - self.head <= self.max_points {
    return
  }
  // Drop logically; compact (copy + rebuild) once the dead prefix is a
  // quarter of the window, so the copy is amortized over many appends.
  self.head = n - self.max_points
  if self.head < self.max_points / 4 + 1024 {
    return
  }
  self.xs = copy_range(self.xs, self.head, n)
  let mut s = 0
  while s < self.ys.length() {
    self.ys[s] = copy_range(self.ys[s], self.head, n)
    s = s + 1
  }
  self.head = 0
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
  let sc = self.ys.length()
  // Release old arrays & pyramid first so large buffers don't double up peak RSS.
  self.xs = []
  self.mins = []
  self.maxs = []
  self.mini = []
  self.maxi = []
  self.levels = 0
  let mut clr_s = 0
  while clr_s < sc {
    self.ys[clr_s] = []
    clr_s = clr_s + 1
  }
  let raw_n = xs.length()
  let skip = if self.max_points > 0 && raw_n > self.max_points {
    raw_n - self.max_points
  } else {
    0
  }
  let n = raw_n - skip
  self.xs = copy_range(xs, skip, raw_n)
  let nan = 0.0 / 0.0
  let mut s = 0
  while s < sc {
    let col : Array[Double] = Array(capacity=n)
    if s < ys.length() {
      let src_col = ys[s]
      let src_end = src_col.length().min(raw_n)
      let mut i = skip
      while i < src_end {
        col.push(src_col[i])
        i = i + 1
      }
    }
    while col.length() < n {
      col.push(nan)
    }
    self.ys[s] = col
    s = s + 1
  }
  self.head = 0
  self.store_rebuild_pyramid()
  self.ver = self.ver + 1
  self.gen = self.gen + 1
}

///|
/// Replace all data taking ownership of `xs` and `ys` without copying when no
/// `max_points` trim is needed. Callers must not retain or mutate `xs` or any
/// column in `ys` afterward (shorter/longer columns may be padded/truncated in
/// place, and external mutations would corrupt the pyramid and caches).
pub fn TimeSeriesStore::set_data_owned(
  self : TimeSeriesStore,
  xs : Array[Double],
  ys : Array[Array[Double]],
) -> Unit {
  let sc = self.ys.length()
  self.xs = []
  self.mins = []
  self.maxs = []
  self.mini = []
  self.maxi = []
  self.levels = 0
  let mut clr_s = 0
  while clr_s < sc {
    self.ys[clr_s] = []
    clr_s = clr_s + 1
  }
  let raw_n = xs.length()
  let nan = 0.0 / 0.0
  if self.max_points > 0 && raw_n > self.max_points {
    let skip = raw_n - self.max_points
    let n = self.max_points
    self.xs = copy_range(xs, skip, raw_n)
    let mut s = 0
    while s < sc {
      let col : Array[Double] = Array(capacity=n)
      if s < ys.length() {
        let src_col = ys[s]
        let src_end = src_col.length().min(raw_n)
        let mut i = skip
        while i < src_end {
          col.push(src_col[i])
          i = i + 1
        }
      }
      while col.length() < n {
        col.push(nan)
      }
      self.ys[s] = col
      s = s + 1
    }
  } else {
    self.xs = xs
    let mut s = 0
    while s < sc {
      if s < ys.length() {
        let mut col = ys[s]
        let mut aliased = physical_equal(col, self.xs)
        let mut prev = 0
        while !aliased && prev < s {
          if physical_equal(col, self.ys[prev]) {
            aliased = true
          }
          prev = prev + 1
        }
        if aliased {
          col = copy_range(col, 0, col.length().min(raw_n))
        } else if col.length() > raw_n {
          col.truncate(raw_n)
        }
        while col.length() < raw_n {
          col.push(nan)
        }
        self.ys[s] = col
      } else {
        self.ys[s] = Array::make(raw_n, nan)
      }
      s = s + 1
    }
  }
  self.head = 0
  self.store_rebuild_pyramid()
  self.ver = self.ver + 1
  self.gen = self.gen + 1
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
  self.head = 0
  let mut s = 0
  while s < self.ys.length() {
    self.ys[s] = []
    s = s + 1
  }
  self.store_rebuild_pyramid()
  self.ver = self.ver + 1
  self.gen = self.gen + 1
}

///|
/// What a view of `[x0, x1]` draws from: the samples inside it plus one
/// neighbour on each side (the trace runs to the plot edges). Changes when
/// any of those change, not when samples land beyond the neighbours, so a
/// chart scrolled into history keeps its cached plot while live data
/// streams in.
pub fn TimeSeriesStore::window_sig(
  self : TimeSeriesStore,
  x0 : Double,
  x1 : Double,
) -> (Int32, Int32, Double, Double) {
  let n = self.xs.length()
  if n - self.head == 0 {
    return (self.gen, 0, 0.0, 0.0)
  }
  let i0 = (self.lb_phys(x0) - 1).max(self.head)
  let i1 = (self.ub_phys(x1) + 1).min(n)
  if i1 <= i0 {
    return (self.gen, 0, 0.0, 0.0)
  }
  (self.gen, i1 - i0, self.xs[i0], self.xs[i1 - 1])
}

///|
/// First index with `xs[i] >= t` (binary search over the time column).
pub fn TimeSeriesStore::lower_bound(
  self : TimeSeriesStore,
  t : Double,
) -> Int32 {
  self.lb_phys(t) - self.head
}

///|
fn TimeSeriesStore::lb_phys(self : TimeSeriesStore, t : Double) -> Int32 {
  let mut lo = self.head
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
  self.ub_phys(t) - self.head
}

///|
fn TimeSeriesStore::ub_phys(self : TimeSeriesStore, t : Double) -> Int32 {
  let mut lo = self.head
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
  if n - self.head == 0 {
    return -1
  }
  let i = self.lb_phys(t)
  let p = if i <= self.head {
    self.head
  } else if i >= n {
    n - 1
  } else if t - self.xs[i - 1] <= self.xs[i] - t {
    i - 1
  } else {
    i
  }
  p - self.head
}

///|
/// `(min, max, argmin, argmax)` over sample indices `[a, b)`, pyramid-assisted.
/// Returns `(inf, -inf, -1, -1)` when the range is empty or all-NaN.
pub fn TimeSeriesStore::range_minmax(
  self : TimeSeriesStore,
  s : Int32,
  a : Int32,
  b : Int32,
) -> (Double, Double, Int32, Int32) {
  let (mn, mx, mni, mxi) = self.minmax_phys(s, a + self.head, b + self.head)
  (
    mn,
    mx,
    if mni >= 0 {
      mni - self.head
    } else {
      -1
    },
    if mxi >= 0 {
      mxi - self.head
    } else {
      -1
    },
  )
}

///|
/// `range_minmax` over physical indices (argmin / argmax physical too).
fn TimeSeriesStore::minmax_phys(
  self : TimeSeriesStore,
  s : Int32,
  a_in : Int32,
  b_in : Int32,
) -> (Double, Double, Int32, Int32) {
  let n = self.xs.length()
  let a = a_in.max(self.head)
  let b = b_in.min(n).max(a)
  let mut mn = @double.infinity
  let mut mx = @double.neg_infinity
  let mut mni = -1
  let mut mxi = -1
  if a >= b || s < 0 || s >= self.ys.length() {
    return (mn, mx, mni, mxi)
  }
  let col = self.ys[s]
  let levels = if s < self.mins.length() { self.levels } else { 0 }
  let mins_s = if levels > 0 { self.mins[s] } else { [] }
  let maxs_s = if levels > 0 { self.maxs[s] } else { [] }
  let mini_s = if levels > 0 { self.mini[s] } else { [] }
  let maxi_s = if levels > 0 { self.maxi[s] } else { [] }
  // Greedy cover: at each position take the largest aligned pyramid block
  // that still fits in the range, else one raw sample. At most 7 raw
  // samples and 7 blocks per level on each side, so the cost is
  // O(8 * levels) whatever the range length.
  let mut i = a
  while i < b {
    let mut lv = -1
    if levels > 0 && (i & (PYR_FAN - 1)) == 0 {
      let mut l = 0
      while l < levels {
        let bs = pyr_block_size(l)
        if (i & (bs - 1)) != 0 || i + bs > b {
          break
        }
        lv = l
        l = l + 1
      }
    }
    if lv < 0 {
      let v = col[i]
      if v - v == 0.0 {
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
    } else {
      let bs = pyr_block_size(lv)
      let blk = i >> (PYR_FAN_BITS * (lv + 1))
      let lmins = mins_s[lv]
      if blk < lmins.length() {
        let pmn = lmins[blk]
        if pmn - pmn == 0.0 && pmn < mn {
          mn = pmn
          mni = mini_s[lv][blk]
        }
        let pmx = maxs_s[lv][blk]
        if pmx - pmx == 0.0 && pmx > mx {
          mx = pmx
          mxi = maxi_s[lv][blk]
        }
      }
      i = i + bs
    }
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
  if n - self.head == 0 || s < 0 || s >= self.ys.length() {
    return (0.0, 1.0)
  }
  let mut i0 = self.lb_phys(x0)
  let mut i1 = self.ub_phys(x1)
  if i0 == i1 {
    // Viewport sits between samples: include nearest neighbours.
    if i0 > self.head {
      i0 = i0 - 1
    }
    if i1 < n {
      i1 = i1 + 1
    }
    if i0 == i1 {
      i1 = i1 + 1
    }
  }
  let (mn, mx, _, _) = self.minmax_phys(s, i0, i1)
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
  let n = self.xs.length()
  if n - self.head == 0 || s < 0 || s >= self.ys.length() || width_px <= 0 {
    return ([], [])
  }
  let span_x = x1 - x0
  let span_y = y1 - y0
  if span_x <= 0.0 || span_y <= 0.0 {
    return ([], [])
  }
  let mut i0 = self.lb_phys(x0)
  if i0 > self.head {
    i0 = i0 - 1
  }
  let mut i1 = self.ub_phys(x1)
  if i1 < n {
    i1 = i1 + 1
  }
  i0 = i0.max(self.head)
  i1 = i1.min(n)
  if i0 >= i1 {
    return ([], [])
  }
  let est_cap = (i1 - i0).min(width_px * 4 + 4)
  let out_x : Array[Double] = Array(capacity=est_cap)
  let out_y : Array[Double] = Array(capacity=est_cap)
  let nan = 0.0 / 0.0
  let col = self.ys[s]
  let xs = self.xs
  if i1 - i0 <= width_px * 2 {
    // Sparse: pass through (NaN preserved as gap separators).
    let mut i = i0
    while i < i1 {
      let v = col[i]
      if is_finite_num(v) {
        out_x.push((xs[i] - x0) / span_x)
        out_y.push((v - y0) / span_y)
      } else if !span_gaps {
        out_x.push((xs[i] - x0) / span_x)
        out_y.push(nan)
      }
      i = i + 1
    }
    return (out_x, out_y)
  }
  // Dense: one M4 step per pixel column. Walk columns left to right,
  // advancing a sample pointer via galloping search so uniform/dense series
  // touch very few cache lines per column.
  let wpx_d = width_px.to_double()
  let mut lo = i0
  let mut last_emitted_idx = -1
  let mut c = 0
  let mut prev_was_gap = false
  let cand : FixedArray[Int32] = FixedArray::make(4, 0)
  while c < width_px {
    let col_x0 = x0 + span_x * c.to_double() / wpx_d
    let col_x1 = x0 + span_x * (c + 1).to_double() / wpx_d
    let hi = if c == width_px - 1 {
      i1
    } else if lo >= i1 || !(xs[lo] < col_x1) {
      lo
    } else {
      let mut step = ((i1 - lo) / (width_px - c)).max(1)
      let mut l = lo
      let mut r = if step >= i1 - lo { i1 } else { lo + step }
      while r < i1 && xs[r] < col_x1 {
        l = r
        let rem = i1 - l
        if step >= rem - step {
          r = i1
        } else {
          step = step * 2
          r = l + step
        }
      }
      while l < r {
        let mid = l + (r - l) / 2
        if xs[mid] < col_x1 {
          l = mid + 1
        } else {
          r = mid
        }
      }
      l
    }
    // Include the sample straddling the left edge for continuity.
    let seg_lo = if c == 0 { lo } else { (lo - 1).max(i0) }
    if hi > seg_lo {
      let (_, _, mni, mxi) = self.minmax_phys(s, seg_lo, hi)
      if mni < 0 {
        if !span_gaps && !prev_was_gap && out_x.length() > 0 {
          out_x.push((col_x0 - x0) / span_x)
          out_y.push(nan)
          prev_was_gap = true
        }
      } else {
        prev_was_gap = false
        // Temporal order: first, min, max, last (dedup by index).
        cand[0] = seg_lo
        cand[1] = mni
        cand[2] = mxi
        cand[3] = hi - 1
        // Tiny insertion sort over at most 4 entries.
        let mut a = 1
        while a < 4 {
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
        while k < 4 {
          let idx = cand[k]
          if idx >= seg_lo && idx < hi && idx != last_emitted_idx {
            let v = col[idx]
            if is_finite_num(v) {
              out_x.push((xs[idx] - x0) / span_x)
              out_y.push((v - y0) / span_y)
              last_emitted_idx = idx
            }
          }
          k = k + 1
        }
      }
    }
    lo = hi.max(lo)
    if hi >= i1 && c < width_px - 1 {
      break
    }
    c = c + 1
  }
  (out_x, out_y)
}
