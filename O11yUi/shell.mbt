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
/// with `@UiNative.pan` / `@UiNative.on_zoom` (see cmd/playground).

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
  on_input~ : ((@UiHostCore.InputEvent) -> Msg?)? = None,
  wheel~ : @UiHostCore.WheelCapture = Horizontal,
  cursor~ : String = "",
  damage~ : @UiCanvas.CanvasDamage? = None,
) -> @Ui.ViewNode[Msg, R] {
  let wi = width.round().to_int().max(1)
  let hi = height.round().to_int().max(1)
  let mut b : @Ui.ViewBuilder[Msg, R] = @Ui.ViewBuilder::make(
    "ui:custom:canvas",
  )
  b = b.prop_num("width", wi.to_double()).prop_num("height", hi.to_double())
  b = b.prop_bytes("batch", batch)
  match damage {
    Some(d) => b = b.prop_str(@UiCanvas.CANVAS_DAMAGE_PROP, d.encode())
    None => ()
  }
  if !id.is_empty() {
    b = b.prop_str("id", id).prop_str("testid", id)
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
  match on_input {
    Some(cb) =>
      b = b
        .prop_bool("input_enabled", true)
        .prop_str("input_wheel", wheel.to_token())
        .on_ex(@UiHostCore.INPUT_EVENT_NAME, fn(ev) {
          match @UiHostCore.InputEvent::decode(ev.value()) {
            Some(input) => cb(input)
            None => None
          }
        })
    None => ()
  }
  if cursor != "" {
    b = b.prop_str("cursor", cursor)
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
/// Plot area of a `time_series_canvas` of the given size (the rest is the
/// axis gutter). Pointer x in canvas coordinates maps to a viewport
/// fraction as `(x - rect.x) / rect.w`.
pub fn time_series_plot_rect(
  width : Double,
  height : Double,
) -> @chart.PlotRect {
  {
    x: 52.0,
    y: 8.0,
    w: (width - 60.0).max(20.0),
    h: (height - 32.0).max(20.0),
  }
}

///|
fn hex_of(c : @color.Color) -> UInt32 {
  (c.r().reinterpret_as_uint() << 16) |
  (c.g().reinterpret_as_uint() << 8) |
  c.b().reinterpret_as_uint()
}

///|
/// Native hover card in design-system styling (popover surface, border,
/// radius, shadow, text tokens), placed by a transform the host springs
/// between positions and faded in / out on presence.
pub fn[Msg, R] tooltip_card(
  model : @o11y.TooltipModel,
  bounds : @chart.PlotRect,
  id : String,
) -> @Ui.ViewNode[Msg, R] {
  let (w, h) = model.size()
  let card_w = w + 6.0
  let (x, y) = model.origin(bounds, card_w, h=h + 4.0)
  let rows : Array[@Ui.ViewNode[Msg, R]] = [
    @UiKitReactive.comp_text(
      model.header,
      class="text-[11px] text-muted-foreground tabular-nums",
    ),
  ]
  for i, row in model.rows {
    let dim = if row.opacity < 0.99 { " opacity-40" } else { "" }
    let cells : Array[@Ui.ViewNode[Msg, R]] = []
    match row.color {
      Some(c) =>
        cells.push(
          @UiKitReactive.comp_box(
            class="rounded-[2px] shrink-0",
            width=Some(8.0),
            height=Some(8.0),
            bg=Some(hex_of(c)),
          ),
        )
      None => ()
    }
    let label_cls = if row.color is Some(_) {
      "flex-1 text-[11px] text-popover-foreground"
    } else {
      "flex-1 text-[11px] text-muted-foreground"
    }
    rows.push(
      @UiKitReactive.comp_row(
        class="items-center gap-2" + dim,
        key="row-\{i}",
        children=[
          ..cells,
          @UiKitReactive.comp_text(row.label, class=label_cls),
          @UiKitReactive.comp_text(
            row.value,
            class="text-[11px] font-semibold text-popover-foreground tabular-nums",
          ),
        ],
      ),
    )
  }
  @Ui.ViewBuilder::make("ui:vstack")
  .key(id + "-tooltip")
  .prop_str("testid", id + "-tooltip")
  .prop_str(
    "class", "gap-1 px-2.5 py-2 rounded-lg border border-border bg-popover shadow-md pointer-events-none",
  )
  .prop_num("width", card_w)
  .prop_num("translate_x", x)
  .prop_num("translate_y", y)
  .prop_str(
    "__motion_transition",
    @UiHostCore.anim_spring(stiffness=420.0, damping=36.0).encode(),
  )
  .prop_bool("__motion_layout", false)
  // Fades in and out; a leaving card stops being addressable at once.
  .prop_str("__presence_enter", @UiHostCore.PresenceEffect::Fade.encode())
  .prop_str("__presence_exit", @UiHostCore.PresenceEffect::Fade.encode())
  .children(rows)
}

///|
/// Layered time-series chart node: the data layer (cached by the engine, so
/// pointer moves never rebuild it), an interaction canvas (crosshair, focus
/// dots, brush) and a native tooltip card, stacked in one `ui:zstack`.
///
/// `on_input` receives the canvas's whole input stream (pointer, wheel,
/// pinch, keys; see `@o11y.Interaction`). The usual handler is
/// `engine.handle_input(ev, time_series_plot_rect(width, height))`, or
/// `@o11y.apply_intents(linked_engines, engine.interaction().handle(...))`
/// for charts sharing one viewport and cursor.
pub fn[Msg, R] time_series_canvas(
  engine : @o11y.ChartEngine,
  width~ : Double = 640.0,
  height~ : Double = 240.0,
  theme~ : @o11y.ChartTheme = @o11y.ChartTheme::default(),
  on_input~ : ((@UiHostCore.InputEvent) -> Msg?)? = None,
  native_tooltip~ : Bool = true,
  id~ : String = "o11y-time-series-chart",
) -> @Ui.ViewNode[Msg, R] {
  engine.sync_follow()
  let rect = time_series_plot_rect(width, height)
  engine.set_width_px(rect.w.round().to_int().max(1))
  let plot = engine.plot_batch(rect, theme)
  let overlay = @o11y.render_overlay(
    engine,
    rect,
    theme~,
    tooltip=!native_tooltip,
  )
  let cursor = if engine.interaction().dragging() {
    "grabbing"
  } else {
    "crosshair"
  }
  let layers : Array[@Ui.ViewNode[Msg, R]] = [
    o11y_canvas_node(
      plot,
      width,
      height,
      id=id + "-plot",
      damage=Some(engine.plot_damage()),
    ),
    o11y_canvas_node(
      overlay.to_bytes(),
      width,
      height,
      id=id + "-canvas",
      on_input~,
      cursor~,
    ),
  ]
  if native_tooltip && !engine.interaction().dragging() {
    match @o11y.tooltip_model(engine, rect, theme) {
      Some(model) => layers.push(tooltip_card(model, rect, id))
      None => ()
    }
  }
  layered(layers, width, height)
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
/// Live time-series chart: `time_series_canvas` in a fixed-size card. With
/// `on_change` the engine handles its own input (hover readout, drag pan,
/// brush and pinch / wheel zoom, keys) and `on_change` asks the app to
/// re-render.
pub fn[Msg, R] time_series_chart(
  engine : @o11y.ChartEngine,
  width~ : Double = 640.0,
  height~ : Double = 240.0,
  theme~ : @o11y.ChartTheme = @o11y.ChartTheme::default(),
  on_change~ : (() -> Msg?)? = None,
  id~ : String = "o11y-time-series-chart",
) -> @Ui.ViewNode[Msg, R] {
  let rect = time_series_plot_rect(width, height)
  let on_input : ((@UiHostCore.InputEvent) -> Msg?)? = match on_change {
    Some(cb) =>
      Some(fn(ev) { if engine.handle_input(ev, rect) { cb() } else { None } })
    None => None
  }
  let canvas = time_series_canvas(
    engine,
    width~,
    height~,
    theme~,
    on_input~,
    id~,
  )
  @UiKitReactive.comp_col(
    id~,
    class="rounded-md shrink-0",
    width=Some(width),
    height=Some(height),
    children=[canvas],
  )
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
  theme~ : @o11y.ChartTheme = @o11y.ChartTheme::default(),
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
      o11y_canvas_node(
        view.render_overview_lanes_bytes(ov, theme),
        width,
        waterfall_overview_height,
        id=id + "-overview-lanes",
      ),
      o11y_canvas_node(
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
    o11y_canvas_node(
      view.render_rows_bytes(rect, theme, selected_id~),
      width,
      height,
      id=id + "-rows",
    ),
    o11y_canvas_node(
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
    Some(model) => layers.push(tooltip_card(model, rect, id))
    None => ()
  }
  @UiKitReactive.comp_col(id~, class="gap-2 shrink-0", width=Some(width), children=[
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
  theme~ : @o11y.ChartTheme = @o11y.ChartTheme::default(),
  highlight~ : String = "",
  on_input~ : ((@UiHostCore.InputEvent) -> Msg?)? = None,
  id~ : String = "o11y-flame",
) -> @Ui.ViewNode[Msg, R] {
  let rect = flame_rect(view, width)
  let layers : Array[@Ui.ViewNode[Msg, R]] = [
    o11y_canvas_node(
      view.render(rect, theme, highlight~).to_bytes(),
      width,
      rect.h,
      id=id + "-canvas",
      on_input~,
      cursor="pointer",
    ),
  ]
  match view.tooltip() {
    Some(model) => layers.push(tooltip_card(model, rect, id))
    None => ()
  }
  layered(layers, width, rect.h)
}

///|
pub fn flame_rect(view : @o11y.FlameView, width : Double) -> @chart.PlotRect {
  { x: 0.0, y: 0.0, w: width, h: view.height(), }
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
  on_input~ : ((@UiHostCore.InputEvent) -> Msg?)? = None,
  pointer~ : (Double, Double)? = None,
  id~ : String = "o11y-heatmap",
) -> @Ui.ViewNode[Msg, R] {
  let rect = heatmap_rect(width, height)
  let view : @o11y.HeatmapView = { x0, x1, percentiles, }
  let layers : Array[@Ui.ViewNode[Msg, R]] = [
    o11y_canvas_node(
      store.render_bytes(rect, view, bg~),
      width,
      height,
      id=id + "-canvas",
      on_input~,
      cursor="crosshair",
    ),
  ]
  match pointer {
    Some((px, py)) =>
      match @o11y.heatmap_tooltip(store, rect, view, px, py) {
        Some(model) => layers.push(tooltip_card(model, rect, id))
        None => ()
      }
    None => ()
  }
  @UiKitReactive.comp_col(
    id~,
    class="rounded-md shrink-0",
    width=Some(width),
    height=Some(height),
    children=[layered(layers, width, height)],
  )
}

///|
/// Plot area of a `heatmap_chart` of the given size.
pub fn heatmap_rect(width : Double, height : Double) -> @chart.PlotRect {
  {
    x: 36.0,
    y: 8.0,
    w: (width - 44.0).max(20.0),
    h: (height - 28.0).max(20.0),
  }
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
  let canvas = o11y_canvas_node(
    batch.to_bytes(),
    width,
    height,
    id=id + "-canvas",
    on_pointer_down_msg=on_down,
  )
  @UiKitReactive.comp_col(
    id~,
    class="overflow-hidden rounded-md shrink-0",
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
  let canvas = o11y_canvas_node(
    batch.to_bytes(),
    width,
    height,
    id=id + "-canvas",
  )
  @UiKitReactive.comp_col(
    id~,
    class="overflow-hidden rounded-md shrink-0",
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
          class="w-[96px] shrink-0 text-[11px] font-mono text-amber-800 dark:text-amber-300 truncate",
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

///|
/// An item chart (donut, ranked bars, histogram, scatter): its canvas, with
/// the input stream on it, and the readout card for the hovered item.
/// Feed input to the chart's `@o11y.ItemHover` with the chart's hit test.
pub fn[Msg, R] item_chart(
  batch : @UiCanvas.DrawBatchBuilder,
  tooltip : @o11y.TooltipModel?,
  width : Double,
  height : Double,
  on_input~ : ((@UiHostCore.InputEvent) -> Msg?)? = None,
  id~ : String = "o11y-item-chart",
) -> @Ui.ViewNode[Msg, R] {
  let layers : Array[@Ui.ViewNode[Msg, R]] = [
    o11y_canvas_node(
      batch.to_bytes(),
      width,
      height,
      id=id + "-canvas",
      on_input~,
      wheel=Off,
      cursor="pointer",
    ),
  ]
  match tooltip {
    Some(model) =>
      layers.push(
        tooltip_card(model, { x: 0.0, y: 0.0, w: width, h: height, }, id),
      )
    None => ()
  }
  layered(layers, width, height)
}

///|
/// Plot area of an item chart canvas (room for axis labels).
pub fn item_rect(
  width : Double,
  height : Double,
  left~ : Double = 0.0,
  bottom~ : Double = 0.0,
) -> @chart.PlotRect {
  {
    x: left,
    y: 4.0,
    w: (width - left - 4.0).max(10.0),
    h: (height - bottom - 8.0).max(10.0),
  }
}

///|
/// Sparkline canvas (no input).
pub fn[Msg, R] sparkline_bytes(
  batch : Bytes,
  width~ : Double = 96.0,
  height~ : Double = 28.0,
  id~ : String = "o11y-sparkline",
) -> @Ui.ViewNode[Msg, R] {
  o11y_canvas_node(batch, width, height, id~)
}

///|
/// Sparkline canvas (no input).
pub fn[Msg, R] sparkline(
  values : Array[Double],
  color : @color.Color,
  width~ : Double = 96.0,
  height~ : Double = 28.0,
  min~ : Double? = None,
  id~ : String = "o11y-sparkline",
) -> @Ui.ViewNode[Msg, R] {
  o11y_canvas_node(
    @o11y.render_sparkline(
      values,
      { x: 1.0, y: 1.0, w: width - 2.0, h: height - 2.0, },
      color,
      min~,
    ).to_bytes(),
    width,
    height,
    id~,
  )
}
