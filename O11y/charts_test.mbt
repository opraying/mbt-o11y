///|
test "heatmap store buckets, percentiles, exemplars, render HDB1" {
  let hs = @o11y.HeatmapStore::new(
    step_ms=1000.0,
    min=1.0,
    max=1000.0,
    buckets=10,
  )
  // Column 0 (t in [0,1000)): values spread over log buckets.
  let mut i = 0
  while i < 100 {
    hs.add(i.to_double() * 10.0, 1.0 + (i % 10).to_double() * 100.0)
    i = i + 1
  }
  assert_eq(hs.column_total(0L), 100)
  assert_true(hs.bucket_count(0L, 0) > 0)
  // A second mode around 10ms in column 5.
  let mut j = 0
  while j < 50 {
    hs.add(5000.0 + j.to_double(), 10.0)
    j = j + 1
  }
  let p50 = hs.percentile(5L, 0.5).unwrap()
  assert_true(p50 >= 5.0 && p50 <= 30.0)
  let p99 = hs.percentile(5L, 0.99).unwrap()
  assert_true(p99 >= p50)
  assert_true(hs.percentile(999L, 0.5) is None)
  // Exemplar: error wins over non-error in same cell, newest otherwise.
  hs.add_exemplar({ time: 5000.0, value: 10.0, id: "err-1", is_error: true, })
  hs.add_exemplar({ time: 5100.0, value: 10.0, id: "ok-1", is_error: false, })
  assert_eq(hs.exemplar_at(5L, hs.bucket_of(10.0)).unwrap().id, "err-1")
  // Dense neighbouring columns so percentile lines connect.
  let mut c = 0
  while c < 5 {
    let mut k2 = 0
    while k2 < 20 {
      hs.add(c.to_double() * 1000.0 + k2.to_double(), 40.0 + k2.to_double())
      k2 = k2 + 1
    }
    c = c + 1
  }
  // Render over both columns.
  let rect : @chart.PlotRect = { x: 0.0, y: 0.0, w: 200.0, h: 100.0, }
  let b = @o11y.render_heatmap(hs, rect, {
    x0: 0.0,
    x1: 10000.0,
    percentiles: [0.5, 0.99],
  })
  let bytes = b.to_bytes()
  assert_true(@UiCanvas.draw_batch_is_hdb1(bytes))
  assert_true(@UiCanvas.draw_batch_decode(bytes).unwrap().length() > 15)
}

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
  let rect : @chart.PlotRect = { x: 0.0, y: 0.0, w: 1100.0, h: 64.0, }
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
  let rect : @chart.PlotRect = { x: 0.0, y: 0.0, w: 400.0, h: 80.0, }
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
  let rect : @chart.PlotRect = { x: 0.0, y: 0.0, w: 400.0, h: 120.0, }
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
test "day-scale time labels are calendar dates (UTC)" {
  assert_eq(@o11y.format_date_short(0.0), "Jan 01")
  assert_eq(@o11y.format_date_short(1797253500000.0), "Dec 14")
  assert_eq(@o11y.format_date_short(1709251140000.0), "Feb 29")
  assert_eq(@o11y.format_date_short(-43200000.0), "Dec 31")
  // A multi-week viewport renders date tick labels, not day offsets.
  let store = @o11y.TimeSeriesStore::new(series=1)
  let xs : Array[Double] = []
  let ys : Array[Double] = []
  for i in 0..<500 {
    xs.push(1793491200000.0 + i.to_double() * 3600000.0)
    ys.push((i % 7).to_double())
  }
  store.set_data(xs, [ys])
  let eng = @o11y.ChartEngine::new(["v"])
  eng.attach(store)
  let rect : @chart.PlotRect = { x: 44.0, y: 8.0, w: 600.0, h: 160.0, }
  let texts = batch_texts(@o11y.render_plot(eng, rect).to_bytes())
  assert_true(texts.iter().any(fn(t) { t.has_prefix("Nov ") }))
  assert_false(texts.iter().any(fn(t) { t.has_prefix("d+") }))
}

///|
fn batch_texts(bytes : Bytes) -> Array[String] {
  let out : Array[String] = []
  for cmd in @UiCanvas.draw_batch_decode(bytes).unwrap() {
    match cmd {
      DrawText(text, _, _, _, _, _, _, _, _, _) => out.push(text)
      _ => ()
    }
  }
  out
}

///|
test "flame labels truncate with an ellipsis instead of vanishing" {
  let name = "pricing.(*Client).Quote"
  assert_eq(@o11y.flame_label(name, 400.0), name)
  assert_eq(@o11y.flame_label(name, 60.0), "pricing.…")
  assert_eq(@o11y.flame_label(name, 20.0), "")
}

