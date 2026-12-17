///|
/// Playground state and its pure update logic. The view (view.mbt) renders
/// a `Playground`; hosts drive it through `Msg` (ticks carry the wall
/// clock, so tests replay exact times).

///|
/// One sample every `sample_step_ms`; charts show the last `window_ms`.
pub const SAMPLE_STEP_MS : Double = 100.0

///|
pub const WINDOW_MS : Double = 300000.0

///|
/// Latency objective drawn on the latency chart and the p99 stat.
pub const SLO_MS : Double = 250.0

///|
#derive(Eq, Debug)
pub(all) enum Tab {
  Metrics
  Logs
  Traces
  Profiles
  Analysis
}

///|
pub fn Tab::id(self : Tab) -> String {
  match self {
    Metrics => "metrics"
    Logs => "logs"
    Traces => "traces"
    Profiles => "profiles"
    Analysis => "analysis"
  }
}

///|
pub fn Tab::label(self : Tab) -> String {
  match self {
    Metrics => "Metrics"
    Logs => "Logs"
    Traces => "Traces"
    Profiles => "Profiles"
    Analysis => "Analysis"
  }
}

///|
pub fn Tab::from_id(id : String) -> Tab? {
  match id {
    "metrics" => Some(Metrics)
    "logs" => Some(Logs)
    "traces" => Some(Traces)
    "profiles" => Some(Profiles)
    "analysis" => Some(Analysis)
    _ => None
  }
}

///|
pub fn Tab::all() -> Array[Tab] {
  [Metrics, Logs, Traces, Profiles, Analysis]
}

///|
/// The interactive time-series charts. The first three share one viewport
/// and cursor (zooming or hovering one moves all three); `Walk` is alone.
#derive(Eq, Debug)
pub(all) enum ChartId {
  Traffic
  Latency
  Cpu
  Walk
}

///|
pub fn ChartId::id(self : ChartId) -> String {
  match self {
    Traffic => "traffic"
    Latency => "latency"
    Cpu => "cpu"
    Walk => "walk"
  }
}

///|
pub(all) enum Msg {
  Tick(Double)
  /// Display frame on a monotonic clock (ms): advances chart transitions.
  Frame(Double)
  Resize(Double, Double)
  SelectTab(Tab)
  ToggleLive
  ToggleScheme
  ResetZoom
  ZoomBack
  /// Raw input on a time-series chart (pointer, wheel, pinch, keys):
  /// recognized by the chart's `Interaction` and applied to its group.
  ChartInput(ChartId, @UiHostCore.InputEvent)
  /// Input on the latency heatmap: cell readout, and the same pan / zoom
  /// gestures as the line charts (it shares their viewport).
  HeatInput(@UiHostCore.InputEvent)
  /// Input on the trace waterfall rows / on its overview strip.
  TraceInput(@UiHostCore.InputEvent)
  TraceOverviewInput(@UiHostCore.InputEvent)
  /// Input on the flame graph.
  FlameInput(@UiHostCore.InputEvent)
  /// Input on an Analysis item chart.
  ItemInput(ItemId, @UiHostCore.InputEvent)
  /// Clear the Analysis service filter.
  ClearService
  /// Legend hover: focus one series (others dim) or none.
  FocusSeries(ChartId, Int32?)
  ChartZoomBy(ChartId, Double)
  ToggleSeries(ChartId, Int32)
  SetLatencyHeatmap(Bool)
  LoadWalk(Int32)
  ToggleLevel(@O11y.LogLevel)
  SetLogQuery(String)
  SelectLog(Int32)
  LogPage(Int32)
  OpenTrace(String)
  /// Open a synthetic export trace of about this many spans.
  OpenLargeTrace(Int32)
  ToggleErrorsOnly
  SelectTrace(String)
  ToggleSpan(String)
  SelectSpan(String)
  Highlight(String)
}

///|
/// Viewport fraction under canvas x for a `time_series_canvas` of width
/// `chart_w`; `None` outside the plot area.
pub fn plot_frac(chart_w : Double, x : Double) -> Double? {
  let rect = @charts_ui.time_series_plot_rect(chart_w, 100.0)
  let f = (x - rect.x) / rect.w
  if f < 0.0 || f > 1.0 {
    None
  } else {
    Some(f)
  }
}

