///|
/// Deterministic pseudo-random generator (LCG) for reproducible fixtures.
fn lcg_next(state : Int64) -> Int64 {
  (state * 6364136223846793005L + 1442695040888963407L) >> 33
}

///|
fn lcg_unit(state : Int64) -> (Double, Int64) {
  let next = lcg_next(state)
  // next is in [0, 2^31) after the unsigned-style shift on positive values;
  // normalize defensively into [0, 1).
  let v = next.to_double() / 2147483648.0
  (v.abs() % 1.0, next)
}

///|
test "store append/set_data/nearest/extent/max_points trim and version" {
  let st = @o11y.TimeSeriesStore::new(series=2, max_points=100)
  assert_eq(st.length(), 0)
  assert_eq(st.nearest(10.0), -1)
  let v0 = st.version()
  let mut t = 0.0
  let mut i = 0
  while i < 250 {
    st.append(t, [i.to_double(), (250 - i).to_double()])
    t = t + 1000.0
    i = i + 1
  }
  // max_points window keeps only the newest 100 samples.
  assert_eq(st.length(), 100)
  assert_true(st.version() > v0)
  assert_eq(st.x(0), 150000.0)
  assert_eq(st.nearest(200500.0), 50)
  let (lo, hi) = st.extent_range(0, 150000.0, 249000.0)
  assert_eq(lo, 150.0)
  assert_eq(hi, 249.0)
  // NaN samples are invisible to extent.
  let nan = 0.0 / 0.0
  st.append(250000.0, [nan, 1.0])
  // The NaN append pushes the oldest sample (150) out of the window.
  let (lo2, hi2) = st.extent_range(0, 150000.0, 250000.0)
  assert_eq(lo2, 151.0)
  assert_eq(hi2, hi)
  // set_data replaces wholesale.
  st.set_data([0.0, 1.0, 2.0], [[3.0, 1.0, 2.0], [9.0, 8.0, 7.0]])
  assert_eq(st.length(), 3)
  assert_eq(st.y(1, 0), 9.0)
}

///|
test "trace preserves a one-sample spike at full view (M4 vs brute force)" {
  let n = 100000
  let st = @o11y.TimeSeriesStore::new(series=1)
  let xs : Array[Double] = []
  let ys : Array[Double] = []
  let mut state = 42L
  let mut i = 0
  while i < n {
    let (u, ns) = lcg_unit(state)
    state = ns
    xs.push(i.to_double())
    ys.push(if i == 54321 { 1000.0 } else { u })
    i = i + 1
  }
  st.set_data(xs, [ys])
  let (fx, fy) = st.trace(0, 0.0, (n - 1).to_double(), 0.0, 1000.0, 200)
  // Frame cost follows width: at most ~4 points per pixel column.
  assert_true(fx.length() <= 200 * 4 + 4)
  // The spike survives decimation (fy == 1.0 at the spike).
  assert_true(fy.any(v => v == 1.0))
  // Brute-force check: every traced fy is within [0,1] and the traced
  // maximum equals the true maximum.
  let mut mx = @double.neg_infinity
  for v in fy {
    if !v.is_nan() && v > mx {
      mx = v
    }
  }
  assert_eq(mx, 1.0)
}

///|
test "trace matches brute-force per-column min/max on dense data" {
  let n = 50000
  let st = @o11y.TimeSeriesStore::new(series=2)
  let xs : Array[Double] = []
  let y0s : Array[Double] = []
  let y1s : Array[Double] = []
  let mut state = 7L
  let mut i = 0
  while i < n {
    let (ua, ns1) = lcg_unit(state)
    let (ub, ns2) = lcg_unit(ns1)
    state = ns2
    xs.push(i.to_double() * 10.0)
    y0s.push(ua * 100.0)
    y1s.push(50.0 + ub * 10.0)
    i = i + 1
  }
  st.set_data(xs, [y0s, y1s])
  let width = 120
  let (fx, fy) = st.trace(0, 0.0, 499990.0, 0.0, 100.0, width)
  assert_true(fx.length() > 0)
  assert_true(fx.length() <= width * 4 + 4)
  // For each pixel column, brute-force min/max must appear in the trace
  // (within the column's fraction range).
  let mut cidx = 0
  while cidx < width {
    let ca = cidx.to_double() / width.to_double()
    let cb = (cidx + 1).to_double() / width.to_double()
    let mut bmn = @double.infinity
    let mut bmx = @double.neg_infinity
    let mut j = 0
    while j < n {
      let f = xs[j] / 499990.0
      if f >= ca && f < cb {
        let v = y0s[j]
        if v < bmn {
          bmn = v
        }
        if v > bmx {
          bmx = v
        }
      }
      j = j + 1
    }
    if bmn <= bmx {
      let expect_lo = bmn / 100.0
      let expect_hi = bmx / 100.0
      let mut found_lo = false
      let mut found_hi = false
      let mut k = 0
      while k < fx.length() {
        if fx[k] >= ca - 0.02 && fx[k] < cb + 0.02 {
          // Allow values from neighbouring columns (first/last carry-over).
          if (fy[k] - expect_lo).abs() < 1.0e-9 {
            found_lo = true
          }
          if (fy[k] - expect_hi).abs() < 1.0e-9 {
            found_hi = true
          }
        }
        k = k + 1
      }
      assert_true(found_lo)
      assert_true(found_hi)
    }
    cidx = cidx + 1
  }
  // Series 1 extent uses the pyramid too.
  let (lo, hi) = st.extent_range(1, 0.0, 499990.0)
  assert_true(lo >= 49.0 && hi <= 61.0)
}

