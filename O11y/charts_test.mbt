///|
test "flame folded parse, layout widths sum to root, search, top functions" {
  let root = @o11y.profile_from_folded(
    "main;parse;lex 30\nmain;parse;eval 20\nmain;render;draw 50\nmain;render;layout 10\n",
  )
  assert_eq(root.value, 110.0)
  // Children of root: just "main".
  assert_eq(root.children.length(), 1)
  assert_eq(root.children[0].name, "main")
  assert_true(@o11y.profile_depth(root) >= 3)
  @o11y.sort_profile(root)
  let frames = @o11y.flame_layout(root, 1100.0, rect_y=0.0, row_h=16.0)
  // Root frame spans full width; child widths partition the parent.
  assert_eq(frames[0].w, 1100.0)
  assert_eq(frames[0].name, "all")
  let mut main_w = 0.0
  for f in frames {
    if f.name == "main" {
      main_w = f.w
    }
  }
  assert_eq(main_w, 1100.0)
  // Depth increases downwards.
  let mut saw_depth2 = false
  for f in frames {
    if f.depth == 2 && f.y == 32.0 {
      saw_depth2 = true
    }
  }
  assert_true(saw_depth2)
  // Search: "draw" subtree value.
  assert_eq(@o11y.matched_value(root, "draw"), 50.0)
  assert_eq(@o11y.matched_value(root, "parse"), 50.0)
  assert_eq(@o11y.matched_value(root, ""), 110.0)
  let top = @o11y.top_functions(root, limit=3)
  assert_eq(top.length(), 3)
  assert_eq(top[0].0, "draw")
  assert_eq(top[0].1, 50.0)
  // Render with highlight produces a valid batch.
  let rect : @charts.PlotRect = { x: 0.0, y: 0.0, w: 1100.0, h: 64.0, }
  let b = @o11y.render_flame(frames, rect, highlight="draw")
  let bytes = b.to_bytes()
  assert_true(@UiCanvas.draw_batch_is_hdb1(bytes))
  assert_true(@UiCanvas.draw_batch_decode(bytes).unwrap().length() >= 5)
}

///|
test "waterfall model rows, self time, critical path, render window" {
  let spans : Array[@o11y.Span] = [
    {
      span_id: "a",
      trace_id: "t1",
      parent_id: None,
      name: "POST /checkout",
      service: "frontend",
      start_ms: 0.0,
      duration_ms: 100.0,
      is_error: false,
      events: [],
    },
    {
      span_id: "b",
      trace_id: "t1",
      parent_id: Some("a"),
      name: "Charge",
      service: "payment",
      start_ms: 10.0,
      duration_ms: 60.0,
      is_error: true,
      events: [{ offset_ms: 30.0, name: "exception", is_error: true, }],
    },
    {
      span_id: "c",
      trace_id: "t1",
      parent_id: Some("b"),
      name: "db.query",
      service: "db",
      start_ms: 20.0,
      duration_ms: 20.0,
      is_error: false,
      events: [],
    },
    {
      span_id: "d",
      trace_id: "t1",
      parent_id: Some("a"),
      name: "render",
      service: "frontend",
      start_ms: 75.0,
      duration_ms: 15.0,
      is_error: false,
      events: [],
    },
  ]
  let model = @o11y.TraceModel::from_spans(spans)
  assert_eq(model.row_count(), 4)
  let rows = model.rows()
  // Pre-order: a, b, c, d.
  assert_eq(rows[0].span_id, "a")
  assert_eq(rows[1].span_id, "b")
  assert_eq(rows[2].span_id, "c")
  assert_eq(rows[2].depth, 2)
  // Self times: a = 100-(60+15)=25, b = 60-20=40, c = 20.
  assert_eq(rows[0].self_ms, 25.0)
  assert_eq(rows[1].self_ms, 40.0)
  assert_eq(rows[2].self_ms, 20.0)
  // Critical path follows longest child: a -> b -> c.
  assert_true(rows[0].on_critical_path)
  assert_true(rows[1].on_critical_path)
  assert_true(rows[2].on_critical_path)
  assert_true(!rows[3].on_critical_path)
  let (t0, t1) = model.extent()
  assert_eq(t0, 0.0)
  assert_eq(t1, 100.0)
  // Render only a window of rows; batch must stay valid HDB1.
  let rect : @charts.PlotRect = { x: 0.0, y: 0.0, w: 400.0, h: 80.0, }
  let b = @o11y.render_waterfall(
    model,
    rect,
    label_width=120.0,
    row_height=20.0,
    first_row=1,
    row_count=2,
    selected_id=Some("b"),
  )
  let bytes = b.to_bytes()
  assert_true(@UiCanvas.draw_batch_is_hdb1(bytes))
  assert_true(@UiCanvas.draw_batch_decode(bytes).unwrap().length() > 8)
}

