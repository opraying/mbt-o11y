///|
/// Playground view: a header (tabs, live/scheme/zoom controls), then one
/// page per signal. Layout and controls come from the native UI DSL and the
/// ui-kit catalog; every chart is an `O11yUi` canvas fed by the model.

///|
type Node = @Ui.ViewNode[Msg, @Ui.NoEnv]

///|
type Ctx = @Ui.ViewCtx[Unit]

///|
let design : @TailwindTokens.DesignSystemSpec = @UiKitSkinCore.default_skin().design()

///|
let light_theme : @charts.ChartTheme = @charts.ChartTheme::from_design(
  design,
  dark=false,
)

///|
let dark_theme : @charts.ChartTheme = @charts.ChartTheme::from_design(
  design,
  dark=true,
)

///|
fn make_palette(t : @charts.ChartTheme, id : ChartId) -> Array[@color.Color] {
  match id {
    Traffic => [t.palette[0], t.series.errors]
    Latency => [t.series.p50, t.series.p95, t.series.p99]
    Cpu => t.palette
    Walk => [t.palette[1]]
  }
}

///|
let light_pal_traffic : Array[@color.Color] = make_palette(light_theme, Traffic)

///|
let light_pal_latency : Array[@color.Color] = make_palette(light_theme, Latency)

///|
let light_pal_cpu : Array[@color.Color] = make_palette(light_theme, Cpu)

///|
let light_pal_walk : Array[@color.Color] = make_palette(light_theme, Walk)

///|
let dark_pal_traffic : Array[@color.Color] = make_palette(dark_theme, Traffic)

///|
let dark_pal_latency : Array[@color.Color] = make_palette(dark_theme, Latency)

///|
let dark_pal_cpu : Array[@color.Color] = make_palette(dark_theme, Cpu)

///|
let dark_pal_walk : Array[@color.Color] = make_palette(dark_theme, Walk)

///|
let light_theme_traffic : @charts.ChartTheme = light_theme.with_palette(
  light_pal_traffic,
)

///|
let light_theme_latency : @charts.ChartTheme = light_theme.with_palette(
  light_pal_latency,
)

///|
let light_theme_cpu : @charts.ChartTheme = light_theme.with_palette(
  light_pal_cpu,
)

///|
let light_theme_walk : @charts.ChartTheme = light_theme.with_palette(
  light_pal_walk,
)

///|
let dark_theme_traffic : @charts.ChartTheme = dark_theme.with_palette(
  dark_pal_traffic,
)

///|
let dark_theme_latency : @charts.ChartTheme = dark_theme.with_palette(
  dark_pal_latency,
)

///|
let dark_theme_cpu : @charts.ChartTheme = dark_theme.with_palette(dark_pal_cpu)

///|
let dark_theme_walk : @charts.ChartTheme = dark_theme.with_palette(
  dark_pal_walk,
)

///|
/// Chart colors come from the app skin's tokens, so the charts follow the
/// same light / dark scheme as every other component on the page.
fn theme(m : Playground) -> @charts.ChartTheme {
  if m.dark {
    dark_theme
  } else {
    light_theme
  }
}

///|
/// Series colors per chart: semantic roles where the series has one
/// (errors, percentiles), the categorical palette otherwise.
fn palette(m : Playground, id : ChartId) -> Array[@color.Color] {
  if m.dark {
    match id {
      Traffic => dark_pal_traffic
      Latency => dark_pal_latency
      Cpu => dark_pal_cpu
      Walk => dark_pal_walk
    }
  } else {
    match id {
      Traffic => light_pal_traffic
      Latency => light_pal_latency
      Cpu => light_pal_cpu
      Walk => light_pal_walk
    }
  }
}

///|
fn chart_theme(m : Playground, id : ChartId) -> @charts.ChartTheme {
  if m.dark {
    match id {
      Traffic => dark_theme_traffic
      Latency => dark_theme_latency
      Cpu => dark_theme_cpu
      Walk => dark_theme_walk
    }
  } else {
    match id {
      Traffic => light_theme_traffic
      Latency => light_theme_latency
      Cpu => light_theme_cpu
      Walk => light_theme_walk
    }
  }
}

