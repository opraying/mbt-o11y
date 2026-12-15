///|
fn dump_contains_canvas(vn : @Ui.ViewNode[Unit, @Ui.NoEnv]) -> Bool {
  let sb = StringBuilder()
  fn walk(n : @Ui.VNode[Unit], sb : StringBuilder) -> Unit {
    match n {
      Element(tag~, children~, ..) => {
        sb.write_string(tag)
        sb.write_string("\n")
        for c in children {
          walk(c, sb)
        }
      }
      Fragment(children) =>
        for c in children {
          walk(c, sb)
        }
      Child(cm) => {
        sb.write_string("child:")
        sb.write_string(cm.comp_name)
      }
      _ => ()
    }
  }
  walk(vn.to_vnode(), sb)
  sb.to_string().contains("ui:custom:canvas")
}

///|
test "shell components mount engines onto canvas nodes" {
  let store = @o11y.TimeSeriesStore::new(series=1)
  store.set_data([0.0, 1000.0, 2000.0], [[1.0, 5.0, 2.0]])
  let eng = @o11y.ChartEngine::new(["v"])
  eng.attach(store)
  let ts = @shell.time_series_chart(eng, width=320.0, height=120.0)
  assert_true(dump_contains_canvas(ts))
  // Interactive: the overlay canvas takes the host input stream.
  let ts_g = @shell.time_series_chart(
    eng,
    width=320.0,
    height=120.0,
    on_change=Some(fn() { None }),
  )
  assert_true(dump_contains_canvas(ts_g))
  assert_true(dump_string(ts_g).contains("horizontal"))
}

///|
fn sample_spans() -> Array[@o11y.Span] {
  [
    {
      span_id: "a1",
      trace_id: "t1",
      parent_id: None,
      name: "POST /checkout",
      service: "api-gateway",
      start_ms: 0.0,
      duration_ms: 200.0,
      is_error: false,
      events: [],
    },
    {
      span_id: "a2",
      trace_id: "t1",
      parent_id: Some("a1"),
      name: "processPayment",
      service: "payment-svc",
      start_ms: 80.0,
      duration_ms: 60.0,
      is_error: true,
      events: [],
    },
  ]
}

///|
fn move_to(x : Double, y : Double) -> @UiHostCore.InputEvent {
  Pointer({
    phase: Move,
    x,
    y,
    button: 0,
    pressed: false,
    clicks: 0,
    mods: @UiHostCore.InputModifiers::none(),
    time_ms: 0.0,
  })
}

///|
test "interactive waterfall: hover readout card, overview brush zooms the rows" {
  let model = @o11y.TraceModel::from_spans(sample_spans())
  let view = @o11y.WaterfallView::new(
    model,
    label_width=120.0,
    right_gutter=40.0,
  )
  let rect = @shell.waterfall_rect(view, 480.0)
  // Hover the second row: a pointer-anchored span card appears.
  let y = view.axis_height + view.row_height * 1.5
  assert_eq(view.handle_input(move_to(300.0, y), rect), Redraw)
  assert_eq(view.hover_row(), Some(1))
  let node : @Ui.ViewNode[Unit, @Ui.NoEnv] = @shell.trace_waterfall_view(
    view,
    width=480.0,
    id="wf",
  )
  let s = dump_string(node)
  assert_true(s.contains("wf-tooltip"))
  assert_true(s.contains("processPayment"))
  assert_true(s.contains("payment-svc"))
  // Brushing the overview's first half zooms the waterfall to it.
  let ov = @o11y.waterfall_overview_rect(
    480.0, @shell.waterfall_overview_height,
  )
  let press = fn(
    phase : @UiHostCore.PointerPhase,
    x : Double,
  ) -> @UiHostCore.InputEvent {
    Pointer({
      phase,
      x,
      y: 10.0,
      button: 0,
      pressed: phase != Up,
      clicks: 1,
      mods: @UiHostCore.InputModifiers::none(),
      time_ms: 0.0,
    })
  }
  ignore(view.handle_overview_input(press(Down, 0.0), ov))
  ignore(view.handle_overview_input(press(Move, 240.0), ov))
  assert_true(view.handle_overview_input(press(Up, 240.0), ov))
  assert_eq(view.time_range(), (0.0, 100.0))
  assert_true(view.zoomed())
  // Clicking a row selects its span.
  let click = fn(phase : @UiHostCore.PointerPhase) -> @UiHostCore.InputEvent {
    Pointer({
      phase,
      x: 300.0,
      y,
      button: 0,
      pressed: phase == Down,
      clicks: 1,
      mods: @UiHostCore.InputModifiers::none(),
      time_ms: 0.0,
    })
  }
  ignore(view.handle_input(click(Down), rect))
  assert_eq(view.handle_input(click(Up), rect), Select("a2"))
}

