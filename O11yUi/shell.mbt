///|
/// Component shells mounting `O11y` engines onto `ui:custom:canvas`.
///
/// Gesture wiring: when callbacks are supplied, the canvas node carries
/// `pan_enabled` / `zoom_enabled` host props and `pan_*` / `zoom` event
/// handlers (the same props the UiNative `pan`/`on_zoom` helpers set).
/// The host interactive view supplies PointerDown/Move/Up, hover tracking,
/// pinch (`magnifyWithEvent:`) and Cmd+wheel zoom for custom views, and
/// the reconciler's pan recognizer re-emits them as pan gestures — so
/// drag-pan and pinch/Cmd-wheel zoom work on the canvas node today.
/// TEA apps that need Msg dispatch can instead wrap the returned node
/// with `@UiNative.pan` / `@UiNative.on_zoom` (see examples/o11y_demo).

///|

///|
fn decode_xy_csv(raw : String) -> (Double, Double)? {
  let parts : Array[StringView] = []
  for part in raw.split(",") {
    parts.push(part)
  }
  if parts.length() >= 2 {
    match
      (
        @UiHostCore.parse_double_wire(parts[0]),
        @UiHostCore.parse_double_wire(parts[1]),
      ) {
      (Some(x), Some(y)) => Some((x, y))
      _ => None
    }
  } else {
    None
  }
}

///|
fn[Msg, R] o11y_canvas_node(
  batch : Bytes,
  width : Double,
  height : Double,
  id~ : String = "",
  on_click~ : (() -> Unit)? = None,
  on_pan_start~ : ((@UiHostCore.PanGesture) -> Unit)? = None,
  on_pan_move~ : ((@UiHostCore.PanGesture) -> Unit)? = None,
  on_pan_end~ : ((@UiHostCore.PanGesture) -> Unit)? = None,
  on_zoom~ : ((@UiHostCore.ZoomGesture) -> Unit)? = None,
  on_pointer_move~ : ((Double, Double) -> Unit)? = None,
  on_pointer_down_msg~ : ((Double, Double) -> Msg?)? = None,
) -> @Ui.ViewNode[Msg, R] {
  let wi = width.round().to_int().max(1)
  let hi = height.round().to_int().max(1)
  let mut b : @Ui.ViewBuilder[Msg, R] = @Ui.ViewBuilder::make(
    "ui:custom:canvas",
  )
  b = b.prop_num("width", wi.to_double()).prop_num("height", hi.to_double())
  b = b.prop_bytes("batch", batch)
  if !id.is_empty() {
    b = b.prop_str("id", id)
  }
  match on_click {
    Some(cb) =>
      b = b.on_ex("click", fn(_) {
        cb()
        None
      })
    None => ()
  }
  let any_pan = on_pan_start is Some(_) ||
    on_pan_move is Some(_) ||
    on_pan_end is Some(_)
  if any_pan {
    b = b.prop_bool("pan_enabled", true)
  }
  match on_pan_start {
    Some(cb) =>
      b = b.on_ex("pan_start", fn(ev) {
        match @UiHostCore.PanGesture::decode(ev.value()) {
          Some(g) => {
            cb(g)
            None
          }
          None => None
        }
      })
    None => ()
  }
  match on_pan_move {
    Some(cb) =>
      b = b.on_ex("pan_move", fn(ev) {
        match @UiHostCore.PanGesture::decode(ev.value()) {
          Some(g) => {
            cb(g)
            None
          }
          None => None
        }
      })
    None => ()
  }
  match on_pan_end {
    Some(cb) =>
      b = b.on_ex("pan_end", fn(ev) {
        match @UiHostCore.PanGesture::decode(ev.value()) {
          Some(g) => {
            cb(g)
            None
          }
          None => None
        }
      })
    None => ()
  }
  match on_pointer_move {
    Some(cb) =>
      b = b.on_ex("pointermove", fn(ev) {
        let parts : Array[StringView] = []
        for part in ev.value().split(",") {
          parts.push(part)
        }
        if parts.length() >= 2 {
          match
            (
              @UiHostCore.parse_double_wire(parts[0]),
              @UiHostCore.parse_double_wire(parts[1]),
            ) {
            (Some(x), Some(y)) => {
              cb(x, y)
              None
            }
            _ => None
          }
        } else {
          None
        }
      })
    None => ()
  }
  match on_pointer_down_msg {
    Some(cb) =>
      b = b.on_ex("pointerdown", fn(ev) {
        match decode_xy_csv(ev.value()) {
          Some((x, y)) => cb(x, y)
          None => None
        }
      })
    None => ()
  }
  match on_zoom {
    Some(cb) => {
      b = b.prop_bool("zoom_enabled", true)
      b = b.on_ex("zoom", fn(ev) {
        match @UiHostCore.ZoomGesture::decode(ev.value()) {
          Some(g) => {
            cb(g)
            None
          }
          None => None
        }
      })
    }
    None => ()
  }
  b.to_node()
}