///|
fn rgb24(c : @color.Color) -> UInt32 {
  (c.r().reinterpret_as_uint() << 16) |
  (c.g().reinterpret_as_uint() << 8) |
  c.b().reinterpret_as_uint()
}

///|
fn caption(
  text : String,
  testid~ : String = "",
  color~ : @UiHostCore.ColorToken = Secondary,
) -> Node {
  @UiNative.label(text, font_size=11.0, color~, testid~)
}

///|
fn title(text : String, testid~ : String = "") -> Node {
  @UiNative.label(text, font_size=13.0, weight=Semibold, color=Primary, testid~)
}

///|
/// A card holding one chart (or table); `width` fixes the column.
fn panel(width : Double, children : Array[Node], testid~ : String = "") -> Node {
  @UiNative.vstack(
    spacing=8.0,
    padding=@UiHostCore.Insets::xy(12.0, 12.0),
    surface=Card,
    corner_radius=12.0,
    border=true,
    width~,
    testid~,
    children,
  )
}

///|
fn row(children : Array[Node], spacing~ : Double = 6.0) -> Node {
  @UiNative.hstack(spacing~, align=Center, children)
}

///|
/// Small toggle used in panel headers (series, sizes, levels, views).
fn segment(
  label : String,
  active : Bool,
  msg : Msg,
  testid~ : String,
  dot~ : UInt32? = None,
  hover~ : ((Bool) -> Msg)? = None,
) -> Node {
  let children : Array[Node] = []
  match dot {
    Some(rgb) =>
      children.push(
        @UiKitReactive.comp_box(
          class="rounded-full shrink-0" +
            (if active { "" } else { " opacity-30" }),
          width=Some(8.0),
          height=Some(8.0),
          bg=Some(rgb),
        ),
      )
    None => ()
  }
  children.push(
    @UiKitReactive.comp_text(
      label,
      class="text-[11px] " +
        (if active {
          "font-semibold text-foreground"
        } else {
          "text-muted-foreground"
        }),
    ),
  )
  @Ui.ViewBuilder::make("ui:row_button")
  .prop_str(
    "class",
    "flex flex-row items-center gap-1.5 px-2 py-0.5 rounded-md shrink-0 " +
    (if active { "bg-secondary" } else { "hover:bg-muted" }),
  )
  .prop_str("testid", testid)
  .on_ex("click", fn(_) { Some(msg) })
  .children(children)
  |> node => {
    match hover {
      Some(h) => @UiNative.on_hover(node, h)
      None => node
    }
  }
}

///|
/// Live time-series chart. Its overlay canvas streams raw input to the
/// model, where the chart's `Interaction` turns it into hover / pan /
/// brush / zoom / key intents for the whole synced group.
fn chart(m : Playground, id : ChartId) -> Node {
  @charts_ui.time_series_canvas(
    m.engine(id),
    width=m.chart_width(id),
    height=m.chart_height(),
    theme=chart_theme(m, id),
    on_input=Some(fn(ev) { Some(ChartInput(id, ev)) }),
    id="chart-" + id.id(),
  )
}

///|
/// The plot layer a chart canvas shows right now: `(width, height, HDB1)`.
/// Hosts use it to time rasterization on its own (`--perf` raster section).
pub fn chart_plot_batch(
  m : Playground,
  id : ChartId,
) -> (Double, Double, Bytes) {
  let w = m.chart_width(id)
  let h = m.chart_height()
  let rect = @charts_ui.time_series_plot_rect(w, h)
  (w, h, m.engine(id).plot_batch(rect, chart_theme(m, id)))
}

///|
/// Series toggles under a chart (an interactive legend).
fn legend(m : Playground, id : ChartId) -> Node {
  let palette = palette(m, id)
  let items : Array[Node] = []
  for i, s in m.engine(id).series() {
    let c = palette[i % palette.length()]
    items.push(
      segment(
        s.label,
        s.show,
        ToggleSeries(id, i),
        testid="legend-\{id.id()}-\{i}",
        dot=Some(rgb24(c)),
        hover=Some(fn(entered) {
          FocusSeries(id, if entered && s.show { Some(i) } else { None })
        }),
      ),
    )
  }
  row(items, spacing=4.0)
}