///|
pub struct Playground {
  start_ms : Double
  mut now_ms : Double
  priv mut sample_t : Double
  mut live : Bool
  mut dark : Bool
  mut was_animating : Bool
  /// An input message re-rendered since the last display frame.
  priv mut input_rendered : Bool
  mut tab : Tab
  mut width : Double
  mut height : Double
  mut ticks : Int32
  // Metrics.
  priv metrics : ServiceMetrics
  mut last : MetricSample
  traffic : @charts.TimeSeriesStore
  latency : @charts.TimeSeriesStore
  cpu : @charts.TimeSeriesStore
  traffic_chart : @charts.ChartEngine
  latency_chart : @charts.ChartEngine
  cpu_chart : @charts.ChartEngine
  priv spark_rate : @charts.BatchMemo[(Int32, Bool)]
  priv spark_errors : @charts.BatchMemo[(Int32, Bool)]
  priv spark_p99 : @charts.BatchMemo[(Int32, Bool)]
  priv spark_cpu : @charts.BatchMemo[(Int32, Bool)]
  heat : @charts.HeatmapStore
  priv latencies : RequestLatencies
  mut latency_heatmap : Bool
  walk : @charts.TimeSeriesStore
  walk_chart : @charts.ChartEngine
  mut walk_size : Int32
  priv heat_input : @charts.Interaction
  mut heat_pointer : (Double, Double)?
  waterfall : @O11y.WaterfallView
  flame : @O11y.FlameView
  services_hover : @charts.ItemHover
  slowest_hover : @charts.ItemHover
  durations_hover : @charts.ItemHover
  scatter_hover : @charts.ItemHover
  mut analysis_service : String?
  priv mut analysis_cache : Analysis?
  mut gestures : Int32
  // Logs.
  log_feed : ServiceLogs
  logs : @O11y.LogStore
  priv mut log_t : Double
  mut log_levels : Array[@O11y.LogLevel]
  mut log_query : String
  mut log_selected : (Double, String)?
  mut log_page : Int32
  // Traces.
  mut errors_only : Bool
  mut trace_id : String?
  mut span_id : String?
  /// The synthetic stress trace (size, id, spans) while one is loaded.
  mut large_trace : (Int32, String, Array[@O11y.Span])?
  mut collapsed : Array[String]
  // Profiles.
  profile : @O11y.ProfileNode
  top : Array[(String, Double, Double)]
  mut highlight : String
}

