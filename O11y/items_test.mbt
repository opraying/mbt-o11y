///|
fn ptr(
  phase : @UiHostCore.PointerPhase,
  x : Double,
  y : Double,
) -> @UiHostCore.InputEvent {
  Pointer({
    phase,
    x,
    y,
    button: 0,
    pressed: phase == Down,
    clicks: 1,
    mods: @UiHostCore.InputModifiers::none(),
    time_ms: 0.0,
  })
}

///|
test "item hover: pointer hover, click pick, keyboard walk" {
  let rect : @chart.PlotRect = { x: 0.0, y: 0.0, w: 100.0, h: 100.0, }
  let hit = fn(x : Double, _y : Double) -> Int32? {
    if x < 50.0 {
      Some(0)
    } else {
      Some(1)
    }
  }
  let h = @o11y.ItemHover::new()
  assert_eq(h.handle(ptr(Move, 10.0, 10.0), rect, 2, hit), Redraw)
  assert_eq(h.hovered(), Some(0))
  ignore(h.handle(ptr(Down, 80.0, 10.0), rect, 2, hit))
  assert_eq(h.handle(ptr(Up, 80.0, 10.0), rect, 2, hit), Pick(1))
  assert_eq(h.handle(ptr(Leave, 0.0, 0.0), rect, 2, hit), Redraw)
  assert_eq(h.hovered(), None)
  // Arrows walk (wrapping), Enter picks, Esc clears.
  ignore(h.handle(key("ArrowRight"), rect, 2, hit))
  assert_eq(h.hovered(), Some(0))
  ignore(h.handle(key("ArrowLeft"), rect, 2, hit))
  assert_eq(h.hovered(), Some(1))
  assert_eq(h.handle(key("Enter"), rect, 2, hit), Pick(1))
  assert_eq(h.handle(key("Escape"), rect, 2, hit), Redraw)
  assert_eq(h.hovered(), None)
}

///|
test "donut hit test follows the slice angles" {
  let data : Array[@o11y.DonutDatum] = [
    { label: "a", value: 1.0, color: None, },
    { label: "b", value: 3.0, color: None, },
  ]
  let rect : @chart.PlotRect = { x: 0.0, y: 0.0, w: 200.0, h: 200.0, }
  // "a" covers 12 o'clock to 3 o'clock; "b" the rest.
  assert_eq(@o11y.donut_hit(data, rect, 150.0, 40.0), Some(0))
  assert_eq(@o11y.donut_hit(data, rect, 40.0, 100.0), Some(1))
  // The hole and the outside hit nothing.
  assert_eq(@o11y.donut_hit(data, rect, 100.0, 100.0), None)
  assert_eq(@o11y.donut_hit(data, rect, 0.0, 0.0), None)
  let t = @o11y.ChartTheme::dark()
  assert_true(@o11y.render_donut(data, rect, t, hover=Some(1)).len() > 2)
}

///|
test "histogram, quantiles and readouts" {
  let values = [10.0, 20.0, 20.0, 30.0, 40.0, 1000.0]
  let h = @o11y.histogram_of(values, bins=4)
  assert_eq(h.counts.length(), 4)
  assert_eq(h.edges.length(), 5)
  assert_eq(h.counts.fold(init=0, fn(a, c) { a + c }), 6)
  assert_eq(h.counts[3], 1)
  let lh = @o11y.histogram_of(values, bins=4, log=true)
  assert_eq(lh.counts.fold(init=0, fn(a, c) { a + c }), 6)
  assert_eq(@o11y.quantile(values, 0.5), 30.0)
  assert_eq(@o11y.quantile(values, 1.0), 1000.0)
  let rect : @chart.PlotRect = { x: 0.0, y: 0.0, w: 400.0, h: 100.0, }
  assert_eq(@o11y.histogram_hit(h, rect, 10.0, 50.0), Some(0))
  assert_eq(@o11y.histogram_hit(h, rect, 399.0, 50.0), Some(3))
  let hover = @o11y.ItemHover::new()
  ignore(
    hover.handle(ptr(Move, 10.0, 50.0), rect, 4, fn(x, y) {
      @o11y.histogram_hit(h, rect, x, y)
    }),
  )
  match @o11y.histogram_tooltip(h, rect, hover, @o11y.ChartTheme::dark()) {
    Some(t) => assert_eq(t.rows.length(), 3)
    None => fail("no histogram readout")
  }
}

///|
test "ranked bars and scatter hit tests" {
  let items : Array[@o11y.RankedBar] = [
    { label: "slow", value: 300.0, details: [("calls", "3")], color: None, },
    { label: "fast", value: 10.0, details: [], color: None, },
  ]
  let rect : @chart.PlotRect = { x: 0.0, y: 0.0, w: 400.0, h: 56.0, }
  assert_eq(@o11y.ranked_hit(items, rect, 200.0, 5.0), Some(0))
  assert_eq(@o11y.ranked_hit(items, rect, 200.0, 40.0), Some(1))
  let pts : Array[@o11y.ScatterPoint] = [
    { x: 1000.0, y: 10.0, id: "t1", label: "a", is_error: false, },
    { x: 5000.0, y: 90.0, id: "t2", label: "b", is_error: true, },
  ]
  let v = @o11y.scatter_view_of(pts)
  let sr : @chart.PlotRect = { x: 40.0, y: 0.0, w: 300.0, h: 100.0, }
  let (px, py) = @o11y.scatter_position(v, sr, pts[1])
  assert_eq(@o11y.scatter_hit(pts, v, sr, px + 3.0, py - 2.0), Some(1))
  assert_eq(@o11y.scatter_hit(pts, v, sr, px, py + 60.0), None)
}