///|
fn cursor_line(m : Playground, id : ChartId) -> String {
  let e = m.engine(id)
  if e.cursor_index() >= 0 {
    "drag pan · ⇧drag zoom to range · pinch / ⌘-scroll zoom · ← → + − 0 keys"
  } else if e.following() {
    "live · hover to inspect · drag pan · ⇧drag zoom to range"
  } else {
    "paused view · Reset zoom to follow"
  }
}

///|
fn stat(
  label : String,
  value : String,
  detail : String,
  bad : Bool,
  testid : String,
  spark~ : Node? = None,
) -> Node {
  let value_row : Array[Node] = [
    @UiNative.label(
      value,
      font_size=22.0,
      weight=Semibold,
      color=if bad { Danger } else { Primary },
      testid=testid + "-value",
    ),
    caption(detail),
  ]
  match spark {
    Some(s) => {
      value_row.push(@UiNative.spacer())
      value_row.push(s)
    }
    None => ()
  }
  @UiNative.vstack(
    spacing=2.0,
    padding=@UiHostCore.Insets::xy(14.0, 10.0),
    surface=Card,
    corner_radius=12.0,
    border=true,
    grow=true,
    testid~,
    [caption(label), row(spacing=8.0, value_row)],
  )
}

///|
fn metrics_page(m : Playground) -> Node {
  let s = m.last
  let error_rate = if s.rate > 0.0 { s.errors / s.rate } else { 0.0 }
  let mut cpu_sum = 0.0
  let mut cpu_max = 0.0
  for c in s.cpu {
    cpu_sum = cpu_sum + c
    cpu_max = cpu_max.max(c)
  }
  let cpu_mean = if s.cpu.is_empty() {
    0.0
  } else {
    cpu_sum / s.cpu.length().to_double()
  }
  let t = theme(m)
  let lat_pal = palette(m, Latency)
  let spark = fn(
    memo : @charts.BatchMemo[(Int32, Bool)],
    store : @charts.TimeSeriesStore,
    series : Int32,
    c : @color.Color,
    id : String,
  ) -> Node? {
    // No room for a sparkline in a half-width card on a phone.
    guard !m.compact() else { None }
    Some(
      @charts_ui.sparkline_bytes(
        m.spark_batch(memo, store, series, c),
        width=110.0,
        height=30.0,
        id="spark-" + id,
      ),
    )
  }
  let cards = [
    stat(
      "Requests",
      @charts.format_value(s.rate, unit="reqps"),
      "",
      false,
      "stat-rate",
      spark=spark(m.spark_rate, m.traffic, 0, t.palette[0], "rate"),
    ),
    stat(
      "Error rate",
      fixed(error_rate * 100.0, 2) + "%",
      @charts.format_value(s.errors, unit="reqps"),
      error_rate > 0.01,
      "stat-errors",
      spark=spark(m.spark_errors, m.traffic, 1, t.error, "errors"),
    ),
    stat(
      "p99 latency",
      @charts.format_value(s.p99, unit="ms"),
      "SLO \{SLO_MS.to_int()} ms",
      s.p99 > SLO_MS,
      "stat-p99",
      spark=spark(
        m.spark_p99,
        m.latency,
        2,
        lat_pal[2 % lat_pal.length()],
        "p99",
      ),
    ),
    stat(
      "CPU, mean of 4 hosts",
      fixed(cpu_mean, 0) + "%",
      "max " + fixed(cpu_max, 0) + "%",
      false,
      "stat-cpu",
      spark=spark(
        m.spark_cpu,
        m.cpu,
        0,
        t.palette[1 % t.palette.length()],
        "cpu",
      ),
    ),
  ]
  let stats = if m.compact() {
    @UiNative.vstack(spacing=14.0, [
      @UiNative.hstack(spacing=14.0, [cards[0], cards[1]]),
      @UiNative.hstack(spacing=14.0, [cards[2], cards[3]]),
    ])
  } else {
    @UiNative.hstack(spacing=14.0, cards)
  }
  let col = m.half_chart_width() + 26.0
  let latency_body = if m.latency_heatmap {
    m.latency_chart.sync_follow()
    let (x0, x1) = m.latency_chart.viewport()
    @charts_ui.heatmap_chart(
      m.heat,
      x0,
      x1,
      width=m.half_chart_width(),
      height=m.chart_height(),
      bg=theme(m).background,
      on_input=Some(fn(ev) { Some(HeatInput(ev)) }),
      pointer=m.heat_pointer,
      id="latency-heatmap",
    )
  } else {
    chart(m, Latency)
  }
  let walk_sizes : Array[Node] = []
  for n in [100000, 1000000, 5000000] {
    let label = if n >= 1000000 { "\{n / 1000000}M" } else { "\{n / 1000}k" }
    walk_sizes.push(
      segment(label, m.walk_size == n, LoadWalk(n), testid="walk-size-\{n}"),
    )
  }
  @UiNative.vstack(spacing=14.0, testid="page-metrics", [
    stats,
    pair(
      m,
      panel(col, testid="panel-traffic", [
        row([title("Requests"), @UiNative.spacer(), legend(m, Traffic)]),
        chart(m, Traffic),
        caption(cursor_line(m, Traffic), testid="cursor-traffic"),
      ]),
      panel(col, testid="panel-latency", [
        row([
          title("Latency"),
          @UiNative.spacer(),
          segment(
            "Percentiles",
            !m.latency_heatmap,
            SetLatencyHeatmap(false),
            testid="latency-lines",
          ),
          segment(
            "Heatmap",
            m.latency_heatmap,
            SetLatencyHeatmap(true),
            testid="latency-heat",
          ),
        ]),
        latency_body,
        if m.latency_heatmap {
          caption(
            "per-request latency, 1 s columns · p50 / p99 lines · ◆ traced requests",
          )
        } else {
          row([
            caption(cursor_line(m, Latency)),
            @UiNative.spacer(),
            legend(m, Latency),
          ])
        },
      ]),
    ),
    pair(
      m,
      panel(col, testid="panel-cpu", [
        row([title("CPU by host"), @UiNative.spacer(), legend(m, Cpu)]),
        chart(m, Cpu),
        caption(cursor_line(m, Cpu)),
      ]),
      panel(col, testid="panel-walk", [
        row(
          [
            title("Random walk"),
            caption(grouped(m.walk.length()) + " samples", testid="walk-count"),
            @UiNative.spacer(),
            ..walk_sizes,
          ],
        ),
        chart(m, Walk),
        caption(cursor_line(m, Walk)),
      ]),
    ),
  ])
}

