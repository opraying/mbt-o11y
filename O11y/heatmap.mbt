///|
/// Heatmap engine + renderer: observations bucketed over time × value,
/// rendered as count-intensity cells with percentile lines.
///
/// Store + plot layer. Exemplars are deferred (MVP): the
/// store keeps a per-cell newest exemplar slot ready for them.

///|
#derive(Eq, Debug)
pub(all) struct Exemplar {
  time : Double
  value : Double
  id : String
  is_error : Bool
}

///|
pub struct HeatmapStore {
  priv step_ms : Double
  priv min_v : Double
  priv max_v : Double
  priv buckets : Int32
  priv log_scale : Bool
  priv max_columns : Int32
  priv counts : Map[Int64, Array[Int32]]
  priv exemplars : Map[Int64, Array[Exemplar?]]
  priv mut latest_col : Int64
  /// Bumped on every observation (render memo key).
  priv mut ver : Int32
  priv memo : BatchMemo[
    (
      (Int32, Double, Double, Array[Double]),
      (Double, Double, Double, Double),
      (@color.Color, Array[@color.Color]),
    ),
  ]
}

///|
pub fn HeatmapStore::new(
  step_ms~ : Double = 1000.0,
  min~ : Double = 1.0,
  max~ : Double = 1000.0,
  buckets~ : Int32 = 48,
  max_columns~ : Int32 = 3600,
) -> HeatmapStore {
  let bk = if buckets < 2 { 2 } else { buckets }
  {
    step_ms: if step_ms <= 0.0 {
      1000.0
    } else {
      step_ms
    },
    min_v: min,
    max_v: if max <= min {
      min + 1.0
    } else {
      max
    },
    buckets: bk,
    log_scale: min > 0.0 && max > min,
    max_columns: if max_columns < 16 {
      16
    } else {
      max_columns
    },
    counts: Map([]),
    exemplars: Map([]),
    latest_col: -1L,
    ver: 0,
    memo: BatchMemo::new(),
  }
}

///|
pub fn HeatmapStore::bucket_of(self : HeatmapStore, v : Double) -> Int32 {
  if v.is_nan() || v.is_inf() {
    return -1
  }
  let t = if self.log_scale {
    let lo = @math.ln(self.min_v.max(1.0e-9))
    let hi = @math.ln(self.max_v)
    (@math.ln(v.max(self.min_v.max(1.0e-9))) - lo) / (hi - lo)
  } else {
    (v - self.min_v) / (self.max_v - self.min_v)
  }
  let b = (t * self.buckets.to_double()).floor().to_int()
  b.max(0).min(self.buckets - 1)
}

///|
/// Value fraction `0..1` of bucket `b` center, for percentile placement.
pub fn HeatmapStore::bucket_fraction(
  self : HeatmapStore,
  bucket : Int32,
) -> Double {
  ((bucket.to_double() + 0.5) / self.buckets.to_double()).max(0.0).min(1.0)
}

///|
/// Inverse: value at fraction `0..1` (bucket edge scale).
pub fn HeatmapStore::value_at_fraction(
  self : HeatmapStore,
  frac : Double,
) -> Double {
  let f = frac.max(0.0).min(1.0)
  if self.log_scale {
    let lo = @math.ln(self.min_v.max(1.0e-9))
    let hi = @math.ln(self.max_v)
    @math.exp(lo + f * (hi - lo))
  } else {
    self.min_v + f * (self.max_v - self.min_v)
  }
}

///|
fn HeatmapStore::col_of(self : HeatmapStore, t : Double) -> Int64 {
  (t / self.step_ms).floor().to_int64()
}

///|
pub fn HeatmapStore::bucket_count(
  self : HeatmapStore,
  col : Int64,
  bucket : Int32,
) -> Int32 {
  match self.counts.get(col) {
    Some(arr) => arr[bucket]
    None => 0
  }
}

///|
pub fn HeatmapStore::column_total(self : HeatmapStore, col : Int64) -> Int32 {
  match self.counts.get(col) {
    Some(arr) => arr.fold(fn(acc, v) { acc + v }, init=0)
    None => 0
  }
}

