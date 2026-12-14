///|
const T0 : Double = 1797217200000.0

///|
test "feeds are deterministic for a seed" {
  let a = ServiceMetrics::new(seed=7)
  let b = ServiceMetrics::new(seed=7)
  for i in 0..<50 {
    let t = T0 + i.to_double() * 100.0
    let sa = a.next(t)
    let sb = b.next(t)
    assert_eq(sa.rate, sb.rate)
    assert_eq(sa.p99, sb.p99)
    assert_true(sa.p50 < sa.p95 && sa.p95 < sa.p99)
    assert_eq(sa.cpu.length(), 4)
  }
  let la = ServiceLogs::new(seed=11).next(T0, T0 + 60000.0)
  let lb = ServiceLogs::new(seed=11).next(T0, T0 + 60000.0)
  assert_eq(la, lb)
  // About 6 lines a second outside incidents.
  assert_true(la.length() > 200 && la.length() < 600)
}

///|
test "checkout trace shape: one root, children inside the trace, retries on error" {
  let (id, spans) = checkout_trace(42, T0, error=true)
  assert_eq(id.length(), 32)
  let roots = spans.filter(fn(s) { s.parent_id is None })
  assert_eq(roots.length(), 1)
  assert_true(spans.length() >= 20 && spans.length() <= 40)
  let root = roots[0]
  assert_true(root.is_error)
  for s in spans {
    assert_eq(s.trace_id, id)
    assert_true(s.start_ms >= root.start_ms)
    assert_true(s.duration_ms >= 0.0)
  }
  // Two failed card charges before the one that succeeds.
  let charges = spans.filter(fn(s) { s.name == "POST /v1/charges" })
  assert_eq(charges.length(), 3)
  assert_eq(charges.filter(fn(s) { s.is_error }).length(), 2)
  let (_, ok) = checkout_trace(43, T0)
  assert_false(ok.iter().any(fn(s) { s.is_error }))
}

///|
test "random walk keeps its spikes and dropout" {
  let (xs, ys) = random_walk(200000, end_ms=T0)
  assert_eq(xs.length(), 200000)
  assert_eq(xs[xs.length() - 1], T0)
  assert_eq(xs[1] - xs[0], 1000.0)
  assert_true(ys.iter().any(fn(y) { y.is_nan() }))
  let mut max = 0.0
  for y in ys {
    if !y.is_nan() {
      max = max.max(y)
    }
  }
  assert_true(max > 300.0)
}

///|
test "profile is folded stacks summing to the sample count" {
  let folded = checkout_profile(samples=5000)
  let root = @O11y.profile_from_folded(folded)
  assert_eq(root.value, 5000.0)
  assert_true(@O11y.profile_depth(root) >= 8)
}

///|
fn fresh(live~ : Bool = true) -> Playground {
  Playground::new(now_ms=T0, live~, walk_size=100000)
}

///|
test "startup fills five minutes of history and opens a failed trace" {
  let m = fresh()
  assert_eq(m.traffic.length(), 3000)
  assert_eq(m.latency.length(), 3000)
  assert_eq(m.cpu.length(), 3000)
  assert_true(m.logs.length() > 1000)
  assert_eq(m.walk.length(), 100000)
  assert_true(m.traffic_chart.following())
  let (x0, x1) = m.traffic_chart.viewport()
  assert_true(x1 - x0 <= WINDOW_MS)
  // The incident 2 minutes ago produced failed traces; the newest is open
  // with its deepest failed span selected.
  match m.trace_id {
    Some(id) => assert_true(m.trace_failed(id))
    None => fail("no trace open")
  }
  assert_true(m.span_id is Some(_))
}

///|
test "ticks append while live and stop while paused" {
  let m = fresh()
  assert_true(m.update(Tick(T0 + 1000.0)))
  assert_eq(m.traffic.length(), 3010)
  ignore(m.update(ToggleLive))
  assert_false(m.update(Tick(T0 + 5000.0)))
  assert_eq(m.traffic.length(), 3010)
  // Resuming backfills the gap.
  ignore(m.update(ToggleLive))
  ignore(m.update(Tick(T0 + 5000.0)))
  assert_eq(m.traffic.length(), 3050)
}