///|
/// Two panels side by side, or stacked in a compact window.
fn pair(m : Playground, a : Node, b : Node) -> Node {
  if m.compact() {
    @UiNative.vstack(spacing=14.0, [a, b])
  } else {
    @UiNative.hstack(spacing=14.0, align=Start, [a, b])
  }
}

///|
fn level_rgb(level : @O11y.LogLevel) -> UInt32 {
  rgb24(level.color())
}

///|
fn logs_page(ctx : Ctx, dispatch : (Msg) -> Unit, m : Playground) -> Node {
  let w = m.full_chart_width()
  let filter = m.log_filter()
  let counts = m.logs.level_counts(filter)
  let chips : Array[Node] = []
  for pair in counts {
    let (level, n) = pair
    chips.push(
      segment(
        level.label() + " " + grouped(n),
        m.level_shown(level),
        ToggleLevel(level),
        testid="level-" + level.label(),
        dot=Some(level_rgb(level)),
      ),
    )
  }
  let rows = m.log_rows()
  let selected = m.selected_log()
  let mut selected_index : Int32? = None
  match selected {
    Some(sel) =>
      for i, e in rows {
        if e.time_ms == sel.time_ms && e.message == sel.message {
          selected_index = Some(i)
        }
      }
    None => ()
  }
  let detail : Array[Node] = match selected {
    Some(e) if e.trace_id != "" =>
      [
        row([
          caption(
            "\{e.service} · \{e.level.label()} · trace \{e.trace_id.clamped_view(start=0, end=8)}…",
          ),
          @UiNative.spacer(),
          @UiNative.button(
            "Open trace",
            on_press=OpenTrace(e.trace_id),
            testid="open-trace",
          ),
        ]),
      ]
    _ => []
  }
  let total = m.logs.query(filter).length()
  let page_count = (total + log_page_size - 1) / log_page_size
  panel(
    w + 26.0,
    testid="page-logs",
    [
      row(
        [
          title("Logs"),
          caption(
            grouped(total) +
            " lines · last 5 minutes" +
            (if m.live && m.log_page == 0 { " · streaming" } else { "" }),
            testid="log-total",
          ),
          @UiNative.spacer(),
          ..chips,
        ],
      ),
      @UiNative.hstack(spacing=8.0, align=Center, [
        @UiNative.vstack(grow=true, [
          @UiKitComponents.input(
            ctx,
            value=m.log_query,
            placeholder="Filter messages…",
            on_input=fn(q) { dispatch(SetLogQuery(q)) },
            testid="log-query",
            key="log-query",
          ),
        ]),
        @UiNative.button(
          "Newer",
          on_press=LogPage(-1),
          disabled=m.log_page == 0,
          testid="log-newer",
        ),
        caption(
          "page \{m.log_page + 1} / \{page_count.max(1)}",
          testid="log-page",
        ),
        @UiNative.button(
          "Older",
          on_press=LogPage(1),
          disabled=m.log_page + 1 >= page_count,
          testid="log-older",
        ),
      ]),
      @O11yUi.log_volume_chart(
        m.logs,
        m.now_ms - WINDOW_MS,
        m.now_ms,
        width=w,
        height=110.0,
        bucket_count=60,
        filter~,
        bg=theme(m).background,
        id="log-volume",
      ),
      ..detail,
      @O11yUi.log_list(
        rows,
        width=w,
        selected_index~,
        expanded_index=selected_index,
        on_select=Some(fn(i) { Some(SelectLog(i)) }),
        id="log-list",
      ),
    ],
  )
}