///|
test "interactive flame graph zooms into a clicked frame" {
  let root = @o11y.profile_from_folded("main;a;b 30\nmain;c 70\n")
  let view = @o11y.FlameView::new(root)
  let rect = @shell.flame_rect(view, 400.0)
  // Root, then main; depth 2: "a" covers the first 30 %, "c" the rest.
  let y = 4.0 + view.row_h * 2.5
  ignore(view.handle_input(move_to(60.0, y), rect))
  match view.tooltip() {
    Some(t) => assert_eq(t.header, "a")
    None => fail("no flame readout")
  }
  let at = fn(phase : @UiHostCore.PointerPhase) -> @UiHostCore.InputEvent {
    Pointer({
      phase,
      x: 60.0,
      y,
      button: 0,
      pressed: phase == Down,
      clicks: 1,
      mods: @UiHostCore.InputModifiers::none(),
      time_ms: 0.0,
    })
  }
  ignore(view.handle_input(at(Down), rect))
  assert_eq(view.handle_input(at(Up), rect), Pick("a"))
  let (lo, hi) = view.range()
  assert_true(lo.abs() < 1.0e-9 && (hi - 0.3).abs() < 0.01)
  let node : @Ui.ViewNode[Unit, @Ui.NoEnv] = @shell.flame_view_chart(
    view,
    width=400.0,
  )
  assert_true(dump_contains_canvas(node))
}

///|
test "bar_chart mounts onto canvas node" {
  let bar = @shell.bar_chart(
    [("error", 3.0), ("warn", 12.0), ("info", 40.0)],
    width=300.0,
    height=110.0,
  )
  assert_true(dump_contains_canvas(bar))
}

///|
fn dump_string(vn : @Ui.ViewNode[Unit, @Ui.NoEnv]) -> String {
  let sb = StringBuilder()
  fn walk(n : @Ui.VNode[Unit], sb : StringBuilder) -> Unit {
    match n {
      Element(tag~, props~, children~, ..) => {
        sb.write_string(tag)
        sb.write_string("\n")
        for p in props {
          match p.1 {
            Str(s) => {
              sb.write_string(s)
              sb.write_string("\n")
            }
            _ => ()
          }
        }
        for c in children {
          walk(c, sb)
        }
      }
      Text(t) => {
        sb.write_string(t)
        sb.write_string("\n")
      }
      Fragment(children) =>
        for c in children {
          walk(c, sb)
        }
      Child(cm) => {
        sb.write_string(cm.comp_name)
        sb.write_string("\n")
      }
      _ => ()
    }
  }
  walk(vn.to_vnode(), sb)
  sb.to_string()
}

///|
test "log_list and trace_list render rows with selection affordances" {
  let store = @o11y.LogStore::new()
  store.append({
    time_ms: 3661001.0,
    level: @o11y.LogLevel::Error,
    message: "card declined: insufficient_funds",
    service: "payment-svc",
    trace_id: "abc123",
  })
  store.append({
    time_ms: 3660000.0,
    level: @o11y.LogLevel::Info,
    message: "charging card amount=129.00",
    service: "payment-svc",
    trace_id: "abc123",
  })
  let recent = store.recent(count=10)
  let list = @shell.log_list(
    recent,
    width=640.0,
    selected_index=Some(0),
    expanded_index=Some(0),
  )
  let s = dump_string(list)
  assert_true(s.contains("ERROR"))
  assert_true(s.contains("payment-svc"))
  assert_true(s.contains("card declined"))
  assert_true(s.contains("01:01:01.001"))
  let spans : Array[@o11y.Span] = [
    {
      span_id: "a1",
      trace_id: "afb1d1d1db",
      parent_id: None,
      name: "POST /checkout",
      service: "api-gateway",
      start_ms: 0.0,
      duration_ms: 203.0,
      is_error: true,
      events: [],
    },
    {
      span_id: "a2",
      trace_id: "afb1d1d1db",
      parent_id: Some("a1"),
      name: "processPayment",
      service: "payment-svc",
      start_ms: 80.0,
      duration_ms: 57.0,
      is_error: true,
      events: [],
    },
  ]
  let traces = @o11y.summarize_traces(spans)
  let tl = @shell.trace_list(
    traces,
    width=760.0,
    selected_trace_id=Some("afb1d1d1db"),
  )
  let s2 = dump_string(tl)
  assert_true(s2.contains("afb1d1d1db"))
  assert_true(s2.contains("POST /checkout"))
  assert_true(s2.contains("Error"))
}

