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
/// with `@UiNative.pan` / `@UiNative.on_zoom` (see examples/playground).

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
fn[Msg, R] layered(
  layers : Array[@Ui.ViewNode[Msg, R]],
  width : Double,
  height : Double,
) -> @Ui.ViewNode[Msg, R] {
  @Ui.ViewBuilder::make("ui:zstack")
  .prop_str("class", "shrink-0 items-start")
  .prop_num("width", width)
  .prop_num("height", height)
  .children(layers)
}

///|
/// Height of the overview strip above an interactive waterfall.
pub let waterfall_overview_height : Double = 30.0

///|
/// Interactive trace waterfall: an overview strip (brush or drag the time
/// window, wheel / pinch zoom, double click for the whole trace) above the
/// span rows (hover readout, click to select, chevron to fold, drag pan,
/// Shift+drag brush, pinch / Cmd+wheel zoom, keys). Route the two input
/// streams to `view.handle_overview_input` / `view.handle_input` with
/// `waterfall_overview_rect` / `waterfall_rect`.
pub fn[Msg, R] trace_waterfall_view(
  view : @o11y.WaterfallView,
  width~ : Double = 640.0,
  theme~ : @chart.ChartTheme = @chart.ChartTheme::default(),
  selected_id~ : String? = None,
  on_input~ : ((@UiHostCore.InputEvent) -> Msg?)? = None,
  on_overview_input~ : ((@UiHostCore.InputEvent) -> Msg?)? = None,
  id~ : String = "o11y-waterfall",
) -> @Ui.ViewNode[Msg, R] {
  let height = view.height()
  let rect = waterfall_rect(view, width)
  let ov = @o11y.waterfall_overview_rect(width, waterfall_overview_height)
  // Span lanes are memoized; the window / brush layer redraws on input.
  let overview = layered(
    [
      @charts_ui.declarative_canvas(
        view.render_overview_lanes_bytes(ov, theme),
        width,
        waterfall_overview_height,
        id=id + "-overview-lanes",
      ),
      @charts_ui.declarative_canvas(
        view.render_overview_window(ov, theme).to_bytes(),
        width,
        waterfall_overview_height,
        id=id + "-overview",
        on_input=on_overview_input,
        wheel=All,
        cursor="ew-resize",
      ),
    ],
    width,
    waterfall_overview_height,
  )
  // Rows are memoized; hovering only re-encodes the thin hover layer.
  let layers : Array[@Ui.ViewNode[Msg, R]] = [
    @charts_ui.declarative_canvas(
      view.render_rows_bytes(rect, theme, selected_id~),
      width,
      height,
      id=id + "-rows",
    ),
    @charts_ui.declarative_canvas(
      view.render_hover(rect, theme).to_bytes(),
      width,
      height,
      id=id + "-canvas",
      on_input~,
      // Long traces scroll their rows with the plain wheel.
      wheel=if view.scrollable() { All } else { Horizontal },
      cursor="default",
    ),
  ]
  match view.tooltip() {
    Some(model) => layers.push(@charts_ui.tooltip_card(model, rect, id))
    None => ()
  }
  @UiKitAuthoring.comp_col(id~, class="gap-2 shrink-0", width=Some(width), children=[
    overview,
    layered(layers, width, height),
  ])
}

///|
/// Canvas rect of an interactive waterfall of `width`.
pub fn waterfall_rect(
  view : @o11y.WaterfallView,
  width : Double,
) -> @chart.PlotRect {
  { x: 0.0, y: 0.0, w: width, h: view.height(), }
}

///|
/// Interactive flame graph (click a frame to zoom into it, drag pan, pinch
/// / wheel zoom, double click or Esc for the whole profile, hover readout).
/// Route input to `view.handle_input(ev, flame_rect(view, width))`.
pub fn[Msg, R] flame_view_chart(
  view : @o11y.FlameView,
  width~ : Double = 640.0,
  theme~ : @chart.ChartTheme = @chart.ChartTheme::default(),
  highlight~ : String = "",
  on_input~ : ((@UiHostCore.InputEvent) -> Msg?)? = None,
  id~ : String = "o11y-flame",
) -> @Ui.ViewNode[Msg, R] {
  let rect = flame_rect(view, width)
  let layers : Array[@Ui.ViewNode[Msg, R]] = [
    @charts_ui.declarative_canvas(
      view.render(rect, theme, highlight~).to_bytes(),
      width,
      rect.h,
      id=id + "-canvas",
      on_input~,
      cursor="pointer",
    ),
  ]
  match view.tooltip() {
    Some(model) => layers.push(@charts_ui.tooltip_card(model, rect, id))
    None => ()
  }
  layered(layers, width, rect.h)
}