///|
fn traces_page(m : Playground) -> Node {
  let w = m.full_chart_width()
  let summaries = m.trace_summaries()
  let spans = m.selected_spans()
  let model = m.waterfall.model()
  let (t0, t1) = model.extent()
  let header = match m.trace_id {
    Some(id) =>
      "Trace \{id.clamped_view(start=0, end=16)}… · \{spans.length()} spans · " +
      @charts.format_value(t1 - t0, unit="ms")
    None => "No trace selected"
  }
  let span_row = match m.span_id {
    Some(sid) => model.row_index(sid).bind(fn(i) { model.row(i) })
    None => None
  }
  let details : Array[Node] = match span_row {
    Some(r) => {
      let ev_lines : Array[Node] = []
      for ev in r.events {
        ev_lines.push(
          caption(
            "◆ \{ev.name} +" + @charts.format_value(ev.offset_ms, unit="ms"),
            color=if ev.is_error { Danger } else { Secondary },
          ),
        )
      }
      [
        title("\{r.name} · \{r.service}", testid="span-title"),
        caption(
          @charts.format_value(r.duration_ms, unit="ms") +
          " total · " +
          @charts.format_value(r.self_ms, unit="ms") +
          " self · starts +" +
          @charts.format_value(r.start_ms - t0, unit="ms") +
          (if r.is_error { " · error" } else { " · ok" }) +
          (if r.on_critical_path { " · on critical path" } else { "" }),
          testid="span-detail",
          color=if r.is_error { Danger } else { Secondary },
        ),
        ..ev_lines,
      ]
    }
    None => [caption("Click a span in the waterfall to inspect it.")]
  }
  @UiNative.vstack(spacing=14.0, testid="page-traces", [
    panel(w + 26.0, testid="panel-trace-list", [
      row(
        [
          title("Recent traces"),
          caption("\{summaries.length()} shown · newest first"),
          @UiNative.spacer(),
          segment(
            "Errors only",
            m.errors_only,
            ToggleErrorsOnly,
            testid="errors-only",
            dot=Some(0xe34948U),
          ),
          ..[2000, 10000].map(fn(n) {
            let open = match (m.large_trace, m.trace_id) {
              (Some((size, lid, _)), Some(tid)) => size == n && lid == tid
              _ => false
            }
            segment(
              "\{n / 1000}k spans",
              open,
              OpenLargeTrace(n),
              testid="large-trace-\{n}",
            )
          }),
        ],
      ),
      @O11yUi.trace_list(
        summaries,
        width=w,
        selected_trace_id=m.trace_id,
        on_select=Some(fn(id) { Some(SelectTrace(id)) }),
        max_rows=8,
        id="trace-list",
      ),
    ]),
    panel(w + 26.0, testid="panel-waterfall", [
      row([
        title(header, testid="trace-header"),
        @UiNative.spacer(),
        caption(
          if m.waterfall.zoomed() {
            "zoomed · double-click overview or Esc for the whole trace"
          } else {
            "brush the overview to zoom · ▸ folds · click a row to inspect"
          },
          testid="waterfall-hint",
        ),
      ]),
      @O11yUi.trace_waterfall_view(
        m.waterfall,
        width=w,
        theme=theme(m),
        selected_id=m.span_id,
        on_input=Some(fn(ev) { Some(TraceInput(ev)) }),
        on_overview_input=Some(fn(ev) { Some(TraceOverviewInput(ev)) }),
        id="waterfall",
      ),
    ]),
    panel(w + 26.0, testid="panel-span", details),
  ])
}