///|
test "engine follow, zoom, pan, reset, back, cursor, toggle, y_range" {
  let st = @o11y.TimeSeriesStore::new(series=2)
  let xs : Array[Double] = []
  let y0s : Array[Double] = []
  let y1s : Array[Double] = []
  let mut i = 0
  while i < 1000 {
    xs.push(i.to_double() * 1000.0)
    y0s.push(i.to_double() % 100.0)
    y1s.push(200.0)
    i = i + 1
  }
  st.set_data(xs, [y0s, y1s])
  let eng = @o11y.ChartEngine::new(["a", "b"], window_ms=60000.0)
  eng.attach(st)
  // Follow + window: last 60s of data.
  let (vx0, vx1) = eng.viewport()
  assert_eq(vx1, 999000.0)
  assert_eq(vx0, 939000.0)
  assert_true(eng.following())
  // Soft-min 0 keeps the auto range from going negative.
  eng.set_soft_bounds(min=Some(0.0), max=None)
  let (ylo, _) = eng.y_range()
  assert_true(ylo >= 0.0)
  // Zoom in at the centre, then back out.
  eng.zoom_at(0.5, 2.0)
  assert_true(!eng.following())
  let (zx0, zx1) = eng.viewport()
  assert_eq(zx1 - zx0, 30000.0)
  assert_true(eng.can_back())
  assert_true(eng.back())
  let (bx0, bx1) = eng.viewport()
  assert_eq(bx0, 939000.0)
  assert_eq(bx1, 999000.0)
  assert_true(!eng.back())
  // Pan forward by half a span.
  eng.reset()
  assert_true(eng.following())
  eng.pan_by(-0.5)
  let (px0, _) = eng.viewport()
  assert_eq(px0, 909000.0)
  assert_false(eng.following())
  // Panning past the live tail stops at it and follows again.
  eng.pan_by(2.0)
  assert_eq(eng.viewport(), (939000.0, 999000.0))
  assert_true(eng.following())
  // Cursor snaps to nearest sample and reports values.
  eng.move_cursor_to_frac(0.0)
  eng.set_range(0.0, 999000.0)
  eng.move_cursor_to_frac(100000.0 / 999000.0)
  assert_eq(eng.cursor_index(), 100)
  let vals = eng.cursor_values()
  assert_eq(vals[0], Some(0.0))
  assert_eq(vals[1], Some(200.0))
  // Toggle hides a series from the y-range and cursor dots.
  eng.toggle_series(1)
  let (_, yhi) = eng.y_range()
  assert_true(yhi < 150.0)
  // Selection round-trip.
  eng.begin_selection(0.1)
  eng.end_selection(0.4)
  match eng.selection_fracs() {
    Some((fa, fb)) => {
      assert_true((fa - 0.1).abs() < 1.0e-9)
      assert_true((fb - 0.4).abs() < 1.0e-9)
    }
    None => abort("selection expected")
  }
  eng.clear_selection()
  assert_true(eng.selection_fracs() is None)
}

///|
test "render_plot and render_overlay emit valid canonical HDB1" {
  let st = @o11y.TimeSeriesStore::new(series=2)
  let xs : Array[Double] = []
  let y0s : Array[Double] = []
  let y1s : Array[Double] = []
  let nan = 0.0 / 0.0
  let mut i = 0
  while i < 500 {
    xs.push(i.to_double() * 1000.0)
    y0s.push(if i == 250 { nan } else { (i % 50).to_double() })
    y1s.push(25.0)
    i = i + 1
  }
  st.set_data(xs, [y0s, y1s])
  let eng = @o11y.ChartEngine::new(["req", "err"], thresholds=[
    { value: 40.0, label: "SLO", dash: true, },
  ])
  eng.attach(st)
  eng.set_width_px(300)
  let rect : @chart.PlotRect = { x: 44.0, y: 8.0, w: 300.0, h: 120.0, }
  let plot = @o11y.render_plot(eng, rect)
  let plot_bytes = plot.to_bytes()
  assert_true(@UiCanvas.draw_batch_is_hdb1(plot_bytes))
  let cmds = @UiCanvas.draw_batch_decode(plot_bytes).unwrap()
  // Both series are stroked as paths; the gap splits the first into runs.
  let strokes = cmds.filter(fn(c) { c is StrokePath(_, _, _) })
  assert_true(strokes.length() >= 2)
  assert_true(
    strokes
    .iter()
    .any(fn(c) {
      match c {
        StrokePath(p, _, _) =>
          p.filter(fn(v) { v is MoveTo(_, _) }).length() >= 2
        _ => false
      }
    }),
  )
  // Overlay is a separate, small batch; empty when no cursor/selection.
  let overlay0 = @o11y.render_overlay(eng, rect)
  let overlay0_cmds = @UiCanvas.draw_batch_decode(overlay0.to_bytes()).unwrap()
  assert_true(overlay0_cmds.length() < cmds.length())
  // With a cursor inside the data gap, overlay still renders the crosshair.
  eng.set_range(0.0, 499000.0)
  eng.move_cursor_to_frac(0.5)
  let overlay = @o11y.render_overlay(eng, rect)
  let overlay_bytes = overlay.to_bytes()
  assert_true(@UiCanvas.draw_batch_is_hdb1(overlay_bytes))
  assert_true(@UiCanvas.draw_batch_decode(overlay_bytes).unwrap().length() >= 2)
}