///|
/// Bare canvas node for the time-series chart (no layout wrapper), for
/// hosts that attach their own gesture wrappers (e.g. `@UiNative.pan` /
/// `@UiNative.on_zoom` in TEA apps) directly to the canvas node.
pub fn[Msg, R] time_series_canvas(
  engine : @o11y.ChartEngine,
  width~ : Double = 640.0,
  height~ : Double = 240.0,
  theme~ : @o11y.ChartTheme = @o11y.ChartTheme::default(),
  on_click~ : (() -> Unit)? = None,
  on_pan_start~ : ((@UiHostCore.PanGesture) -> Unit)? = None,
  on_pan_move~ : ((@UiHostCore.PanGesture) -> Unit)? = None,
  on_pan_end~ : ((@UiHostCore.PanGesture) -> Unit)? = None,
  on_zoom~ : ((@UiHostCore.ZoomGesture) -> Unit)? = None,
  on_pointer_move~ : ((Double, Double) -> Unit)? = None,
  id~ : String = "o11y-time-series-chart",
) -> @Ui.ViewNode[Msg, R] {
  engine.sync_follow()
  let rect : @chart.PlotRect = {
    x: 44.0,
    y: 8.0,
    w: (width - 52.0).max(20.0),
    h: (height - 32.0).max(20.0),
  }
  engine.set_width_px(rect.w.round().to_int().max(1))
  let batch = @o11y.render_merged(engine, rect, theme~)
  o11y_canvas_node(
    batch.to_bytes(),
    width,
    height,
    id=id + "-canvas",
    on_click~,
    on_pan_start~,
    on_pan_move~,
    on_pan_end~,
    on_zoom~,
    on_pointer_move~,
  )
}

///|
/// Live time-series chart: engine frame → merged plot+overlay HDB1 batch
/// on one canvas node, wrapped in a fixed-size card.
pub fn[Msg, R] time_series_chart(
  engine : @o11y.ChartEngine,
  width~ : Double = 640.0,
  height~ : Double = 240.0,
  theme~ : @o11y.ChartTheme = @o11y.ChartTheme::default(),
  on_click~ : (() -> Unit)? = None,
  on_pan_start~ : ((@UiHostCore.PanGesture) -> Unit)? = None,
  on_pan_move~ : ((@UiHostCore.PanGesture) -> Unit)? = None,
  on_pan_end~ : ((@UiHostCore.PanGesture) -> Unit)? = None,
  on_zoom~ : ((@UiHostCore.ZoomGesture) -> Unit)? = None,
  on_pointer_move~ : ((Double, Double) -> Unit)? = None,
  id~ : String = "o11y-time-series-chart",
) -> @Ui.ViewNode[Msg, R] {
  let canvas = time_series_canvas(
    engine,
    width~,
    height~,
    theme~,
    on_click~,
    on_pan_start~,
    on_pan_move~,
    on_pan_end~,
    on_zoom~,
    on_pointer_move~,
    id~,
  )
  @UiKitReactive.comp_col(
    id~,
    class="overflow-hidden rounded-md bg-canvas shrink-0",
    width=Some(width),
    height=Some(height),
    children=[canvas],
  )
}