///|
pub fn Playground::new(
  now_ms~ : Double,
  live~ : Bool = true,
  dark~ : Bool = true,
  tab~ : Tab = Metrics,
  width~ : Double = 1280.0,
  height~ : Double = 900.0,
  walk_size~ : Int32 = 1000000,
) -> Playground {
  let start = (now_ms / SAMPLE_STEP_MS).floor() * SAMPLE_STEP_MS
  // Five minutes of history: a deploy, and an incident a minute later.
  let incident = (start - 120000.0, start - 95000.0)
  let annotations : Array[@charts.Annotation] = [
    { time: start - 200000.0, label: "deploy v2.14", },
    { time: incident.0, label: "incident #812", },
  ]
  let traffic = @charts.TimeSeriesStore::new(series=2, max_points=60000)
  let latency = @charts.TimeSeriesStore::new(series=3, max_points=60000)
  let cpu = @charts.TimeSeriesStore::new(series=4, max_points=60000)
  let traffic_chart = @charts.ChartEngine::new(
    ["requests", "errors"],
    window_ms=WINDOW_MS,
    unit="reqps",
    annotations~,
    mark=Area,
  )
  traffic_chart.set_soft_bounds(min=Some(0.0), max=None)
  let latency_chart = @charts.ChartEngine::new(
    ["p50", "p95", "p99"],
    window_ms=WINDOW_MS,
    unit="ms",
    thresholds=[
      { value: SLO_MS, label: "SLO \{SLO_MS.to_int()} ms", dash: true, },
    ],
    annotations~,
  )
  latency_chart.set_soft_bounds(min=Some(0.0), max=None)
  let cpu_chart = @charts.ChartEngine::new(
    ["web-1", "web-2", "web-3", "web-4"],
    window_ms=WINDOW_MS,
    unit="percent",
  )
  cpu_chart.set_soft_bounds(min=Some(0.0), max=Some(100.0))
  let walk = @charts.TimeSeriesStore::new(series=1, max_points=10000000)
  let walk_chart = @charts.ChartEngine::new(["value"], mark=Area)
  let metrics = ServiceMetrics::new(seed=7, incidents=[incident])
  let log_feed = ServiceLogs::new(seed=11, incidents=[incident])
  let profile = @O11y.profile_from_folded(checkout_profile())
  @O11y.sort_profile(profile)
  let m : Playground = {
    start_ms: start,
    now_ms: start,
    sample_t: start - WINDOW_MS,
    live,
    dark,
    was_animating: false,
    input_rendered: false,
    tab,
    width,
    height,
    ticks: 0,
    metrics,
    last: { rate: 0.0, errors: 0.0, p50: 0.0, p95: 0.0, p99: 0.0, cpu: [], },
    traffic,
    latency,
    cpu,
    traffic_chart,
    latency_chart,
    cpu_chart,
    spark_rate: @charts.BatchMemo::new(),
    spark_errors: @charts.BatchMemo::new(),
    spark_p99: @charts.BatchMemo::new(),
    spark_cpu: @charts.BatchMemo::new(),
    heat: @charts.HeatmapStore::new(
      step_ms=1000.0,
      min=5.0,
      max=5000.0,
      buckets=48,
      max_columns=600,
    ),
    latencies: RequestLatencies::new(per_sample=20, seed=13),
    latency_heatmap: false,
    walk,
    walk_chart,
    walk_size: 0,
    heat_input: @charts.Interaction::new(),
    heat_pointer: None,
    waterfall: @O11y.WaterfallView::new(
      @O11y.TraceModel::from_spans([]),
      label_width=280.0,
      max_rows=30,
    ),
    flame: @O11y.FlameView::new(profile),
    services_hover: @charts.ItemHover::new(),
    slowest_hover: @charts.ItemHover::new(),
    durations_hover: @charts.ItemHover::new(),
    scatter_hover: @charts.ItemHover::new(),
    analysis_service: None,
    analysis_cache: None,
    gestures: 0,
    log_feed,
    logs: @O11y.LogStore::new(max_entries=50000),
    log_t: start - WINDOW_MS,
    log_levels: [],
    log_query: "",
    log_selected: None,
    log_page: 0,
    errors_only: false,
    trace_id: None,
    span_id: None,
    large_trace: None,
    collapsed: [],
    profile,
    top: @O11y.top_functions(profile, limit=14),
    highlight: "",
  }
  traffic_chart.attach(traffic)
  latency_chart.attach(latency)
  cpu_chart.attach(cpu)
  walk_chart.attach(walk)
  m.advance(start)
  m.load_walk(walk_size)
  // Open the newest failed trace, as a trace view jumps to the failure.
  match
    m.log_feed.recent(500).iter().find_first(fn(id) { m.trace_failed(id) }) {
    Some(id) => m.open_trace(id)
    None =>
      match m.visible_trace_ids() {
        [id, ..] => m.open_trace(id)
        [] => ()
      }
  }
  m
}