///|
fn profiles_page(m : Playground) -> Node {
  let w = m.full_chart_width()
  let total = m.profile.value
  let matched = @O11y.matched_value(m.profile, m.highlight)
  let head : Array[Node] = [
    title("CPU profile · checkout"),
    caption(grouped(total.to_int()) + " samples"),
    @UiNative.spacer(),
  ]
  if m.highlight != "" {
    head.push(
      caption(
        "\{m.highlight} · " +
        fixed(matched / total * 100.0, 1) +
        "% of samples",
        testid="flame-match",
      ),
    )
    head.push(
      @UiNative.button(
        "Clear",
        on_press=Highlight(m.highlight),
        testid="flame-clear",
      ),
    )
  } else {
    head.push(caption("click a function below to highlight it"))
  }
  let table : Array[Node] = [
    @UiKitReactive.comp_row(class="w-full px-2 shrink-0", children=[
      @UiKitReactive.comp_text(
        "Function",
        class="flex-1 min-w-0 text-[10px] font-bold uppercase text-muted-foreground",
      ),
      @UiKitReactive.comp_text(
        "Self",
        class="w-[72px] text-right text-[10px] font-bold uppercase text-muted-foreground",
      ),
      @UiKitReactive.comp_text(
        "Total",
        class="w-[72px] text-right text-[10px] font-bold uppercase text-muted-foreground",
      ),
    ]),
  ]
  for i, entry in m.top {
    let (name, self_v, total_v) = entry
    let active = name == m.highlight
    table.push(
      @Ui.ViewBuilder::make("ui:row_button")
      .prop_str(
        "class",
        "w-full flex flex-row items-center gap-2 px-2 rounded shrink-0 " +
        (if active { "bg-secondary" } else { "hover:bg-muted" }),
      )
      .prop_num("height", 22.0)
      .prop_str("testid", "top-fn-\{i}")
      .on_ex("click", fn(_) { Some(Highlight(name)) })
      .children([
        @UiKitReactive.comp_text(
          name,
          class="flex-1 min-w-0 text-[11px] font-mono truncate",
        ),
        @UiKitReactive.comp_text(
          fixed(self_v / total * 100.0, 1) + "%",
          class="w-[72px] text-right text-[11px] font-mono",
        ),
        @UiKitReactive.comp_text(
          fixed(total_v / total * 100.0, 1) + "%",
          class="w-[72px] text-right text-[11px] font-mono text-muted-foreground",
        ),
      ]),
    )
  }
  @UiNative.vstack(spacing=14.0, testid="page-profiles", [
    panel(w + 26.0, testid="panel-flame", [
      row(head),
      @O11yUi.flame_view_chart(
        m.flame,
        width=w,
        theme=theme(m),
        highlight=m.highlight,
        on_input=Some(fn(ev) { Some(FlameInput(ev)) }),
        id="flame",
      ),
    ]),
    panel(w + 26.0, testid="panel-top", [title("Top functions"), ..table]),
  ])
}