///|
test "zoom, pan and hover are shared by the three service charts" {
  let m = fresh()
  ignore(m.update(ChartZoomBy(Latency, 2.0)))
  assert_false(m.traffic_chart.following())
  assert_false(m.cpu_chart.following())
  assert_eq(m.traffic_chart.viewport(), m.cpu_chart.viewport())
  assert_true(m.walk_chart.following())
  let plot = m.chart_rect(Cpu)
  ignore(m.update(ChartInput(Cpu, pointer(Move, plot.x + plot.w / 2.0, 50.0))))
  assert_true(m.traffic_chart.cursor_index() >= 0)
  assert_eq(m.traffic_chart.cursor_index(), m.latency_chart.cursor_index())
  // Leaving the plot area clears the cursor everywhere.
  ignore(m.update(ChartInput(Cpu, pointer(Move, 2.0, 50.0))))
  assert_eq(m.cpu_chart.cursor_index(), -1)
  // Leaving the canvas clears it too; legend hover focuses one series.
  ignore(m.update(ChartInput(Cpu, pointer(Move, plot.x + plot.w / 2.0, 50.0))))
  ignore(m.update(ChartInput(Traffic, pointer(Leave, 0.0, 0.0))))
  assert_eq(m.latency_chart.cursor_index(), -1)
  // Drag on one chart pans the group; Shift+drag brushes a range.
  let (a0, _) = m.cpu_chart.viewport()
  let x = plot.x + plot.w / 2.0
  ignore(m.update(ChartInput(Traffic, pointer(Down, x, 50.0, pressed=true))))
  ignore(
    m.update(ChartInput(Traffic, pointer(Move, x + 60.0, 50.0, pressed=true))),
  )
  ignore(m.update(ChartInput(Traffic, pointer(Up, x + 60.0, 50.0))))
  let (a1, a1_end) = m.cpu_chart.viewport()
  assert_true(a1 < a0)
  let shift = @UiHostCore.InputModifiers::{
    ..@UiHostCore.InputModifiers::none(),
    shift: true,
  }
  ignore(
    m.update(
      ChartInput(
        Latency,
        pointer(Down, plot.x + 10.0, 50.0, pressed=true, mods=shift),
      ),
    ),
  )
  ignore(
    m.update(
      ChartInput(
        Latency,
        pointer(Move, plot.x + 110.0, 50.0, pressed=true, mods=shift),
      ),
    ),
  )
  ignore(
    m.update(ChartInput(Latency, pointer(Up, plot.x + 110.0, 50.0, mods=shift))),
  )
  let (b0, b1) = m.traffic_chart.viewport()
  assert_true(b1 - b0 < a1_end - a1)
  // Backspace steps back to the dragged window.
  ignore(m.update(ChartInput(Cpu, key("Backspace"))))
  assert_eq(m.traffic_chart.viewport().0, a1)
  assert_true(m.gestures > 0)
  ignore(m.update(FocusSeries(Latency, Some(2))))
  assert_eq(m.latency_chart.focus(), Some(2))
  ignore(m.update(FocusSeries(Latency, None)))
  assert_eq(m.latency_chart.focus(), None)
  ignore(m.update(ResetZoom))
  assert_true(m.cpu_chart.following())
}

///|
test "log level chips and query filter the page" {
  let m = fresh()
  ignore(m.update(ToggleLevel(Debug)))
  assert_false(m.level_shown(Debug))
  assert_true(m.level_shown(Info))
  assert_false(m.log_rows().iter().any(fn(e) { e.level == Debug }))
  ignore(m.update(SetLogQuery("payment")))
  let rows = m.log_rows()
  assert_true(rows.length() > 0)
  assert_true(
    rows
    .iter()
    .all(fn(e) {
      e.message.contains("payment") || e.service.contains("payment")
    }),
  )
  // Re-enabling the only hidden level clears the level filter.
  ignore(m.update(ToggleLevel(Debug)))
  assert_eq(m.log_levels, [])
  ignore(m.update(SelectLog(0)))
  assert_true(m.selected_log() is Some(_))
  ignore(m.update(SelectLog(0)))
  assert_true(m.selected_log() is None)
}

///|
test "opening a trace from a log line switches to the waterfall" {
  let m = fresh()
  let traced = m.logs
    .query(@O11y.LogFilter::all())
    .iter()
    .find_first(fn(e) { e.trace_id != "" })
    .unwrap()
  ignore(m.update(OpenTrace(traced.trace_id)))
  assert_eq(m.tab, Traces)
  assert_eq(m.trace_id, Some(traced.trace_id))
  let rows_open = @O11y.TraceModel::from_spans(m.selected_spans()).row_count()
  let root = m.trace_root(traced.trace_id).unwrap()
  ignore(m.update(ToggleSpan(root.span_id)))
  let folded = @O11y.TraceModel::from_spans(
    m.selected_spans(),
    collapsed=m.collapsed,
  ).row_count()
  assert_true(folded < rows_open)
  assert_eq(m.waterfall.model().row_count(), folded)
  // Brushing the overview strip zooms the waterfall; Esc on the rows resets.
  let ov_w = m.full_chart_width()
  ignore(
    m.update(TraceOverviewInput(pointer(Down, ov_w * 0.25, 10.0, pressed=true))),
  )
  ignore(
    m.update(TraceOverviewInput(pointer(Move, ov_w * 0.5, 10.0, pressed=true))),
  )
  ignore(m.update(TraceOverviewInput(pointer(Up, ov_w * 0.5, 10.0))))
  assert_true(m.waterfall.zoomed())
  ignore(m.update(TraceInput(key("Escape"))))
  assert_false(m.waterfall.zoomed())
  ignore(m.update(ToggleErrorsOnly))
  assert_true(m.trace_summaries().iter().all(fn(s) { s.is_error }))
}