///|
test "area wash is one gradient band inside the plot, fading towards the baseline" {
  let rect : @chart.PlotRect = { x: 40.0, y: 10.0, w: 400.0, h: 200.0, }
  let n = 1600
  let fx : Array[Double] = []
  let fy : Array[Double] = []
  for i in 0..<n {
    let t = i.to_double() / (n - 1).to_double()
    fx.push(t)
    fy.push(0.5 + 0.4 * @math.sin(t * 37.0) * @math.cos(t * 5.0))
  }
  let out = @UiCanvas.DrawBatchBuilder::new()
  @o11y.emit_area_wash(out, rect, fx, fy, @color.Color::from_rgb_hex(0x1A83DBU))
  let cmds = @UiCanvas.draw_batch_decode(out.to_bytes()).unwrap()
  assert_eq(cmds.length(), 1)
  match cmds[0] {
    FillBand(x0, dx, tops, bots, LinearGradient(_, y0, _, y1, stops)) => {
      assert_true(y0 < y1)
      assert_eq(y1, rect.y + rect.h)
      assert_true(stops[0].a > stops[stops.length() - 1].a)
      assert_true(stops[0].a <= @o11y.AREA_FILL_START + 0.001)
      assert_true(x0 >= rect.x)
      assert_true(x0 + dx * (tops.length() - 1).to_double() <= rect.x + rect.w)
      for i, y in tops {
        assert_true(y >= rect.y - 5.0 && y <= rect.y + rect.h + 0.001)
        assert_eq(bots[i], rect.y + rect.h)
      }
    }
    _ => fail("expected one gradient FillBand")
  }
  // Lowered for hosts without paths: rect spans, brighter at the top.
  let lowered = @UiCanvas.lower_draw_batch(cmds)
  let mut top_alpha = 0.0
  let mut bottom_alpha = 1.0
  for c in lowered {
    match c {
      FillRect(_, y, _, h, _, _, _, a) =>
        if y + h >= rect.y + rect.h - 1.001 {
          bottom_alpha = bottom_alpha.min(a)
        } else if y < rect.y + 60.0 {
          top_alpha = top_alpha.max(a)
        }
      _ => fail("lowered wash emits only rects")
    }
  }
  assert_true(top_alpha > bottom_alpha)
}

///|
test "tooltip card lists every visible series and flips at the right edge" {
  let st = @o11y.TimeSeriesStore::new(series=2)
  st.set_data([0.0, 1000.0, 2000.0], [[1.0, 2.0, 3.0], [3.0, 2.0, 1.0]])
  let eng = @o11y.ChartEngine::new(["a", "b"], mark=Area)
  eng.attach(st)
  let rect : @chart.PlotRect = { x: 40.0, y: 8.0, w: 300.0, h: 120.0, }
  let card_x = fn(frac : Double) -> Double raise {
    eng.move_cursor_to_frac(frac)
    let cmds = @UiCanvas.draw_batch_decode(
      @o11y.render_overlay(eng, rect).to_bytes(),
    ).unwrap()
    let mut x = -1.0
    let mut labels = 0
    for c in cmds {
      match c {
        StrokeRoundRect(cx, _, _, _, _, _, _, _, _, _, _) => x = cx
        DrawText(t, _, _, _, _, _, _, _, _, _) if t == "a" || t == "b" =>
          labels = labels + 1
        _ => ()
      }
    }
    assert_eq(labels, 2)
    x
  }
  let left = card_x(0.1)
  let right = card_x(0.95)
  // The cursor snaps to the first / last sample: the card sits right of the
  // first and flips to the left of the last.
  assert_true(left > rect.x + 10.0)
  assert_true(right < rect.x + rect.w - 12.0 - 40.0)
  // Focusing a series keeps both rows but dims the other one.
  eng.set_focus(Some(1))
  assert_eq(eng.focus(), Some(1))
  eng.set_focus(None)
  assert_eq(eng.focus(), None)
}

///|
test "a chart scrolled into history keeps its plot while data streams in" {
  let st = @o11y.TimeSeriesStore::new(series=1)
  for i in 0..<2000 {
    st.append(i.to_double() * 1000.0, [(i % 37).to_double()])
  }
  let e = @o11y.ChartEngine::new(["v"])
  e.attach(st)
  let rect : @chart.PlotRect = { x: 40.0, y: 8.0, w: 400.0, h: 160.0, }
  let theme = @o11y.ChartTheme::default()
  // Following: every append moves the window and re-renders.
  let live0 = e.plot_batch(rect, theme)
  st.append(2000000.0, [5.0])
  e.sync_follow()
  assert_true(e.plot_batch(rect, theme) != live0)
  // Panned into the past: appends beyond the window leave it alone...
  e.set_range(200000.0, 600000.0)
  let past = e.plot_batch(rect, theme)
  for i in 0..<50 {
    st.append(2001000.0 + i.to_double() * 1000.0, [9.0])
  }
  e.sync_follow()
  assert_true(e.plot_batch(rect, theme) == past)
  // ...and a rewrite of the data does not.
  let xs : Array[Double] = []
  let ys : Array[Double] = []
  for i in 0..<2000 {
    xs.push(i.to_double() * 1000.0)
    ys.push((i % 11).to_double())
  }
  st.set_data(xs, [ys])
  assert_true(e.plot_batch(rect, theme) != past)
}