///|
/// A `ui:custom:canvas` stand-in laid out by the platform: it never gets a
/// UiHost frame, but its `stats` reply carries the size it is drawn at
/// (like the browser's CSS box), and it records every `set_batch` size.
fn define_platform_laid_out_canvas(
  session : @UiHost.UiHostSession[Int32],
  host : @HostTesting.MockNativeHost,
  size : Ref[(Double, Double)],
  pushed : Array[Int32],
) -> Unit {
  session.define_view(
    "canvas",
    @UiHostCore.HostCustomViewSpec::make(
      create=fn() { host.alloc_custom_node("canvas") },
      run_command=fn(_id, name, arg) {
        match (name, arg) {
          ("stats", _) => {
            let (w, h) = size.val
            Ok(
              Str(
                "{\"backend\":\"platform\",\"width\":\{w},\"height\":\{h},\"scale\":1,\"ops\":0,\"renders\":0}",
              ),
            )
          }
          ("set_batch", Bytes(bs)) => {
            pushed.push(bs.length())
            Ok(Num(1.0))
          }
          _ => Err("unknown canvas command: \{name}")
        }
      },
    ),
  )
}

///|
test "sync_o11y_canvas sizes from canvas stats when there is no layout frame" {
  let host = @HostTesting.MockNativeHost::new()
  let session = @UiHost.UiHostSession::new(
    host.host_ops(),
    use_engine_layout=false,
  )
  let size : Ref[(Double, Double)] = { val: (0.0, 0.0), }
  let pushed : Array[Int32] = []
  define_platform_laid_out_canvas(session, host, size, pushed)
  session.begin_batch()
  let root = session.root_node().id
  let canvas = session.create_node(Custom("canvas"))
  session.set_raw_prop(canvas, "testid", Str("o11y-fill"))
  session.insert_before(root, canvas)
  session.end_batch()
  match session.get_node(canvas) {
    Some(live) => assert_true(live.last_frame is None)
    None => fail("canvas node missing")
  }
  let built : Array[(Double, Double)] = []
  let build = fn(w : Double, h : Double) -> Bytes {
    built.push((w, h))
    b"HDB1"
  }
  // Not sized by the platform yet: nothing is built or pushed.
  @shell.sync_o11y_canvas(session, "o11y-fill", build)
  assert_eq(built.length(), 0)
  assert_eq(pushed.length(), 0)
  // The platform laid it out at 412 x 180: the batch is built at that size.
  size.val = (412.0, 180.0)
  assert_eq(@shell.o11y_canvas_size(session, canvas), Some((412.0, 180.0)))
  @shell.sync_o11y_canvas(session, "o11y-fill", build)
  assert_eq(built, [(412.0, 180.0)])
  assert_eq(pushed, [4])
  // Unknown testid: no-op.
  @shell.sync_o11y_canvas(session, "missing", build)
  assert_eq(built.length(), 1)
  session.dispose()
}

///|
test "sync_o11y_canvas prefers the layout frame when the session lays out" {
  let host = @HostTesting.MockNativeHost::new()
  let session = @UiHost.UiHostSession::new(host.host_ops())
  let size : Ref[(Double, Double)] = { val: (999.0, 999.0), }
  let pushed : Array[Int32] = []
  define_platform_laid_out_canvas(session, host, size, pushed)
  session.begin_batch()
  let root = session.root_node().id
  let canvas = session.create_node(Custom("canvas"))
  session.set_class(canvas, "w-[300px] h-[120px]")
  session.set_raw_prop(canvas, "testid", Str("o11y-framed"))
  session.insert_before(root, canvas)
  session.end_batch()
  let built : Array[(Double, Double)] = []
  @shell.sync_o11y_canvas(session, "o11y-framed", fn(w, h) {
    built.push((w, h))
    b"HDB1"
  })
  assert_eq(built, [(300.0, 120.0)])
  session.dispose()
}