///|
/// Generate samples and log lines up to `now` (no-op for times already
/// covered). Called by `Tick` while live, and once at startup to fill the
/// five-minute history.
pub fn Playground::advance(self : Playground, now : Double) -> Unit {
  if now <= self.now_ms && self.sample_t > now {
    return
  }
  while self.sample_t < now {
    let t = self.sample_t
    let s = self.metrics.next(t)
    self.traffic.append(t, [s.rate, s.errors])
    self.latency.append(t, [s.p50, s.p95, s.p99])
    self.cpu.append(t, s.cpu)
    let failed = if s.rate > 0.0 { s.errors / s.rate } else { 0.0 }
    for v in self.latencies.draw(s, failed) {
      self.heat.add(t, v)
    }
    self.last = s
    self.sample_t = t + SAMPLE_STEP_MS
  }
  if now > self.log_t {
    let lines = self.log_feed.next(self.log_t, now)
    for line in lines {
      self.logs.append(line)
      // Each traced request becomes a heatmap exemplar linking its trace.
      if line.trace_id != "" {
        match self.trace_root(line.trace_id) {
          Some(root) =>
            self.heat.add_exemplar({
              time: line.time_ms,
              value: root.duration_ms,
              id: line.trace_id,
              is_error: root.is_error,
            })
          None => ()
        }
      }
    }
    self.log_t = now
  }
  self.now_ms = self.now_ms.max(now)
}

///|
pub fn Playground::trace_root(self : Playground, id : String) -> @O11y.Span? {
  match self.log_feed.trace(id) {
    Some(spans) => spans.iter().find_first(fn(s) { s.parent_id is None })
    None => None
  }
}

///|
pub fn Playground::trace_failed(self : Playground, id : String) -> Bool {
  match self.log_feed.trace(id) {
    Some(spans) => spans.iter().any(fn(s) { s.is_error })
    None => false
  }
}

///|
/// The newest 40 traces (or the newest 40 that failed, with errors-only on).
pub fn Playground::visible_trace_ids(self : Playground) -> Array[String] {
  if !self.errors_only {
    return self.log_feed.recent(40)
  }
  let out : Array[String] = []
  for id in self.log_feed.recent(500) {
    if out.length() >= 40 {
      break
    }
    if self.trace_failed(id) {
      out.push(id)
    }
  }
  out
}

///|
pub fn Playground::trace_summaries(
  self : Playground,
) -> Array[@O11y.TraceSummary] {
  let spans : Array[@O11y.Span] = []
  for id in self.visible_trace_ids() {
    match self.log_feed.trace(id) {
      Some(s) => spans.append(s)
      None => ()
    }
  }
  @O11y.summarize_traces(spans)
}

///|
pub fn Playground::selected_spans(self : Playground) -> Array[@O11y.Span] {
  match self.trace_id {
    Some(id) => self.trace_spans(id)
    None => []
  }
}

///|
/// Spans of trace `id`: the loaded stress trace, or one from the feed.
pub fn Playground::trace_spans(
  self : Playground,
  id : String,
) -> Array[@O11y.Span] {
  match self.large_trace {
    Some((_, lid, spans)) if lid == id => spans
    _ => self.log_feed.trace(id).unwrap_or([])
  }
}

///|
/// Open a trace with its deepest failed span selected.
pub fn Playground::open_trace(self : Playground, id : String) -> Unit {
  let spans = self.trace_spans(id)
  self.trace_id = Some(id)
  self.collapsed = []
  let model = @O11y.TraceModel::from_spans(spans)
  self.waterfall.set_model(model)
  let mut worst_idx = -1
  let mut worst_depth = -1
  let mut worst_id : String? = None
  let n_rows = model.row_count()
  for i in 0..<n_rows {
    match model.row(i) {
      Some(row) if row.is_error && row.depth > worst_depth => {
        worst_idx = i
        worst_depth = row.depth
        worst_id = Some(row.span_id)
      }
      _ => ()
    }
  }
  self.span_id = worst_id
  // Long traces open scrolled to that span.
  if worst_idx >= 0 {
    self.waterfall.reveal_row(worst_idx)
  }
}

///|
pub fn Playground::load_walk(self : Playground, n : Int32) -> Unit {
  if n == self.walk_size || n <= 0 {
    return
  }
  self.walk.clear()
  let (xs, ys) = random_walk(n, end_ms=self.start_ms, step_ms=1000.0, seed=1)
  self.walk.set_data_owned(xs, [ys])
  self.walk_chart.reset()
  self.walk_size = n
}