///|
fn HeatmapStore::prune(self : HeatmapStore) -> Unit {
  if self.latest_col < 0L {
    return
  }
  // Amortized: let the store grow to twice the retained columns, then cut
  // back to the newest `max_columns` (a sweep per add cost a full map walk
  // and an allocation per observation).
  if self.counts.length() > self.max_columns * 2 {
    let cutoff = self.latest_col + 1L - self.max_columns.to_int64()
    let drop_cols : Array[Int64] = []
    for (col, _) in self.counts {
      if col < cutoff {
        drop_cols.push(col)
      }
    }
    for col in drop_cols {
      self.counts.remove(col)
      self.exemplars.remove(col)
    }
  }
}

///|
/// Record one observation.
pub fn HeatmapStore::add(
  self : HeatmapStore,
  t : Double,
  value : Double,
) -> Unit {
  let b = self.bucket_of(value)
  if b < 0 {
    return
  }
  let col = self.col_of(t)
  let arr = match self.counts.get(col) {
    Some(a) => a
    None => {
      let fresh = Array::make(self.buckets, 0)
      self.counts.set(col, fresh)
      fresh
    }
  }
  arr[b] = arr[b] + 1
  self.ver = self.ver + 1
  if col > self.latest_col {
    self.latest_col = col
  }
  self.prune()
}

///|
/// Record the newest exemplar for its cell (errors overwrite, otherwise
/// newest wins).
pub fn HeatmapStore::add_exemplar(self : HeatmapStore, ex : Exemplar) -> Unit {
  let b = self.bucket_of(ex.value)
  if b < 0 {
    return
  }
  let col = self.col_of(ex.time)
  let arr = match self.exemplars.get(col) {
    Some(a) => a
    None => {
      let fresh : Array[Exemplar?] = Array::make(self.buckets, None)
      self.exemplars.set(col, fresh)
      fresh
    }
  }
  match arr[b] {
    Some(old) if !ex.is_error && old.is_error => ()
    _ => arr[b] = Some(ex)
  }
  self.add(ex.time, ex.value)
}

///|
pub fn HeatmapStore::exemplar_at(
  self : HeatmapStore,
  col : Int64,
  bucket : Int32,
) -> Exemplar? {
  match self.exemplars.get(col) {
    Some(arr) => arr[bucket]
    None => None
  }
}

///|
/// Percentile (`0..1`) of a column's bucketed distribution, as a value.
/// Returns `None` for an empty column.
pub fn HeatmapStore::percentile(
  self : HeatmapStore,
  col : Int64,
  p : Double,
) -> Double? {
  let arr = match self.counts.get(col) {
    Some(a) => a
    None => return None
  }
  let total = self.column_total(col)
  if total == 0 {
    return None
  }
  let target = (p.max(0.0).min(1.0) * total.to_double()).ceil().to_int().max(1)
  let mut acc = 0
  let mut b = 0
  while b < self.buckets {
    acc = acc + arr[b]
    if acc >= target {
      return Some(
        self.value_at_fraction((b + 1).to_double() / self.buckets.to_double()),
      )
    }
    b = b + 1
  }
  Some(self.max_v)
}

///|
/// Aggregated counts over column range `[c0, c1)` (for zoomed-out pixels).
fn HeatmapStore::aggregate(
  self : HeatmapStore,
  c0 : Int64,
  c1 : Int64,
) -> Array[Int32] {
  let out = Array::make(self.buckets, 0)
  let mut col = c0
  while col < c1 {
    match self.counts.get(col) {
      Some(arr) => {
        let mut b = 0
        while b < self.buckets {
          out[b] = out[b] + arr[b]
          b = b + 1
        }
      }
      None => ()
    }
    col = col + 1L
  }
  out
}

///|
fn heat_ramp(t : Double) -> (Double, Double, Double) {
  // Three-stop ramp: indigo -> red -> amber (count intensity 0..1).
  let x = t.max(0.0).min(1.0)
  let r0 = 59.0 / 255.0
  let g0 = 48.0 / 255.0
  let b0 = 99.0 / 255.0
  let r1 = 190.0 / 255.0
  let g1 = 60.0 / 255.0
  let b1 = 60.0 / 255.0
  let r2 = 240.0 / 255.0
  let g2 = 130.0 / 255.0
  let b2 = 60.0 / 255.0
  let r3 = 253.0 / 255.0
  let g3 = 214.0 / 255.0
  let b3 = 106.0 / 255.0
  if x <= 0.45 {
    let f = x / 0.45
    (r0 + (r1 - r0) * f, g0 + (g1 - g0) * f, b0 + (b1 - b0) * f)
  } else if x <= 0.75 {
    let f = (x - 0.45) / 0.30
    (r1 + (r2 - r1) * f, g1 + (g2 - g1) * f, b1 + (b2 - b1) * f)
  } else {
    let f = (x - 0.75) / 0.25
    (r2 + (r3 - r2) * f, g2 + (g3 - g2) * f, b2 + (b3 - b2) * f)
  }
}

