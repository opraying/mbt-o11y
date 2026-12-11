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
  // Gesture callbacks present: node still builds (props/events attached).
  let ts_g = @shell.time_series_chart(
    eng,
    width=320.0,
    height=120.0,
    on_pan_move=Some(fn(_) { () }),
    on_zoom=Some(fn(_) { () }),
  )
  assert_true(dump_contains_canvas(ts_g))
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
