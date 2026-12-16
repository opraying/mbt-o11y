///|
/// The Analysis page: item charts over the recent traces (spans per
/// service, slowest operations, the trace-duration distribution and a
/// duration-over-time scatter). Picking a service in the donut filters the
/// other three; picking a bar or a dot opens that trace.

///|
#derive(Eq, Debug)
pub(all) enum ItemId {
  Services
  Slowest
  Durations
  Scatter
}

///|
pub fn ItemId::id(self : ItemId) -> String {
  match self {
    Services => "services"
    Slowest => "slowest"
    Durations => "durations"
    Scatter => "scatter"
  }
}

///|
/// Derived data for the Analysis page (rebuilt when the trace feed or the
/// service filter changes).
pub struct Analysis {
  services : Array[@charts.DonutDatum]
  slowest : Array[@charts.RankedBar]
  /// Slowest trace per ranked operation (opened on pick).
  slowest_trace : Array[String]
  durations : Array[Double]
  histogram : @charts.Histogram
  points : Array[@charts.ScatterPoint]
  scatter_view : @charts.ScatterView
  trace_count : Int32
}

///|
pub let analysis_trace_count : Int32 = 300

///|
fn build_analysis(m : Playground) -> Analysis {
  let ids = m.log_feed.recent(analysis_trace_count)
  let by_service : Map[String, Int32] = Map([])
  let ops : Map[String, Array[(Double, String, Bool)]] = Map([])
  let durations : Array[Double] = []
  let points : Array[@charts.ScatterPoint] = []
  for id in ids {
    guard m.log_feed.trace(id) is Some(spans) else { continue }
    let touches = match m.analysis_service {
      Some(svc) => spans.iter().any(fn(s) { s.service == svc })
      None => true
    }
    for s in spans {
      by_service[s.service] = by_service.get(s.service).unwrap_or(0) + 1
    }
    if !touches {
      continue
    }
    let failed = spans.iter().any(fn(s) { s.is_error })
    for s in spans {
      if m.analysis_service is Some(svc) && s.service != svc {
        continue
      }
      match ops.get(s.name) {
        Some(arr) => arr.push((s.duration_ms, id, s.is_error))
        None => ops[s.name] = [(s.duration_ms, id, s.is_error)]
      }
    }
    match spans.iter().find_first(fn(s) { s.parent_id is None }) {
      Some(root) => {
        durations.push(root.duration_ms)
        points.push({
          x: root.start_ms,
          y: root.duration_ms,
          id,
          label: root.name,
          is_error: failed,
        })
      }
      None => ()
    }
  }
  let services : Array[@charts.DonutDatum] = []
  for name, n in by_service {
    services.push({ label: name, value: n.to_double(), color: None, })
  }
  services.sort_by(fn(a, b) { b.value.compare(a.value) })
  let ranked : Array[(String, Double, Array[(Double, String, Bool)])] = []
  for name, xs in ops {
    let ds = xs.map(fn(x) { x.0 })
    ranked.push((name, @charts.quantile(ds, 0.95), xs))
  }
  ranked.sort_by(fn(a, b) { b.1.compare(a.1) })
  let slowest : Array[@charts.RankedBar] = []
  let slowest_trace : Array[String] = []
  for r in ranked {
    if slowest.length() >= 8 {
      break
    }
    let (name, p95, xs) = r
    let ds = xs.map(fn(x) { x.0 })
    let errors = xs.filter(fn(x) { x.2 }).length()
    let mut worst = xs[0]
    for x in xs {
      if x.0 > worst.0 {
        worst = x
      }
    }
    slowest.push({
      label: name,
      value: p95,
      details: [
        ("calls", xs.length().to_string()),
        ("p50", @charts.format_value(@charts.quantile(ds, 0.5), unit="ms")),
        ("max", @charts.format_value(worst.0, unit="ms")),
        ("errors", errors.to_string()),
      ],
      color: None,
    })
    slowest_trace.push(worst.1)
  }
  {
    services,
    slowest,
    slowest_trace,
    durations,
    histogram: @charts.histogram_of(durations, bins=28, log=true),
    points,
    scatter_view: @charts.scatter_view_of(points),
    trace_count: m.log_feed.trace_count(),
  }
}

///|
/// The Analysis data, cached until new traces arrive or the filter moves.
pub fn Playground::analysis(self : Playground) -> Analysis {
  match self.analysis_cache {
    Some(a) if a.trace_count == self.log_feed.trace_count() => a
    _ => {
      let a = build_analysis(self)
      self.analysis_cache = Some(a)
      a
    }
  }
}

///|
pub fn Playground::item_hover(
  self : Playground,
  id : ItemId,
) -> @charts.ItemHover {
  match id {
    Services => self.services_hover
    Slowest => self.slowest_hover
    Durations => self.durations_hover
    Scatter => self.scatter_hover
  }
}

///|
/// Canvas size and plot rect of each Analysis chart.
pub fn Playground::item_size(
  self : Playground,
  _id : ItemId,
) -> (Double, Double) {
  (self.half_chart_width(), self.chart_height())
}

///|
pub fn Playground::item_rect(
  self : Playground,
  id : ItemId,
) -> @charts.PlotRect {
  let (w, h) = self.item_size(id)
  match id {
    Services => @charts_ui.item_rect(w, h)
    Slowest => @charts_ui.item_rect(w, h)
    Durations => @charts_ui.item_rect(w, h, bottom=18.0)
    Scatter => @charts_ui.item_rect(w, h, left=48.0, bottom=18.0)
  }
}