///|
/// Heatmap chart over `[x0, x1]` epoch-ms window.
pub fn[Msg, R] heatmap_chart(
  store : @o11y.HeatmapStore,
  x0 : Double,
  x1 : Double,
  width~ : Double = 640.0,
  height~ : Double = 200.0,
  percentiles~ : Array[Double] = [0.5, 0.99],
  bg~ : @color.Color = @color.Color::rgba(r=24, g=24, b=27, a=255),
  id~ : String = "o11y-heatmap",
) -> @Ui.ViewNode[Msg, R] {
  let rect : @chart.PlotRect = {
    x: 36.0,
    y: 8.0,
    w: (width - 44.0).max(20.0),
    h: (height - 28.0).max(20.0),
  }
  let batch = @o11y.render_heatmap(store, rect, { x0, x1, percentiles, }, bg~)
  let canvas = o11y_canvas_node(
    batch.to_bytes(),
    width,
    height,
    id=id + "-canvas",
  )
  @UiKitReactive.comp_col(
    id~,
    class="overflow-hidden rounded-md bg-canvas shrink-0",
    width=Some(width),
    height=Some(height),
    children=[canvas],
  )
}

///|
/// Flame graph chart: layout height derives from profile depth.
pub fn[Msg, R] flame_graph_chart(
  root : @o11y.ProfileNode,
  width~ : Double = 640.0,
  row_h~ : Double = 16.0,
  highlight~ : String = "",
  palette~ : Array[@color.Color] = [],
  id~ : String = "o11y-flame-graph",
) -> @Ui.ViewNode[Msg, R] {
  let depth = @o11y.profile_depth(root)
  let height = (depth.to_double() * row_h + 8.0).max(24.0)
  let frames = @o11y.flame_layout(root, width, rect_y=4.0, row_h~)
  let rect : @chart.PlotRect = { x: 0.0, y: 0.0, w: width, h: height, }
  let batch = @o11y.render_flame(frames, rect, palette~, highlight~)
  let canvas = o11y_canvas_node(
    batch.to_bytes(),
    width,
    height,
    id=id + "-canvas",
  )
  @UiKitReactive.comp_col(
    id~,
    class="overflow-hidden rounded-md bg-canvas shrink-0",
    width=Some(width),
    height=Some(height),
    children=[canvas],
  )
}

///|
/// Trace waterfall chart showing a row window.
pub fn[Msg, R] trace_waterfall_chart(
  model : @o11y.TraceModel,
  width~ : Double = 640.0,
  label_width~ : Double = 180.0,
  row_height~ : Double = 18.0,
  first_row~ : Int32 = 0,
  row_count~ : Int32 = 12,
  selected_id~ : String? = None,
  right_gutter~ : Double = 64.0,
  segmented~ : Bool = true,
  on_toggle~ : ((String) -> Msg?)? = None,
  on_select~ : ((String) -> Msg?)? = None,
  id~ : String = "o11y-waterfall",
) -> @Ui.ViewNode[Msg, R] {
  let height = row_count.to_double() * row_height + 30.0
  let rect : @chart.PlotRect = {
    x: 0.0,
    y: 4.0,
    w: width,
    h: (height - 8.0).max(16.0),
  }
  let batch = @o11y.render_waterfall(
    model,
    rect,
    label_width~,
    row_height~,
    first_row~,
    row_count~,
    selected_id~,
    right_gutter~,
    segmented~,
  )
  let rows = model.rows()
  let on_down : ((Double, Double) -> Msg?)? = match (on_toggle, on_select) {
    (None, None) => None
    _ =>
      Some(fn(x, y) {
        // Canvas-local hit test: minimap strip is 22px at the top
        // (rect.y=4 + minimap 18 + gap 4); rows follow at row_height.
        let rel_y = y - 26.0
        let rel_row = (rel_y / row_height).floor().to_int()
        let idx = first_row + rel_row
        if rel_y < 0.0 || idx < 0 || idx >= rows.length() {
          None
        } else {
          let row = rows[idx]
          let indent = row.depth.to_double() * 12.0
          let in_chevron = row.has_children && x < indent + 16.0
          if in_chevron {
            match on_toggle {
              Some(cb) => cb(row.span_id)
              None =>
                match on_select {
                  Some(cb) => cb(row.span_id)
                  None => None
                }
            }
          } else {
            match on_select {
              Some(cb) => cb(row.span_id)
              None =>
                match on_toggle {
                  Some(cb) => cb(row.span_id)
                  None => None
                }
            }
          }
        }
      })
  }
  let canvas = o11y_canvas_node(
    batch.to_bytes(),
    width,
    height,
    id=id + "-canvas",
    on_pointer_down_msg=on_down,
  )
  @UiKitReactive.comp_col(
    id~,
    class="overflow-hidden rounded-md bg-canvas shrink-0",
    width=Some(width),
    height=Some(height),
    children=[canvas],
  )
}