///|
/// The engines a gesture on `id` moves (the synced group, or just itself).
pub fn Playground::group(
  self : Playground,
  id : ChartId,
) -> Array[@charts.ChartEngine] {
  match id {
    Walk => [self.walk_chart]
    _ => [self.traffic_chart, self.latency_chart, self.cpu_chart]
  }
}

///|
/// Every time-series engine on the dashboard.
pub fn Playground::all_engines(self : Playground) -> Array[@charts.ChartEngine] {
  [self.traffic_chart, self.latency_chart, self.cpu_chart, self.walk_chart]
}

///|
pub fn Playground::engine(
  self : Playground,
  id : ChartId,
) -> @charts.ChartEngine {
  match id {
    Traffic => self.traffic_chart
    Latency => self.latency_chart
    Cpu => self.cpu_chart
    Walk => self.walk_chart
  }
}

///|
pub fn Playground::log_filter(self : Playground) -> @O11y.LogFilter {
  let levels = if self.log_levels.length() == 4 { [] } else { self.log_levels }
  { levels, text: self.log_query, from_ms: None, to_ms: None, }
}

///|
pub fn Playground::level_shown(
  self : Playground,
  level : @O11y.LogLevel,
) -> Bool {
  self.log_levels.is_empty() || self.log_levels.contains(level)
}

///|
pub let log_page_size : Int32 = 22

///|
/// The log rows on the current page, newest first.
pub fn Playground::log_rows(self : Playground) -> Array[@O11y.LogEntry] {
  let all = self.logs.query(self.log_filter())
  let out : Array[@O11y.LogEntry] = []
  let skip = self.log_page * log_page_size
  let mut i = all.length() - 1 - skip
  while i >= 0 && out.length() < log_page_size {
    out.push(all[i])
    i = i - 1
  }
  out
}

///|
pub fn Playground::selected_log(self : Playground) -> @O11y.LogEntry? {
  match self.log_selected {
    Some((t, msg)) =>
      self.logs
      .query(self.log_filter())
      .iter()
      .find_first(fn(e) { e.time_ms == t && e.message == msg })
    None => None
  }
}

///|
/// Layout: content width inside the window padding, and the width of a
/// chart in a half-width panel.
pub fn Playground::content_width(self : Playground) -> Double {
  (self.width - 40.0).max(if self.compact() { 280.0 } else { 600.0 })
}

///|
/// Window width (points) below which the layout goes to one column: the
/// header stacks its tabs and panel pairs stack (phones).
const COMPACT_WIDTH : Double = 760.0

///|
pub fn Playground::compact(self : Playground) -> Bool {
  self.width > 0.0 && self.width < COMPACT_WIDTH
}

///|
/// A compact window stacks the panel pairs, so a "half" chart is full width.
pub fn Playground::half_chart_width(self : Playground) -> Double {
  if self.compact() {
    return self.full_chart_width()
  }
  ((self.content_width() - 14.0) / 2.0 - 26.0).floor()
}

///|
pub fn Playground::full_chart_width(self : Playground) -> Double {
  (self.content_width() - 26.0).floor()
}

///|
/// Height of each metrics chart: two rows of panels share what the window
/// leaves after the header, stat cards and footer.
pub fn Playground::chart_height(self : Playground) -> Double {
  ((self.height - 238.0) / 2.0 - 84.0).floor().max(160.0)
}

///|
pub fn Playground::chart_width(self : Playground, _id : ChartId) -> Double {
  self.half_chart_width()
}

///|
/// The last two minutes of series `s` of `store`, one value per 2 s
/// (stat-card sparklines).
pub fn Playground::recent(
  _self : Playground,
  store : @charts.TimeSeriesStore,
  s : Int32,
) -> Array[Double] {
  let n = store.length()
  let out : Array[Double] = Array(capacity=64)
  let mut i = (n - 1200).max(0)
  while i < n {
    out.push(store.y(s, i))
    i = i + 20
  }
  out
}

///|
fn Playground::spark_batch(
  self : Playground,
  memo : @charts.BatchMemo[(Int32, Bool)],
  store : @charts.TimeSeriesStore,
  series : Int32,
  color : @color.Color,
) -> Bytes {
  memo.get((store.version(), self.dark), fn() {
    @charts.render_sparkline(
      self.recent(store, series),
      { x: 1.0, y: 1.0, w: 108.0, h: 28.0, },
      color,
      min=Some(0.0),
    ).to_bytes()
  })
}