///|
fn pointer(
  phase : @UiHostCore.PointerPhase,
  x : Double,
  y : Double,
  pressed~ : Bool = false,
  mods~ : @UiHostCore.InputModifiers = @UiHostCore.InputModifiers::none(),
) -> @UiHostCore.InputEvent {
  Pointer({ phase, x, y, button: 0, pressed, clicks: 1, mods, time_ms: 0.0, })
}

///|
fn key(name : String) -> @UiHostCore.InputEvent {
  Key({
    key: name,
    down: true,
    repeat: false,
    mods: @UiHostCore.InputModifiers::none(),
  })
}

///|
test "mounted playground renders every page headlessly" {
  let (host, root) = @UiNativeTesting.mount_root(
    playground_app(now_ms=T0, walk_size=100000),
    (),
    setup_session=fn(mock, sess) {
      @UiNativeTesting.register_canvas_view(mock, sess)
    },
  )
  assert_true(host.node_by_testid("page-metrics") is Some(_))
  assert_true(host.node_by_testid("panel-traffic") is Some(_))
  host.click(host.node_by_testid("latency-heat").unwrap())
  assert_true(root.model().latency_heatmap)
  host.click(host.node_by_testid("legend-cpu-0").unwrap())
  assert_false(root.model().cpu_chart.series()[0].show)
  for tab in [Logs, Traces, Profiles, Analysis, Metrics] {
    root.send(SelectTab(tab))
    root.flush()
    assert_true(host.node_by_testid("page-" + tab.id()) is Some(_))
  }
  host.click(host.node_by_testid("scheme").unwrap())
  assert_false(root.model().dark)
  host.click(host.node_by_testid("live").unwrap())
  assert_false(root.model().live)
  root.send(SelectTab(Profiles))
  root.flush()
  host.click(host.node_by_testid("top-fn-0").unwrap())
  assert_true(host.node_by_testid("flame-match") is Some(_))
  root.dispose()
}

///|
test "hover tooltip card mounts and unmounts with the pointer" {
  let (host, root) = @UiNativeTesting.mount_root(
    playground_app(now_ms=T0, walk_size=100000),
    (),
    setup_session=fn(mock, sess) {
      @UiNativeTesting.register_canvas_view(mock, sess)
    },
  )
  let m = root.model()
  let plot = m.chart_rect(Traffic)
  let canvas = host.node_by_testid("chart-traffic-plot").unwrap()
  let parent_children = fn() {
    // The zstack holding the chart layers.
    let mut found = -1
    for id in 0..<4000 {
      if host.children_of(id).contains(canvas) {
        found = host.children_of(id).length()
        break
      }
    }
    found
  }
  assert_eq(parent_children(), 2)
  root.send(ChartInput(Traffic, pointer(Move, plot.x + plot.w / 2.0, 50.0)))
  root.flush()
  assert_true(host.node_by_testid("chart-traffic-tooltip") is Some(_))
  assert_eq(parent_children(), 3)
  root.send(ChartInput(Traffic, pointer(Leave, 0.0, 0.0)))
  root.flush()
  assert_true(host.node_by_testid("chart-traffic-tooltip") is None)
  assert_eq(parent_children(), 2)
  root.dispose()
}

///|
test "a phone-width window stacks the panels in one column" {
  let (host, root) = @UiNativeTesting.mount_root(
    playground_app(now_ms=T0, walk_size=100000, width=411.0, height=914.0),
    (),
    viewport_w=411.0,
    viewport_h=914.0,
    setup_session=fn(mock, sess) {
      @UiNativeTesting.register_canvas_view(mock, sess)
    },
  )
  let m = root.model()
  assert_true(m.compact())
  assert_eq(m.half_chart_width(), m.full_chart_width())
  let frame = fn(id : String) {
    host.frame_of(host.node_by_testid(id).unwrap()).unwrap()
  }
  let pairs = [("panel-traffic", "panel-latency"), ("panel-cpu", "panel-walk")]
  for p in pairs {
    let (a, b) = p
    assert_eq(frame(a).x, frame(b).x)
    assert_true(frame(b).y > frame(a).y)
    assert_true(frame(a).w <= 411.0 - 40.0)
  }
  root.send(SelectTab(Analysis))
  root.flush()
  assert_eq(frame("panel-services").x, frame("panel-slowest").x)
  assert_true(frame("panel-slowest").y > frame("panel-services").y)
  assert_true(frame("panel-services").w <= 411.0 - 40.0)
  root.dispose()
}

///|
test "a desktop-width window keeps the panels side by side" {
  let m = Playground::new(now_ms=T0, walk_size=100000)
  assert_false(m.compact())
  assert_true(m.half_chart_width() < m.full_chart_width() / 2.0)
}