///|
/// Simple categorical bar chart (`(label, value)` entries), rendered as
/// HDB1 rects with value labels above and category labels below.
/// Negative values are clamped to the baseline.
pub fn[Msg, R] bar_chart(
  entries : Array[(String, Double)],
  width~ : Double = 480.0,
  height~ : Double = 120.0,
  palette~ : Array[@color.Color] = [],
  bg~ : @color.Color = @color.Color::rgba(r=24, g=24, b=27, a=255),
  id~ : String = "o11y-bar-chart",
) -> @Ui.ViewNode[Msg, R] {
  let rect : @chart.PlotRect = {
    x: 0.0,
    y: 14.0,
    w: width,
    h: (height - 28.0).max(16.0),
  }
  let b = @o11y.render_bars(entries, rect, palette~, bg~)
  let canvas = o11y_canvas_node(b.to_bytes(), width, height, id=id + "-canvas")
  @UiKitReactive.comp_col(
    id~,
    class="overflow-hidden rounded-md bg-canvas shrink-0",
    width=Some(width),
    height=Some(height),
    children=[canvas],
  )
}

///|
/// Stacked log-volume histogram over `[t0, t1]` epoch ms.
pub fn[Msg, R] log_volume_chart(
  store : @o11y.LogStore,
  t0 : Double,
  t1 : Double,
  width~ : Double = 640.0,
  height~ : Double = 140.0,
  bucket_count~ : Int32 = 48,
  filter~ : @o11y.LogFilter = @o11y.LogFilter::all(),
  bg~ : @color.Color = @color.Color::rgba(r=24, g=24, b=27, a=255),
  id~ : String = "o11y-log-volume",
) -> @Ui.ViewNode[Msg, R] {
  let rect : @chart.PlotRect = {
    x: 36.0,
    y: 8.0,
    w: (width - 44.0).max(20.0),
    h: (height - 28.0).max(20.0),
  }
  let batch = @o11y.render_log_volume(
    store,
    rect,
    t0,
    t1,
    bucket_count~,
    filter~,
    bg~,
  )
  let canvas = o11y_canvas_node(
    batch.to_bytes(),
    width,
    height,
    id=id + "-canvas",
  )
  @UiKitReactive.comp_col(
    id~,
    class="overflow-hidden rounded-md bg-canvas shrink-0",
    width=Some(width),
    height=Some(height),
    children=[canvas],
  )
}

///|
/// Bare canvas node that fills its container (flex-grown, no fixed
/// width/height/batch props). The host must call `sync_o11y_canvas`
/// after layout (e.g. from an after-flush hook) to push a batch built
/// at the node's actual frame size. Lookup is by `testid`.
pub fn[Msg, R] fill_canvas_node(testid : String) -> @Ui.ViewNode[Msg, R] {
  let b : @Ui.ViewBuilder[Msg, R] = @Ui.ViewBuilder::make("ui:custom:canvas")
  b
  .prop_str("testid", testid)
  .prop_str("class", "flex-1 min-w-0 w-full h-full")
  .to_node()
}

///|
/// Size the canvas node `id` is drawn at: its laid-out frame, else what the
/// host reports in the canvas `stats` reply. Hosts that leave layout to the
/// platform (the browser lays DOM canvases out) never give the node a
/// frame, but their canvas still knows its size. `None` while the node
/// has no size anywhere (not laid out yet, panel hidden).
pub fn[Node] o11y_canvas_size(
  session : @UiHost.UiHostSession[Node],
  id : Int32,
) -> (Double, Double)? {
  guard session.get_node(id) is Some(live) && !live.disposed else {
    return None
  }
  match live.last_frame {
    Some(r) if r.w > 0.0 && r.h > 0.0 => return Some((r.w, r.h))
    _ => ()
  }
  match session.run_op("stats", target_id=id) {
    Ok(Str(json)) => @UiCanvas.canvas_stats_size(json)
    _ => None
  }
}