///|
/// Item under canvas `(x, y)` of chart `id`.
pub fn Playground::item_hit(
  self : Playground,
  id : ItemId,
  x : Double,
  y : Double,
) -> Int32? {
  let a = self.analysis()
  let rect = self.item_rect(id)
  match id {
    Services => @charts.donut_hit(a.services, rect, x, y)
    Slowest => @charts.ranked_hit(a.slowest, rect, x, y, label_width=200.0)
    Durations => @charts.histogram_hit(a.histogram, rect, x, y)
    Scatter => @charts.scatter_hit(a.points, a.scatter_view, rect, x, y)
  }
}

///|
pub fn Playground::item_count(self : Playground, id : ItemId) -> Int32 {
  let a = self.analysis()
  match id {
    Services => a.services.length()
    Slowest => a.slowest.length()
    Durations => a.histogram.counts.length()
    Scatter => a.points.length()
  }
}

///|
/// Apply an item pick; returns whether the view changed.
fn Playground::pick_item(self : Playground, id : ItemId, i : Int32) -> Bool {
  let a = self.analysis()
  match id {
    Services => {
      let name = a.services[i].label
      self.analysis_service = if self.analysis_service == Some(name) {
        None
      } else {
        Some(name)
      }
      self.analysis_cache = None
      for h in [self.slowest_hover, self.durations_hover, self.scatter_hover] {
        h.clear()
      }
      true
    }
    Slowest => {
      self.errors_only = false
      self.open_trace(a.slowest_trace[i])
      self.tab = Traces
      true
    }
    Durations => false
    Scatter => {
      self.errors_only = false
      self.open_trace(a.points[i].id)
      self.tab = Traces
      true
    }
  }
}

///|
fn Playground::item_input(
  self : Playground,
  id : ItemId,
  ev : @UiHostCore.InputEvent,
) -> Bool {
  let count = self.item_count(id)
  match
    self
    .item_hover(id)
    .handle(ev, self.item_rect(id), count, fn(x, y) { self.item_hit(id, x, y) }) {
    Idle => false
    Redraw => true
    Pick(i) => if i < count { self.pick_item(id, i) } else { false }
  }
}

///|
fn item_panel(
  m : Playground,
  id : ItemId,
  title_text : String,
  hint : String,
  extra : Array[Node],
) -> Node {
  let a = m.analysis()
  let t = theme(m)
  let (w, h) = m.item_size(id)
  let rect = m.item_rect(id)
  let hover = m.item_hover(id)
  let hv = hover.hovered()
  let (batch, tip) = match id {
    Services =>
      (
        @charts.render_donut(a.services, rect, t, hover=hv, caption="spans"),
        @charts.donut_tooltip(a.services, rect, hover, t),
      )
    Slowest =>
      (
        @charts.render_ranked_bars(
          a.slowest,
          rect,
          t,
          hover=hv,
          unit="ms",
          label_width=200.0,
        ),
        @charts.ranked_tooltip(
          a.slowest,
          rect,
          hover,
          t,
          unit="ms",
          label_width=200.0,
        ),
      )
    Durations => {
      let ds = a.durations
      let markers = if ds.is_empty() {
        []
      } else {
        [
          ("p50", @charts.quantile(ds, 0.5)),
          ("p95", @charts.quantile(ds, 0.95)),
          ("p99", @charts.quantile(ds, 0.99)),
        ]
      }
      (
        @charts.render_histogram(
          a.histogram,
          rect,
          t,
          hover=hv,
          unit="ms",
          markers~,
        ),
        @charts.histogram_tooltip(a.histogram, rect, hover, t, unit="ms"),
      )
    }
    Scatter =>
      (
        @charts.render_scatter(
          a.points,
          a.scatter_view,
          rect,
          t,
          hover=hv,
          unit="ms",
        ),
        @charts.scatter_tooltip(
          a.points,
          a.scatter_view,
          rect,
          hover,
          t,
          unit="ms",
        ),
      )
  }
  panel(w + 26.0, testid="panel-" + id.id(), [
    row([title(title_text), @UiNative.spacer(), ..extra]),
    @charts_ui.item_chart(
      batch,
      tip,
      w,
      h,
      on_input=Some(fn(ev) { Some(ItemInput(id, ev)) }),
      id="item-" + id.id(),
    ),
    caption(hint),
  ])
}

///|
fn analysis_page(m : Playground) -> Node {
  let a = m.analysis()
  let filter : Array[Node] = match m.analysis_service {
    Some(svc) =>
      [
        caption("service: " + svc, testid="analysis-filter"),
        @UiNative.button(
          "Clear",
          on_press=ClearService,
          testid="analysis-clear",
        ),
      ]
    None => [caption("\{a.points.length()} traces")]
  }
  @UiNative.vstack(spacing=14.0, testid="page-analysis", [
    pair(
      m,
      item_panel(
        m,
        Services,
        "Spans by service",
        "hover a slice · click to filter the other charts",
        filter,
      ),
      item_panel(
        m,
        Slowest,
        "Slowest operations · p95",
        "click a bar to open its slowest trace",
        [],
      ),
    ),
    pair(
      m,
      item_panel(
        m,
        Durations,
        "Trace duration distribution",
        "log-spaced bins · p50 / p95 / p99 markers",
        [],
      ),
      item_panel(
        m,
        Scatter,
        "Trace duration over time",
        "red: failed · click a dot to open the trace · ← → walk",
        [],
      ),
    ),
  ])
}