///|
fn heatmap_col_range(
  c0 : Int64,
  c1 : Int64,
  span_cols : Int64,
  width_px : Int64,
  px : Int32,
) -> (Int64, Int64) {
  let a = c0 + px.to_int64() * span_cols / width_px
  let b_raw = c0 + (px + 1).to_int64() * span_cols / width_px
  let mut b = b_raw
  if b <= a {
    b = a + 1L
  }
  if b > c1 {
    b = c1
  }
  let ac = a.min(c1)
  (ac, b.max(ac))
}

///|
#derive(Eq, Debug)
pub(all) struct HeatmapView {
  x0 : Double
  x1 : Double
  percentiles : Array[Double]
}

///|
/// Render the heatmap plot layer into `rect` (caller excludes margins).
/// Columns narrower than a pixel are aggregated; the background shows
/// through empty cells. Percentile lines: white (p50) and red (p99) by
/// default via `percentiles=[0.5, 0.99]`.
pub fn render_heatmap(
  store : HeatmapStore,
  rect : @chart.PlotRect,
  view : HeatmapView,
  bg~ : @color.Color = @color.Color::rgba(r=24, g=24, b=27, a=255),
  pct_colors~ : Array[@color.Color] = [],
) -> @UiCanvas.DrawBatchBuilder {
  let out = @UiCanvas.DrawBatchBuilder::new()
  let (br, bgc, bb, ba) = (
    bg.r().to_double() / 255.0,
    bg.g().to_double() / 255.0,
    bg.b().to_double() / 255.0,
    bg.a().to_double() / 255.0,
  )
  out.save()
  if ba > 0.0 {
    out.fill_rect(rect.x, rect.y, rect.w, rect.h, br, bgc, bb, a=ba)
  }
  out.clip_rect(rect.x, rect.y, rect.w, rect.h)
  let c0 = (view.x0 / store.step_ms).floor().to_int64()
  let c1 = ((view.x1 / store.step_ms).floor().to_int64() + 1L).max(c0 + 1L)
  let width_px = rect.w.round().to_int().max(1)
  let span_cols = (c1 - c0).to_int().max(1).to_int64()
  let width_px_64 = width_px.to_int64()
  let cell_w = rect.w / width_px.to_double()
  let cell_h = rect.h / store.buckets.to_double()
  // Pass 1: aggregate columns and find the visible max count.
  let columns : Array[Array[Int32]] = Array(capacity=width_px)
  let totals : FixedArray[Int32] = FixedArray::make(width_px, 0)
  let empty_col : Array[Int32] = Array::make(store.buckets, 0)
  let mut max_count = 1
  let mut prev_a = -1L
  let mut prev_b = -1L
  let mut prev_agg : Array[Int32] = empty_col
  let mut prev_total = 0
  let mut px = 0
  while px < width_px {
    let (a, b) = heatmap_col_range(c0, c1, span_cols, width_px_64, px)
    if a >= c1 {
      columns.push(empty_col)
    } else if a == prev_a && b == prev_b {
      columns.push(prev_agg)
      totals[px] = prev_total
    } else {
      let agg = store.aggregate(a, b)
      let mut m = 0
      let mut tot = 0
      for v in agg {
        tot = tot + v
        if v > m {
          m = v
        }
      }
      if m > max_count {
        max_count = m
      }
      prev_a = a
      prev_b = b
      prev_agg = agg
      prev_total = tot
      columns.push(agg)
      totals[px] = tot
    }
    px = px + 1
  }
  let log_max = @math.ln(1.0 + max_count.to_double())
  px = 0
  while px < width_px {
    let (ca, cb) = heatmap_col_range(c0, c1, span_cols, width_px_64, px)
    // Pixels showing the same columns (data coarser than pixels) merge
    // into one wider cell.
    let mut run = 1
    while px + run < width_px &&
          heatmap_col_range(c0, c1, span_cols, width_px_64, px + run) ==
          (ca, cb) {
      run = run + 1
    }
    if ca < c1 {
      let agg = columns[px]
      let x = rect.x + px.to_double() * cell_w
      let run_w = (cell_w * run.to_double()).max(1.0)
      let mut bk = 0
      while bk < store.buckets {
        let count = agg[bk]
        if count > 0 {
          let t = @math.ln(1.0 + count.to_double()) / log_max
          let (r, g, b) = heat_ramp(t)
          // Bucket 0 at the bottom.
          let y = rect.y + rect.h - (bk + 1).to_double() * cell_h
          out.fill_rect(x, y, run_w, cell_h.max(1.0), r, g, b, a=1.0)
        }
        bk = bk + 1
      }
    }
    px = px + run
  }
  // Exemplar diamonds (error=red, otherwise amber), per visible cell.
  let mut ex_px = 0
  while ex_px < width_px {
    let (ea, eb) = heatmap_col_range(c0, c1, span_cols, width_px_64, ex_px)
    if ea < c1 {
      let cx = rect.x + (ex_px.to_double() + 0.5) * cell_w
      let mut ecol = ea
      while ecol < eb {
        match store.exemplars.get(ecol) {
          Some(arr) => {
            let mut bk = 0
            while bk < store.buckets {
              match arr[bk] {
                Some(ex) => {
                  let cy = rect.plot_y(store.bucket_fraction(bk))
                  let sz = (cell_w.min(cell_h) * 0.32).clamp(min=2.0, max=5.0)
                  let (dr, dg, db) = if ex.is_error {
                    (1.0, 0.3, 0.3)
                  } else {
                    (1.0, 0.75, 0.25)
                  }
                  out.draw_line(
                    cx,
                    cy - sz,
                    cx + sz,
                    cy,
                    1.2,
                    dr,
                    dg,
                    db,
                    a=1.0,
                  )
                  out.draw_line(
                    cx + sz,
                    cy,
                    cx,
                    cy + sz,
                    1.2,
                    dr,
                    dg,
                    db,
                    a=1.0,
                  )
                  out.draw_line(
                    cx,
                    cy + sz,
                    cx - sz,
                    cy,
                    1.2,
                    dr,
                    dg,
                    db,
                    a=1.0,
                  )
                  out.draw_line(
                    cx - sz,
                    cy,
                    cx,
                    cy - sz,
                    1.2,
                    dr,
                    dg,
                    db,
                    a=1.0,
                  )
                }
                None => ()
              }
              bk = bk + 1
            }
          }
          None => ()
        }
        ecol = ecol + 1L
      }
    }
    ex_px = ex_px + 1
  }
  // Axis labels: value extremes (left, inside) and time range (bottom).
  let (vr, vg, vb, va) = (1.0, 1.0, 1.0, 0.75)
  out.draw_text(
    format_value(store.max_v, unit="short"),
    rect.x + 4.0,
    rect.y + 11.0,
    10.0,
    vr,
    vg,
    vb,
    a=va,
  )
  out.draw_text(
    format_value(store.min_v, unit="short"),
    rect.x + 4.0,
    rect.y + rect.h - 3.0,
    10.0,
    vr,
    vg,
    vb,
    a=va,
  )
  out.draw_text(
    format_time_clock(view.x0),
    rect.x + 4.0,
    rect.y + rect.h + 12.0,
    10.0,
    vr,
    vg,
    vb,
    a=va,
  )
  let x1_label = format_time_clock(view.x1)
  out.draw_text(
    x1_label,
    rect.x + rect.w - 4.0 - x1_label.length().to_double() * 6.0,
    rect.y + rect.h + 12.0,
    10.0,
    vr,
    vg,
    vb,
    a=va,
  )
  // Percentile lines over the aggregated columns.
  let default_pcts : Array[@color.Color] = [
    @color.Color::rgba(r=255, g=255, b=255, a=220),
    @color.Color::rgba(r=248, g=113, b=113, a=255),
  ]
  let colors = if pct_colors.length() == view.percentiles.length() {
    pct_colors
  } else {
    default_pcts
  }
  let mut pi = 0
  while pi < view.percentiles.length() {
    let colr = colors[pi % colors.length()]
    let (r, g, b, a) = (
      colr.r().to_double() / 255.0,
      colr.g().to_double() / 255.0,
      colr.b().to_double() / 255.0,
      colr.a().to_double() / 255.0,
    )
    let p = view.percentiles[pi]
    let mut prev : (Double, Double)? = None
    let mut qx = 0
    while qx < width_px {
      let (a_col, _) = heatmap_col_range(c0, c1, span_cols, width_px_64, qx)
      let agg = columns[qx]
      let total = totals[qx]
      if total > 0 && a_col < c1 {
        let target = (p.max(0.0).min(1.0) * total.to_double())
          .ceil()
          .to_int()
          .max(1)
        let mut acc = 0
        let mut bk = 0
        let mut frac = 1.0
        while bk < store.buckets {
          acc = acc + agg[bk]
          if acc >= target {
            frac = (bk + 1).to_double() / store.buckets.to_double()
            break
          }
          bk = bk + 1
        }
        let cx = rect.x + (qx.to_double() + 0.5) * cell_w
        let cy = rect.plot_y(frac)
        match prev {
          Some((ox, oy)) => out.draw_line(ox, oy, cx, cy, 1.2, r, g, b, a~)
          None => ()
        }
        prev = Some((cx, cy))
      } else {
        prev = None
      }
      qx = qx + 1
    }
    pi = pi + 1
  }
  out.restore()
  out
}