///|
/// Rebuild the batch for the canvas node identified by `testid` at its
/// current size (`o11y_canvas_size`) and push it via the `set_batch` op.
/// No-ops when the node is not mounted or has no size yet (the common
/// case when its panel is inactive).
pub fn[Node] sync_o11y_canvas(
  session : @UiHost.UiHostSession[Node],
  testid : String,
  build : (Double, Double) -> Bytes,
) -> Unit {
  guard session.find_node_by_testid(testid) is Some(id) else { return }
  guard o11y_canvas_size(session, id) is Some((w, h)) else { return }
  ignore(session.run_op("set_batch", target_id=id, arg=Bytes(build(w, h))))
}

///|
fn log_time_label(ms : Double) -> String {
  let rem = (ms % 1000.0).round().to_int().max(0).min(999)
  let ms_part = if rem < 10 {
    "00\{rem}"
  } else if rem < 100 {
    "0\{rem}"
  } else {
    "\{rem}"
  }
  @o11y.format_time_clock(ms) + "." + ms_part
}

///|
fn level_bar_class(level : @o11y.LogLevel) -> String {
  match level {
    Error => "bg-red-500"
    Warn => "bg-amber-500"
    Info => "bg-emerald-500"
    Debug => "bg-sky-500"
  }
}

///|
fn level_text_class(level : @o11y.LogLevel) -> String {
  match level {
    Error => "text-red-600"
    Warn => "text-amber-600"
    Info => "text-emerald-600"
    Debug => "text-sky-600"
  }
}

///|
/// Virtual-window log list (pure view rows, no canvas): severity bar,
/// time / level / service / message columns, optional selection and
/// per-row expansion detail. Caller windows entries (see
/// `@o11y.log_window` / `LogStore::recent`) for large sets.
pub fn[Msg, R] log_list(
  entries : Array[@o11y.LogEntry],
  width~ : Double = 640.0,
  row_height~ : Double = 22.0,
  selected_index~ : Int32? = None,
  expanded_index~ : Int32? = None,
  on_select~ : ((Int32) -> Msg?)? = None,
  id~ : String = "o11y-log-list",
) -> @Ui.ViewNode[Msg, R] {
  let rows : Array[@Ui.ViewNode[Msg, R]] = []
  let mut i = 0
  while i < entries.length() {
    let e = entries[i]
    let is_selected = selected_index == Some(i)
    let row_cls = "w-full flex flex-row items-center gap-2 px-2 rounded shrink-0 " +
      (if is_selected {
        "bg-secondary text-secondary-foreground"
      } else {
        "hover:bg-muted"
      })
    let mut b : @Ui.ViewBuilder[Msg, R] = @Ui.ViewBuilder::make("ui:row_button")
    b = b.prop_str("class", row_cls)
    b = b.prop_num("height", row_height)
    match on_select {
      Some(cb) => {
        let idx = i
        b = b.on_ex("click", fn(_) { cb(idx) })
      }
      None => ()
    }
    let time_text = @UiKitReactive.comp_text(
      log_time_label(e.time_ms),
      class="w-[92px] shrink-0 text-[11px] font-mono text-muted-foreground",
    )
    let level_text = @UiKitReactive.comp_text(
      e.level.label().to_upper(),
      class="w-[52px] shrink-0 text-[11px] font-mono font-bold " +
        level_text_class(e.level),
    )
    let service_text = @UiKitReactive.comp_text(
      e.service,
      class="w-[110px] shrink-0 text-[11px] font-mono truncate",
    )
    let msg_text = @UiKitReactive.comp_text(
      e.message,
      class="flex-1 min-w-0 text-[11px] font-mono truncate",
    )
    let bar = @UiKitReactive.comp_col(
      class="w-[3px] self-stretch shrink-0 rounded " + level_bar_class(e.level),
      width=Some(3.0),
    )
    rows.push(b.children([bar, time_text, level_text, service_text, msg_text]))
    if expanded_index == Some(i) {
      rows.push(
        @UiKitReactive.comp_col(class="w-full px-3 py-1.5 gap-0.5 shrink-0", children=[
          @UiKitReactive.comp_text(
            e.message,
            class="text-[11px] font-mono break-all",
          ),
          @UiKitReactive.comp_text(
            "service=\{e.service} trace_id=\{e.trace_id}",
            class="text-[10px] font-mono text-muted-foreground",
          ),
        ]),
      )
    }
    i = i + 1
  }
  @UiKitReactive.comp_col(
    id~,
    class="shrink-0 gap-0.5",
    width=if width > 0.0 { Some(width) } else { None },
    children=rows,
  )
}