///|
test "log store query, counts, histogram sums, render HDB1" {
  let store = @o11y.LogStore::new(max_entries=1000)
  let mut i = 0
  while i < 100 {
    let level = match i % 10 {
      0 => @o11y.LogLevel::Error
      1 | 2 => @o11y.LogLevel::Warn
      _ => @o11y.LogLevel::Info
    }
    store.append({
      time_ms: i.to_double() * 1000.0,
      level,
      message: "event \{i}",
      service: if i % 3 == 0 {
        "payment"
      } else {
        "api"
      },
      trace_id: "t-\{i}",
    })
    i = i + 1
  }
  assert_eq(store.length(), 100)
  let counts = store.level_counts(@o11y.LogFilter::all())
  assert_eq(counts[3].1, 10)
  assert_eq(counts[2].1, 20)
  let errs = store.query({
    ..@o11y.LogFilter::all(),
    levels: [@o11y.LogLevel::Error],
  })
  assert_eq(errs.length(), 10)
  let pay = store.query({ ..@o11y.LogFilter::all(), text: "PAYMENT", })
  assert_eq(pay.length(), 34)
  let buckets = store.histogram(0.0, 100000.0, bucket_count=10)
  assert_eq(buckets.length(), 10)
  let mut total = 0
  for b in buckets {
    total = total + b.total()
  }
  assert_eq(total, 100)
  assert_eq(buckets[0].error, 1)
  let rect : @charts.PlotRect = { x: 0.0, y: 0.0, w: 400.0, h: 120.0, }
  let b = @o11y.render_log_volume(store, rect, 0.0, 100000.0, bucket_count=10)
  let bytes = b.to_bytes()
  assert_true(@UiCanvas.draw_batch_is_hdb1(bytes))
  assert_true(@UiCanvas.draw_batch_decode(bytes).unwrap().length() > 25)
}

///|
test "summarize_traces groups roots/services/errors; collapse hides children" {
  let mk = fn(
    id : String,
    tid : String,
    pid : String?,
    name : String,
    svc : String,
    start : Double,
    dur : Double,
    err : Bool,
  ) -> @o11y.Span {
    {
      span_id: id,
      trace_id: tid,
      parent_id: pid,
      name,
      service: svc,
      start_ms: start,
      duration_ms: dur,
      is_error: err,
      events: [],
    }
  }
  let spans : Array[@o11y.Span] = [
    mk(
      "a1",
      "trace-a",
      None,
      "POST /checkout",
      "api-gateway",
      0.0,
      200.0,
      false,
    ),
    mk("a2", "trace-a", Some("a1"), "charge", "payment-svc", 50.0, 80.0, true),
    mk(
      "b1",
      "trace-b",
      None,
      "ingest.export_batch",
      "ingest",
      1000.0,
      20.0,
      false,
    ),
  ]
  let sums = @o11y.summarize_traces(spans)
  assert_eq(sums.length(), 2)
  assert_eq(sums[0].trace_id, "trace-a")
  assert_eq(sums[0].root_name, "POST /checkout")
  assert_eq(sums[0].span_count, 2)
  assert_eq(sums[0].duration_ms, 200.0)
  assert_true(sums[0].is_error)
  assert_eq(sums[0].services.length(), 2)
  assert_eq(sums[1].root_service, "ingest")
  assert_true(!sums[1].is_error)
  // Collapsed parent hides its children from rows.
  let model = @o11y.TraceModel::from_spans(spans, collapsed=["a1"])
  assert_eq(model.row_count(), 2)
  assert_true(model.rows()[0].has_children)
  assert_true(model.rows()[0].ancestor_lines.length() == 0)
  let full = @o11y.TraceModel::from_spans(spans)
  assert_eq(full.row_count(), 3)
  assert_eq(full.rows()[1].ancestor_lines.length(), 1)
  // LogStore.recent is newest-first.
  let store = @o11y.LogStore::new()
  store.append({
    time_ms: 10.0,
    level: @o11y.LogLevel::Info,
    message: "first",
    service: "svc",
    trace_id: "t",
  })
  store.append({
    time_ms: 20.0,
    level: @o11y.LogLevel::Error,
    message: "second",
    trace_id: "t",
    service: "svc",
  })
  let rec = store.recent(count=1)
  assert_eq(rec.length(), 1)
  assert_eq(rec[0].message, "second")
}

///|
test "flame labels truncate with an ellipsis instead of vanishing" {
  let name = "pricing.(*Client).Quote"
  assert_eq(@o11y.flame_label(name, 400.0), name)
  assert_eq(@o11y.flame_label(name, 60.0), "pricing.…")
  assert_eq(@o11y.flame_label(name, 20.0), "")
}