///|
/// `render_heatmap` encoded and memoized: rebuilt only after new
/// observations or when the window, size or colors change, so pointer
/// readouts over the heatmap cost nothing here.
pub fn HeatmapStore::render_bytes(
  self : HeatmapStore,
  rect : @chart.PlotRect,
  view : HeatmapView,
  bg~ : @color.Color = @color.Color::rgba(r=24, g=24, b=27, a=255),
  pct_colors~ : Array[@color.Color] = [],
) -> Bytes {
  self.memo.get(
    (
      (self.ver, view.x0, view.x1, view.percentiles),
      (rect.x, rect.y, rect.w, rect.h),
      (bg, pct_colors),
    ),
    fn() { render_heatmap(self, rect, view, bg~, pct_colors~).to_bytes() },
  )
}

///|
pub fn HeatmapStore::step_ms(self : HeatmapStore) -> Double {
  self.step_ms
}

///|
pub fn HeatmapStore::buckets(self : HeatmapStore) -> Int32 {
  self.buckets
}

///|
/// Readout of the cell under canvas `(x, y)` (heatmap drawn into `rect`
/// over `view`): time, latency band, requests, share of the column, and
/// the exemplar trace when the cell has one.
pub fn heatmap_tooltip(
  store : HeatmapStore,
  rect : @chart.PlotRect,
  view : HeatmapView,
  x : Double,
  y : Double,
  unit~ : String = "ms",
) -> TooltipModel? {
  if x < rect.x || x > rect.x + rect.w || y < rect.y || y > rect.y + rect.h {
    return None
  }
  let t = view.x0 + (x - rect.x) / rect.w.max(1.0) * (view.x1 - view.x0)
  let col = (t / store.step_ms).floor().to_int64()
  let cell_h = rect.h / store.buckets.to_double()
  let b = ((rect.y + rect.h - y) / cell_h)
    .floor()
    .to_int()
    .max(0)
    .min(store.buckets - 1)
  let lo = store.value_at_fraction(b.to_double() / store.buckets.to_double())
  let hi = store.value_at_fraction(
    (b + 1).to_double() / store.buckets.to_double(),
  )
  let count = store.bucket_count(col, b)
  let total = store.column_total(col)
  let share = if total > 0 {
    (count.to_double() / total.to_double() * 1000.0).round() / 10.0
  } else {
    0.0
  }
  let rows = [
    TooltipRow::detail(
      "latency",
      format_value(lo, unit~) + " – " + format_value(hi, unit~),
    ),
    TooltipRow::detail("requests", count.to_string()),
    TooltipRow::detail("of column", share.to_string() + "%"),
  ]
  match store.exemplar_at(col, b) {
    Some(ex) =>
      rows.push(
        TooltipRow::detail(
          if ex.is_error {
            "trace (error)"
          } else {
            "trace"
          },
          truncate_label(ex.id, 12),
        ),
      )
    None => ()
  }
  Some({
    x,
    y: Some(y),
    header: format_time_clock(col.to_double() * store.step_ms),
    rows,
  })
}