///|
/// Trace list (pure view rows): trace id, root span, services, span
/// count, duration, status. Clicking a row asks the host to open the
/// trace detail (e.g. via `on_select` returning a Msg).
pub fn[Msg, R] trace_list(
  traces : Array[@o11y.TraceSummary],
  width~ : Double = 760.0,
  row_height~ : Double = 24.0,
  selected_trace_id~ : String? = None,
  on_select~ : ((String) -> Msg?)? = None,
  max_rows~ : Int32 = 8,
  id~ : String = "o11y-trace-list",
) -> @Ui.ViewNode[Msg, R] {
  let header_cls = "text-[10px] font-bold uppercase tracking-wider text-muted-foreground"
  let header = @UiKitReactive.comp_row(class="w-full px-2 pb-1 shrink-0", children=[
    @UiKitReactive.comp_text(
      "Trace ID",
      class="w-[96px] shrink-0 " + header_cls,
    ),
    @UiKitReactive.comp_text("Root Span", class="flex-1 min-w-0 " + header_cls),
    @UiKitReactive.comp_text(
      "Services",
      class="w-[150px] shrink-0 " + header_cls,
    ),
    @UiKitReactive.comp_text(
      "Spans",
      class="w-[44px] shrink-0 text-right " + header_cls,
    ),
    @UiKitReactive.comp_text(
      "Duration",
      class="w-[76px] shrink-0 text-right " + header_cls,
    ),
    @UiKitReactive.comp_text(
      "Status",
      class="w-[56px] shrink-0 text-right " + header_cls,
    ),
  ])
  let rows : Array[@Ui.ViewNode[Msg, R]] = [header]
  let mut i = 0
  let limit = traces.length().min(max_rows.max(0))
  while i < limit {
    let tr = traces[i]
    let is_selected = selected_trace_id == Some(tr.trace_id)
    let row_cls = "w-full flex flex-row items-center gap-2 px-2 rounded shrink-0 " +
      (if is_selected {
        "bg-secondary text-secondary-foreground"
      } else {
        "hover:bg-muted"
      })
    let mut b : @Ui.ViewBuilder[Msg, R] = @Ui.ViewBuilder::make("ui:row_button")
    b = b.prop_str("class", row_cls).prop_num("height", row_height)
    match on_select {
      Some(cb) => {
        let tid = tr.trace_id
        b = b.on_ex("click", fn(_) { cb(tid) })
      }
      None => ()
    }
    let services_text = tr.services.join(" · ")
    let status_text = if tr.is_error { "Error" } else { "OK" }
    let status_cls = "text-[10px] font-bold px-1.5 py-0.5 rounded " +
      (if tr.is_error {
        "bg-red-100 text-red-700"
      } else {
        "bg-emerald-100 text-emerald-700"
      })
    rows.push(
      b.children([
        @UiKitReactive.comp_text(
          tr.trace_id,
          class="w-[96px] shrink-0 text-[11px] font-mono text-amber-600 truncate",
        ),
        @UiKitReactive.comp_text(
          tr.root_name,
          class="flex-1 min-w-0 text-[11px] font-semibold truncate",
        ),
        @UiKitReactive.comp_text(
          services_text,
          class="w-[150px] shrink-0 text-[11px] font-mono text-muted-foreground truncate",
        ),
        @UiKitReactive.comp_text(
          tr.span_count.to_string(),
          class="w-[44px] shrink-0 text-[11px] font-mono text-right",
        ),
        @UiKitReactive.comp_text(
          @o11y.format_value(tr.duration_ms, unit="ms"),
          class="w-[76px] shrink-0 text-[11px] font-mono text-right",
        ),
        @UiKitReactive.comp_text(
          status_text,
          class="w-[56px] shrink-0 text-center " + status_cls,
        ),
      ]),
    )
    i = i + 1
  }
  @UiKitReactive.comp_col(
    id~,
    class="shrink-0 gap-0.5",
    width=if width > 0.0 { Some(width) } else { None },
    children=rows,
  )
}