///|
test "extent and y_range correct on tiny (sub-pyramid) ranges" {
  // Regression: range_minmax must scan raw when the range is below the
  // pyramid threshold (<=64 samples) — previously returned empty extent,
  // forcing y_range fallback (0,1) and clipping real values out of view.
  let st = @o11y.TimeSeriesStore::new(series=3)
  st.set_data([0.0, 16.7, 33.4, 50.1, 66.8], [
    [3.0, 4.6, 4.4, 4.5, 4.6],
    [0.4, 1.6, 1.4, 1.5, 1.6],
    [1.1, 1.1, 1.1, 1.1, 1.1],
  ])
  let (lo, hi) = st.extent_range(0, 0.0, 66.8)
  assert_eq(lo, 3.0)
  assert_eq(hi, 4.6)
  let (mn, mx, mni, mxi) = st.range_minmax(1, 1, 4)
  assert_eq(mn, 1.4)
  assert_eq(mx, 1.6)
  assert_eq(mni, 2)
  assert_true(mxi == 1 || mxi == 3)
  let eng = @o11y.ChartEngine::new(["total ms", "layout ms", "draw ms"])
  eng.attach(st)
  eng.set_soft_bounds(min=Some(0.0), max=None)
  let (y0, y1) = eng.y_range()
  assert_true(y0 >= 0.0 && y0 < 3.0)
  assert_true(y1 > 4.6)
  let (fx, fy) = st.trace(0, 0.0, 66.8, y0, y1, 600)
  assert_eq(fx.length(), 5)
  for v in fy {
    assert_true(v >= 0.0 && v <= 1.0)
  }
}

///|
test "format_value units and cursor readout render path" {
  assert_eq(@o11y.format_value(1500.0, unit="ms"), "1.5s")
  assert_eq(@o11y.format_value(250.0, unit="ms"), "250ms")
  assert_eq(@o11y.format_value(0.5, unit="percentunit"), "50%")
  assert_eq(@o11y.format_value(2048.0, unit="bytes"), "2KiB")
  assert_eq(@o11y.format_value(2500000.0, unit="short"), "2.5M")
  assert_eq(@o11y.format_value(42.0, unit="short"), "42")
  assert_eq(@o11y.format_time_clock(3661000.0), "01:01:01")
  // Engine with unit + annotations renders formatted axis + readout.
  let st = @o11y.TimeSeriesStore::new(series=1)
  st.set_data([0.0, 1000.0, 2000.0], [[10.0, 250.0, 42.0]])
  let eng = @o11y.ChartEngine::new(
    ["latency"],
    unit="ms",
    thresholds=[{ value: 100.0, label: "SLO", dash: true, }],
    annotations=[{ time: 1000.0, label: "deploy", }],
  )
  eng.attach(st)
  eng.move_cursor_to_frac(0.5)
  let rect : @chart.PlotRect = { x: 44.0, y: 8.0, w: 300.0, h: 120.0, }
  let merged = @o11y.render_merged(eng, rect)
  let bytes = merged.to_bytes()
  assert_true(@UiCanvas.draw_batch_is_hdb1(bytes))
  let mut saw_deploy = false
  let mut saw_slo = false
  let mut saw_value250 = false
  for c in @UiCanvas.draw_batch_decode(bytes).unwrap() {
    match c {
      DrawText(t, _, _, _, _, _, _, _, _, _) if t == "deploy" =>
        saw_deploy = true
      DrawText(t, _, _, _, _, _, _, _, _, _) if t == "SLO" => saw_slo = true
      DrawText(t, _, _, _, _, _, _, _, _, _) if t == "250ms" =>
        saw_value250 = true
      _ => ()
    }
  }
  assert_true(saw_deploy)
  assert_true(saw_slo)
  assert_true(saw_value250)
}