///|
/// Plot area of chart `id` (canvas coordinates).
pub fn Playground::chart_rect(
  self : Playground,
  id : ChartId,
) -> @charts.PlotRect {
  @charts_ui.time_series_plot_rect(self.chart_width(id), self.chart_height())
}

///|
/// Plot area of the latency heatmap (canvas coordinates).
pub fn Playground::heat_rect(self : Playground) -> @charts.PlotRect {
  @charts_ui.heatmap_rect(self.chart_width(Latency), self.chart_height())
}

///|
fn Playground::count_gestures(
  self : Playground,
  intents : Array[@charts.ChartIntent],
) -> Unit {
  for i in intents {
    match i {
      Pan(_) | Zoom(_, _) | BrushEnd(_, _) => self.gestures = self.gestures + 1
      _ => ()
    }
  }
}

///|
/// Fold or unfold span `id` in the open trace (the waterfall keeps its
/// time window).
pub fn Playground::toggle_span(self : Playground, id : String) -> Unit {
  self.collapsed = if self.collapsed.contains(id) {
    self.collapsed.filter(fn(c) { c != id })
  } else {
    self.collapsed + [id]
  }
  self.waterfall.set_model(
    @O11y.TraceModel::from_spans(
      self.selected_spans(),
      collapsed=self.collapsed,
    ),
  )
}

///|
/// A display frame would advance something: a chart transition is in
/// flight, or the frame that lands one is still owed. Hosts send `Frame`
/// only then, since every delivered message re-renders the view.
pub fn Playground::wants_frame(self : Playground) -> Bool {
  self.was_animating ||
  self.traffic_chart.is_animating() ||
  self.latency_chart.is_animating() ||
  self.cpu_chart.is_animating() ||
  self.walk_chart.is_animating()
}

///|
/// Apply one message. Returns true when the view should re-render.
pub fn Playground::update(self : Playground, msg : Msg) -> Bool {
  let render = self.apply(msg)
  if render && !(msg is (Frame(_) | Tick(_))) {
    self.input_rendered = true
  }
  render
}