///|
fn header(ctx : Ctx, dispatch : (Msg) -> Unit, m : Playground) -> Node {
  let tabs : Array[(String, String)] = Tab::all().map(fn(t) {
    (t.id(), t.label())
  })
  let controls : Array[Node] = [
    @UiNative.button(
      if m.dark {
        "Light"
      } else {
        "Dark"
      },
      on_press=ToggleScheme,
      testid="scheme",
    ),
    @UiNative.button(
      if m.live {
        "Pause"
      } else {
        "Resume"
      },
      on_press=ToggleLive,
      testid="live",
    ),
  ]
  if m.tab == Metrics {
    controls.push(
      @UiNative.button("Reset zoom", on_press=ResetZoom, testid="reset-zoom"),
    )
  }
  let title_block = @UiNative.vstack(spacing=2.0, [
    @UiNative.label(
      "Checkout service",
      font_size=18.0,
      weight=Semibold,
      color=Primary,
    ),
    caption(
      "production · last 5 minutes · " +
      (if m.live { "live" } else { "paused" }) +
      " · " +
      grouped(m.traffic.length()) +
      " samples",
      testid="subtitle",
    ),
  ])
  let tab_bar = @UiKitComponents.tabs(
    ctx,
    items=tabs,
    active=m.tab.id(),
    on_select=fn(id) {
      match Tab::from_id(id) {
        Some(t) => dispatch(SelectTab(t))
        None => ()
      }
    },
    testid="tabs",
  )
  let padding = @UiHostCore.Insets::make(
    top=8.0,
    bottom=10.0,
    left=20.0,
    right=20.0,
  )
  // Phones: the tabs get their own row under the title and controls.
  if m.compact() {
    return @UiNative.vstack(
      spacing=10.0,
      padding~,
      titlebar_safe_area=true,
      window_drag=true,
      testid="header",
      [
        @UiNative.hstack(
          spacing=14.0,
          align=Center,
          [title_block, @UiNative.spacer(), ..controls],
        ),
        tab_bar,
      ],
    )
  }
  @UiNative.hstack(
    spacing=14.0,
    align=Center,
    padding~,
    titlebar_safe_area=true,
    window_drag=true,
    testid="header",
    [title_block, tab_bar, @UiNative.spacer(), ..controls],
  )
}

///|
fn footer(m : Playground) -> Node {
  let status = caption(
    "ticks \{m.ticks} · logs " +
    grouped(m.logs.length()) +
    " · traces " +
    grouped(m.log_feed.trace_count()) +
    " · gestures \{m.gestures}",
    testid="status",
    color=Tertiary,
  )
  // A phone has room for the status line only.
  let children = if m.compact() {
    [status]
  } else {
    [
      status,
      @UiNative.spacer(),
      caption(
        "opraying/o11y · HDB1 canvas · " +
        (if m.dark { "dark" } else { "light" }),
        color=Tertiary,
      ),
    ]
  }
  @UiNative.hstack(
    spacing=12.0,
    padding=@UiHostCore.Insets::xy(20.0, 6.0),
    testid="footer",
    children,
  )
}

///|
pub fn view(ctx : Ctx, dispatch : (Msg) -> Unit, m : Playground) -> Node {
  let page = match m.tab {
    Metrics => metrics_page(m)
    Logs => logs_page(ctx, dispatch, m)
    Traces => traces_page(m)
    Profiles => profiles_page(m)
    Analysis => analysis_page(m)
  }
  @UiNative.vstack(
    spacing=0.0,
    fill_cross=true,
    grow=true,
    surface=Window,
    testid="playground-root",
    [
      header(ctx, dispatch, m),
      @UiNative.divider(),
      @UiNative.scroll(
        spacing=14.0,
        padding=@UiHostCore.Insets::xy(20.0, 16.0),
        grow=true,
        testid="page-scroll",
        [page],
      ),
      @UiNative.divider(),
      footer(m),
    ],
  )
}