///|
pub fn flame_rect(view : @o11y.FlameView, width : Double) -> @chart.PlotRect {
  { x: 0.0, y: 0.0, w: width, h: view.height(), }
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
  let canvas = @charts_ui.declarative_canvas(
    batch.to_bytes(),
    width,
    height,
    id=id + "-canvas",
  )
  @UiKitAuthoring.comp_col(
    id~,
    class="overflow-hidden rounded-md shrink-0",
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
  let canvas = @charts_ui.declarative_canvas(
    batch.to_bytes(),
    width,
    height,
    id=id + "-canvas",
    on_pointer_down_msg=on_down,
  )
  @UiKitAuthoring.comp_col(
    id~,
    class="overflow-hidden rounded-md shrink-0",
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
  let canvas = @charts_ui.declarative_canvas(
    batch.to_bytes(),
    width,
    height,
    id=id + "-canvas",
  )
  @UiKitAuthoring.comp_col(
    id~,
    class="overflow-hidden rounded-md shrink-0",
    width=Some(width),
    height=Some(height),
    children=[canvas],
  )
}

///|
/// Declarative canvas node that fills its container and opts into native `"resize"`
/// events (`resize_enabled=true`), decoupling canvas apps from `UiHostSession`.
pub fn[Msg, R] fill_canvas_node(
  testid : String,
  on_resize~ : ((Double, Double) -> Msg?)? = None,
) -> @Ui.ViewNode[Msg, R] {
  let mut b : @Ui.ViewBuilder[Msg, R] = @Ui.ViewBuilder::make(
    "ui:custom:canvas",
  )
  b = b
    .prop_str("testid", testid)
    .prop_str("class", "flex-1 min-w-0 w-full h-full")
    .prop_bool("resize_enabled", true)
  match on_resize {
    Some(cb) =>
      b = b.on_ex("resize", fn(ev) {
        match decode_xy_csv(ev.value()) {
          Some((w, h)) => cb(w, h)
          None => None
        }
      })
    None => ()
  }
  b.to_node()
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
  @chart.format_time_clock(ms) + "." + ms_part
}

///|
/// Row colors come from `LogLevel::color`, the same colors the volume
/// histogram stacks with, so a level reads the same in both.
fn level_hex(level : @o11y.LogLevel) -> String {
  level.color().to_hex_lower()
}

///|
fn level_bar_class(level : @o11y.LogLevel) -> String {
  "bg-[\{level_hex(level)}]"
}

///|
fn level_text_class(level : @o11y.LogLevel) -> String {
  match level {
    Error => "text-red-700 dark:text-red-400"
    Warn => "text-amber-800 dark:text-amber-300"
    Info => "text-blue-700 dark:text-blue-400"
    Debug => "text-muted-foreground"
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
    let time_text = @UiKitAuthoring.comp_text(
      log_time_label(e.time_ms),
      class="w-[92px] shrink-0 text-[11px] font-mono text-muted-foreground",
    )
    let level_text = @UiKitAuthoring.comp_text(
      e.level.label().to_upper(),
      class="w-[52px] shrink-0 text-[11px] font-mono font-bold " +
        level_text_class(e.level),
    )
    let service_text = @UiKitAuthoring.comp_text(
      e.service,
      class="w-[110px] shrink-0 text-[11px] font-mono truncate",
    )
    let msg_text = @UiKitAuthoring.comp_text(
      e.message,
      class="flex-1 min-w-0 text-[11px] font-mono truncate",
    )
    let bar = @UiKitAuthoring.comp_col(
      class="w-[3px] self-stretch shrink-0 rounded " + level_bar_class(e.level),
      width=Some(3.0),
    )
    rows.push(b.children([bar, time_text, level_text, service_text, msg_text]))
    if expanded_index == Some(i) {
      rows.push(
        @UiKitAuthoring.comp_col(class="w-full px-3 py-1.5 gap-0.5 shrink-0", children=[
          @UiKitAuthoring.comp_text(
            e.message,
            class="text-[11px] font-mono break-all",
          ),
          @UiKitAuthoring.comp_text(
            "service=\{e.service} trace_id=\{e.trace_id}",
            class="text-[10px] font-mono text-muted-foreground",
          ),
        ]),
      )
    }
    i = i + 1
  }
  @UiKitAuthoring.comp_col(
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
  let header = @UiKitAuthoring.comp_row(class="w-full px-2 pb-1 shrink-0", children=[
    @UiKitAuthoring.comp_text(
      "Trace ID",
      class="w-[96px] shrink-0 " + header_cls,
    ),
    @UiKitAuthoring.comp_text("Root Span", class="flex-1 min-w-0 " + header_cls),
    @UiKitAuthoring.comp_text(
      "Services",
      class="w-[150px] shrink-0 " + header_cls,
    ),
    @UiKitAuthoring.comp_text(
      "Spans",
      class="w-[44px] shrink-0 text-right " + header_cls,
    ),
    @UiKitAuthoring.comp_text(
      "Duration",
      class="w-[76px] shrink-0 text-right " + header_cls,
    ),
    @UiKitAuthoring.comp_text(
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
        @UiKitAuthoring.comp_text(
          tr.trace_id,
          class="w-[96px] shrink-0 text-[11px] font-mono text-amber-800 dark:text-amber-300 truncate",
        ),
        @UiKitAuthoring.comp_text(
          tr.root_name,
          class="flex-1 min-w-0 text-[11px] font-semibold truncate",
        ),
        @UiKitAuthoring.comp_text(
          services_text,
          class="w-[150px] shrink-0 text-[11px] font-mono text-muted-foreground truncate",
        ),
        @UiKitAuthoring.comp_text(
          tr.span_count.to_string(),
          class="w-[44px] shrink-0 text-[11px] font-mono text-right",
        ),
        @UiKitAuthoring.comp_text(
          @chart.format_value(tr.duration_ms, unit="ms"),
          class="w-[76px] shrink-0 text-[11px] font-mono text-right",
        ),
        @UiKitAuthoring.comp_text(
          status_text,
          class="w-[56px] shrink-0 text-center " + status_cls,
        ),
      ]),
    )
    i = i + 1
  }
  @UiKitAuthoring.comp_col(
    id~,
    class="shrink-0 gap-0.5",
    width=if width > 0.0 { Some(width) } else { None },
    children=rows,
  )
}