///|
test "log_list colors levels with LogLevel::color" {
  let rows : Array[@o11y.LogEntry] = [
    { time_ms: 0.0, level: Info, message: "ok", service: "api", trace_id: "", },
    {
      time_ms: 0.5,
      level: Warn,
      message: "slow",
      service: "api",
      trace_id: "",
    },
    {
      time_ms: 1.0,
      level: Error,
      message: "boom",
      service: "api",
      trace_id: "",
    },
  ]
  let s = dump_string(@shell.log_list(rows, width=400.0))
  assert_true(
    s.contains("bg-[" + @o11y.LogLevel::Info.color().to_hex_lower() + "]"),
  )
  assert_true(s.contains("text-blue-700 dark:text-blue-400"))
  assert_true(s.contains("text-amber-800 dark:text-amber-300"))
  assert_true(s.contains("text-red-700 dark:text-red-400"))
  assert_true(@o11y.LogLevel::Info.color().to_hex_lower().has_prefix("#"))
}

///|
fn long_trace(n : Int32) -> Array[@o11y.Span] {
  let spans : Array[@o11y.Span] = [
    {
      span_id: "root",
      trace_id: "t",
      parent_id: None,
      name: "job",
      service: "batch",
      start_ms: 0.0,
      duration_ms: n.to_double() * 2.0,
      is_error: false,
      events: [],
    },
  ]
  for i in 0..<n {
    spans.push({
      span_id: "s\{i}",
      trace_id: "t",
      parent_id: Some("root"),
      name: "step \{i}",
      service: if i % 3 == 0 {
        "db"
      } else {
        "worker"
      },
      start_ms: i.to_double() * 2.0,
      duration_ms: 1.5,
      is_error: i == n - 1,
      events: [],
    })
  }
  spans
}

///|
test "long traces scroll inside the waterfall and hover reuses the rows batch" {
  let model = @o11y.TraceModel::from_spans(long_trace(5000))
  let view = @o11y.WaterfallView::new(model, label_width=120.0, max_rows=20)
  let rect = @shell.waterfall_rect(view, 480.0)
  assert_true(view.scrollable())
  assert_eq(view.visible_rows(), 20)
  assert_eq(rect.h, view.axis_height + 20.0 * view.row_height + 4.0)
  let theme = @o11y.ChartTheme::default()
  let rows0 = view.render_rows_bytes(rect, theme)
  // Hover only redraws the thin hover layer: same rows batch.
  let y = view.axis_height + view.row_height * 3.5
  ignore(view.handle_input(move_to(300.0, y), rect))
  assert_eq(view.hover_row(), Some(3))
  assert_true(view.render_rows_bytes(rect, theme) == rows0)
  // Plain wheel down by five rows scrolls; hover follows the content.
  let wheel = fn(dy : Double) -> @UiHostCore.InputEvent {
    Wheel({
      x: 300.0,
      y,
      dx: 0.0,
      dy,
      precise: true,
      momentum: false,
      phase: Move,
      mods: @UiHostCore.InputModifiers::none(),
      time_ms: 0.0,
    })
  }
  assert_eq(view.handle_input(wheel(-5.0 * view.row_height), rect), Redraw)
  assert_eq(view.first_row(), 5)
  assert_eq(view.hover_row(), Some(8))
  assert_true(view.render_rows_bytes(rect, theme) != rows0)
  // Scrolling clamps at both ends.
  ignore(view.handle_input(wheel(100.0 * view.row_height), rect))
  assert_eq(view.first_row(), 0)
  // Revealing the failed last span scrolls to the bottom.
  view.reveal_row(model.row_count() - 1)
  assert_eq(view.first_row(), model.row_count() - 20)
  // The overview stays one lane-per-pixel batch however long the trace.
  let ov = @o11y.waterfall_overview_rect(
    480.0, @shell.waterfall_overview_height,
  )
  let lanes = @UiCanvas.draw_batch_decode(
    view.render_overview_lanes_bytes(ov, theme),
  ).unwrap()
  assert_true(lanes.length() < 2000)
}
