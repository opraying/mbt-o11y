///|
test "y-domain eases to a new target on the motion clock; no clock means instant" {
  let st = @o11y.TimeSeriesStore::new(series=1)
  for i in 0..<100 {
    st.append(i.to_double() * 1000.0, [10.0])
  }
  let eng = @o11y.ChartEngine::new(["v"], motion=@curve.Curve::timing(0.2))
  eng.attach(st)
  let (_, hi0) = eng.y_range()
  // Without a clock the domain jumps.
  assert_eq(eng.target_y_range(), eng.y_range())
  assert_false(eng.advance(0.0))
  // A spike raises the target; the shown domain starts where it was.
  st.append(100000.0, [100.0])
  eng.sync_follow()
  let (_, target_hi) = eng.target_y_range()
  assert_true(target_hi > hi0)
  let (_, shown0) = eng.y_range()
  assert_eq(shown0, hi0)
  assert_true(eng.advance(100.0))
  let (_, mid) = eng.y_range()
  assert_true(mid > hi0 && mid < target_hi)
  assert_false(eng.advance(250.0))
  assert_eq(eng.y_range(), eng.target_y_range())
}

///|
test "focus dims the other series along the same curve" {
  let eng = @o11y.ChartEngine::new(["a", "b"], motion=@curve.Curve::timing(0.2))
  // Instant without a clock.
  eng.set_focus(Some(0))
  assert_eq(eng.series_opacity(0), 1.0)
  assert_true((eng.series_opacity(1) - @o11y.DIMMED_OPACITY).abs() < 1.0e-9)
  eng.set_focus(None)
  assert_eq(eng.series_opacity(1), 1.0)
  // Faded with a clock.
  ignore(eng.advance(0.0))
  eng.set_focus(Some(1))
  assert_true(eng.advance(100.0))
  let mid = eng.series_opacity(0)
  assert_true(mid < 1.0 && mid > @o11y.DIMMED_OPACITY)
  assert_eq(eng.series_opacity(1), 1.0)
  ignore(eng.advance(300.0))
  assert_true((eng.series_opacity(0) - @o11y.DIMMED_OPACITY).abs() < 1.0e-9)
}

///|
test "plot_batch keeps the data layer across pointer moves and rebuilds on data" {
  let st = @o11y.TimeSeriesStore::new(series=2)
  for i in 0..<50 {
    st.append(i.to_double() * 1000.0, [i.to_double(), 50.0 - i.to_double()])
  }
  let eng = @o11y.ChartEngine::new(["a", "b"])
  eng.attach(st)
  let rect : @chart.PlotRect = { x: 52.0, y: 8.0, w: 300.0, h: 120.0, }
  let theme = @o11y.ChartTheme::default()
  let b0 = eng.plot_batch(rect, theme)
  eng.move_cursor_to_frac(0.5)
  assert_true(physical_equal(eng.plot_batch(rect, theme), b0))
  // The cursor readout follows the pointer, values per visible series.
  let tip = @o11y.tooltip_model(eng, rect, theme).unwrap()
  assert_eq(tip.rows.length(), 2)
  let (w, h) = tip.size()
  let (ox, _) = tip.origin(rect, w)
  assert_true(w > 0.0 && h > 0.0 && ox >= rect.x)
  eng.clear_cursor()
  assert_true(@o11y.tooltip_model(eng, rect, theme) is None)
  // New data or another theme rebuilds the layer.
  st.append(50000.0, [80.0, 0.0])
  eng.sync_follow()
  let b1 = eng.plot_batch(rect, theme)
  assert_false(physical_equal(b1, b0))
  assert_false(
    physical_equal(eng.plot_batch(rect, @o11y.ChartTheme::dark()), b1),
  )
}