///|
fn Playground::apply(self : Playground, msg : Msg) -> Bool {
  match msg {
    Tick(now) => {
      self.ticks = self.ticks + 1
      if self.live {
        self.advance(now)
        true
      } else {
        false
      }
    }
    Frame(now) => {
      let mut animating = false
      if self.traffic_chart.advance(now) {
        animating = true
      }
      if self.latency_chart.advance(now) {
        animating = true
      }
      if self.cpu_chart.advance(now) {
        animating = true
      }
      if self.walk_chart.advance(now) {
        animating = true
      }
      // Render while a transition runs, plus the frame that lands it. A
      // gesture that already re-rendered since the last frame showed this
      // step (its render reads the clock just advanced): skip, and owe the
      // landing frame, so continuous input does not render twice a frame.
      let want = animating || self.was_animating
      let drawn = self.input_rendered
      self.input_rendered = false
      if want && drawn {
        self.was_animating = true
        false
      } else {
        self.was_animating = animating
        want
      }
    }
    Resize(w, h) => {
      let changed = (w - self.width).abs() >= 1.0 ||
        (h - self.height).abs() >= 1.0
      self.width = w
      self.height = h
      changed
    }
    SelectTab(t) => {
      self.tab = t
      true
    }
    ToggleLive => {
      self.live = !self.live
      true
    }
    ToggleScheme => {
      self.dark = !self.dark
      true
    }
    ResetZoom => {
      for e in self.group(Traffic) {
        e.reset()
      }
      self.walk_chart.reset()
      true
    }
    ZoomBack => {
      for e in self.group(Traffic) {
        ignore(e.back())
      }
      true
    }
    ChartInput(id, ev) => {
      let rect = self.chart_rect(id)
      let intents = self.engine(id).interaction().handle(ev, rect)
      self.count_gestures(intents)
      @charts.apply_intents(self.group(id), intents)
    }
    HeatInput(ev) => {
      let rect = self.heat_rect()
      let pointer = match ev {
        Pointer({ phase: Leave | Cancel, .. }) => None
        Pointer({ x, y, .. }) => Some((x, y))
        _ => self.heat_pointer
      }
      let moved = pointer != self.heat_pointer
      self.heat_pointer = pointer
      // Gestures move the shared viewport; hover is the cell readout only.
      let intents = self.heat_input
        .handle(ev, rect)
        .filter(fn(i) { !(i is (Hover(_, _, _) | Leave)) })
      self.count_gestures(intents)
      @charts.apply_intents(self.group(Latency), intents) || moved
    }
    TraceInput(ev) =>
      match
        self.waterfall.handle_input(
          ev,
          @O11yUi.waterfall_rect(self.waterfall, self.full_chart_width()),
        ) {
        Idle => false
        Redraw => true
        Select(id) => {
          self.span_id = Some(id)
          true
        }
        Toggle(id) => {
          self.toggle_span(id)
          true
        }
      }
    TraceOverviewInput(ev) => {
      let changed = self.waterfall.handle_overview_input(
        ev,
        @O11y.waterfall_overview_rect(
          self.full_chart_width(),
          @O11yUi.waterfall_overview_height,
        ),
      )
      if changed {
        self.gestures = self.gestures + 1
      }
      changed
    }
    FlameInput(ev) =>
      self.flame.handle_input(
        ev,
        @O11yUi.flame_rect(self.flame, self.full_chart_width()),
      ) !=
      Idle
    FocusSeries(id, s) => {
      self.engine(id).set_focus(s)
      true
    }
    ItemInput(id, ev) => self.item_input(id, ev)
    ClearService => {
      self.analysis_service = None
      self.analysis_cache = None
      true
    }
    ChartZoomBy(id, factor) => {
      for e in self.group(id) {
        e.zoom_at(0.5, factor)
      }
      true
    }
    ToggleSeries(id, i) => {
      self.engine(id).toggle_series(i)
      true
    }
    SetLatencyHeatmap(on) => {
      self.latency_heatmap = on
      true
    }
    LoadWalk(n) => {
      self.load_walk(n)
      true
    }
    ToggleLevel(level) => {
      let current = if self.log_levels.is_empty() {
        [@O11y.LogLevel::Debug, Info, Warn, Error]
      } else {
        self.log_levels
      }
      let next = if current.contains(level) {
        current.filter(fn(l) { l != level })
      } else {
        current + [level]
      }
      // All on (or all off) means no level filter.
      self.log_levels = if next.length() == 4 || next.is_empty() {
        []
      } else {
        next
      }
      self.log_page = 0
      true
    }
    SetLogQuery(q) => {
      self.log_query = q
      self.log_page = 0
      true
    }
    SelectLog(i) => {
      let rows = self.log_rows()
      if i >= 0 && i < rows.length() {
        let key = (rows[i].time_ms, rows[i].message)
        self.log_selected = if self.log_selected == Some(key) {
          None
        } else {
          Some(key)
        }
      }
      true
    }
    LogPage(delta) => {
      self.log_page = (self.log_page + delta).max(0)
      true
    }
    OpenLargeTrace(n) => {
      let (id, spans) = export_trace(n, self.now_ms - 60000.0)
      self.large_trace = Some((n, id, spans))
      self.open_trace(id)
      self.tab = Traces
      true
    }
    OpenTrace(id) => {
      self.errors_only = false
      self.open_trace(id)
      self.tab = Traces
      true
    }
    ToggleErrorsOnly => {
      self.errors_only = !self.errors_only
      true
    }
    SelectTrace(id) => {
      self.open_trace(id)
      true
    }
    ToggleSpan(id) => {
      self.toggle_span(id)
      true
    }
    SelectSpan(id) => {
      self.span_id = Some(id)
      true
    }
    Highlight(name) => {
      self.highlight = if self.highlight == name { "" } else { name }
      true
    }
  }
}