///|
test "dense traces render as one column band whose size follows the plot width" {
  let rect : @chart.PlotRect = { x: 40.0, y: 10.0, w: 300.0, h: 120.0, }
  let st = @o11y.TimeSeriesStore::new(series=1)
  let xs : Array[Double] = []
  let ys : Array[Double] = []
  for i in 0..<200000 {
    xs.push(i.to_double())
    ys.push(@math.sin(i.to_double() * 0.001) * 50.0 + (i % 13).to_double())
  }
  st.set_data(xs, [ys])
  let e = @o11y.ChartEngine::new(["v"])
  e.attach(st)
  e.set_width_px(300)
  let cmds = @UiCanvas.draw_batch_decode(
    e.plot_batch(rect, @o11y.ChartTheme::default()),
  ).unwrap()
  let mut bands = 0
  for c in cmds {
    match c {
      FillBand(x0, dx, tops, bots, Solid(_, _, _, _)) => {
        bands = bands + 1
        // One sample per pixel column, whatever the sample count.
        assert_eq(dx, 1.0)
        assert_eq(tops.length(), bots.length())
        assert_true(tops.length() <= 301)
        assert_true(x0 >= rect.x)
        assert_true(x0 + (tops.length() - 1).to_double() <= rect.x + rect.w)
      }
      FillPath(_, _, Solid(_, _, _, _)) => fail("dense line drawn as a path")
      _ => ()
    }
  }
  assert_eq(bands, 1)
}

///|
test "heatmap batches are memoized until new observations arrive" {
  let h = @o11y.HeatmapStore::new(step_ms=1000.0, min=1.0, max=1000.0)
  for i in 0..<600 {
    h.add(i.to_double() * 100.0, 10.0 + (i % 50).to_double())
  }
  let rect : @chart.PlotRect = { x: 0.0, y: 0.0, w: 300.0, h: 100.0, }
  let view : @o11y.HeatmapView = { x0: 0.0, x1: 60000.0, percentiles: [0.5], }
  let a = h.render_bytes(rect, view)
  assert_true(h.render_bytes(rect, view) == a)
  h.add(59000.0, 900.0)
  assert_true(h.render_bytes(rect, view) != a)
}

///|
test "a sparse wash samples the trace curve at pixel-column centres" {
  let rect : @chart.PlotRect = { x: 40.0, y: 10.0, w: 300.0, h: 100.0, }
  // Five points: a rising line, smoothed by the monotone curve.
  let fx = [0.0, 0.25, 0.5, 0.75, 1.0]
  let fy = [0.0, 0.25, 0.5, 0.75, 1.0]
  let out = @UiCanvas.DrawBatchBuilder::new()
  @o11y.emit_area_wash(out, rect, fx, fy, @color.Color::from_rgb_hex(0x1A83DBU))
  let cmds = @UiCanvas.draw_batch_decode(out.to_bytes()).unwrap()
  assert_eq(cmds.length(), 1)
  guard cmds[0] is FillBand(x0, dx, tops, bots, LinearGradient(_, _, _, _, _)) else {
    fail("expected a gradient FillBand")
  }
  assert_eq(dx, 1.0)
  assert_eq(x0, rect.x + 0.5)
  assert_eq(tops.length(), 300)
  // y falls (rises on screen) monotonically from the baseline to the top.
  assert_true((tops[0] - (rect.y + rect.h)).abs() < 1.0)
  assert_true((tops[299] - rect.y).abs() < 1.0)
  for i in 1..<tops.length() {
    assert_true(tops[i] <= tops[i - 1] + 1.0e-6)
    assert_eq(bots[i], rect.y + rect.h)
  }
}

///|
test "the heatmap keeps the newest max_columns columns and prunes in batches" {
  let h = @o11y.HeatmapStore::new(step_ms=1000.0, max_columns=16)
  for c in 0..<100 {
    h.add(c.to_double() * 1000.0 + 10.0, 50.0)
  }
  // The newest 16 columns are always there; nothing older than twice that.
  for c in 84..<100 {
    assert_true(h.column_total(c.to_int64()) == 1)
  }
  assert_true(h.column_total(60L) == 0)
}
