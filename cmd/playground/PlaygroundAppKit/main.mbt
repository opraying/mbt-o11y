///|
/// Command line:
///   PlaygroundAppKit.exe [--tab metrics|logs|traces|profiles|analysis]
///                        [--light] [--paused] [--width W] [--height H]
///                        [--fps N] [--smoke-test [--screenshots DIR]]
///                        [--perf [--perf-filter S] [--perf-loops N]]
///                        [--perf-live SECONDS] [--cg-paths]
///
/// `--smoke-test` drives the live window through every page (clicks,
/// zoom, tab switches, scheme toggle), asserts on the model and the mounted
/// tree, optionally writes one PNG per step into DIR, then quits.
/// `--cg-paths` draws every band and stroke with CoreGraphics' own path
/// fill and stroke instead of the batch replay's rasterizers (A/B timing).

///|
priv struct Args {
  mut tab : @app.Tab
  mut dark : Bool
  mut live : Bool
  mut width : Double
  mut height : Double
  mut fps : Double
  mut smoke : Bool
  mut shots : String?
  mut perf : Bool
  mut perf_loops : Int32
  mut perf_filter : String
  mut perf_live : Double
}

///|
fn parse_args() -> Args {
  let a : Args = {
    tab: Metrics,
    dark: true,
    live: true,
    width: 1320.0,
    height: 920.0,
    fps: 4.0,
    smoke: false,
    shots: None,
    perf: false,
    perf_loops: 1,
    perf_filter: "",
    perf_live: 0.0,
  }
  let argv = @env.args()
  let num = fn(s : String, d : Double) {
    @UiHostCore.parse_double_wire(s).unwrap_or(d)
  }
  let mut i = 1
  while i < argv.length() {
    let next = if i + 1 < argv.length() { Some(argv[i + 1]) } else { None }
    match (argv[i], next) {
      ("--tab", Some(v)) => {
        a.tab = @app.Tab::from_id(v).unwrap_or(Metrics)
        i += 1
      }
      ("--width", Some(v)) => {
        a.width = num(v, a.width)
        i += 1
      }
      ("--height", Some(v)) => {
        a.height = num(v, a.height)
        i += 1
      }
      ("--fps", Some(v)) => {
        a.fps = num(v, a.fps).max(0.5).min(30.0)
        i += 1
      }
      ("--screenshots", Some(v)) => {
        a.shots = Some(v)
        i += 1
      }
      ("--light", _) => a.dark = false
      ("--paused", _) => a.live = false
      ("--smoke-test", _) => a.smoke = true
      ("--perf", _) => a.perf = true
      // A/B: route every band and stroke through CoreGraphics' own paths.
      ("--cg-paths", _) => @CoreGraphics.cg_batch_set_fast_paths(false)
      ("--perf-live", Some(v)) => {
        a.perf_live = num(v, 5.0).max(1.0)
        i += 1
      }
      ("--perf-filter", Some(v)) => {
        a.perf_filter = v
        i += 1
      }
      ("--perf-loops", Some(v)) => {
        a.perf_loops = num(v, 1.0).to_int().max(1)
        i += 1
      }
      (other, _) => println("o11y playground: ignoring argument " + other)
    }
    i += 1
  }
  a
}

///|
fn now_ms() -> Double {
  @env.now().to_double()
}

///|
fn check(cond : Bool, what : String) -> Unit {
  if !cond {
    abort("o11y playground smoke test FAILED: " + what)
  }
}

///|
fn main {
  let args = parse_args()
  let app = @AppKit.ns_app()
  ignore(
    app.set_activation_policy(@AppKit.NSApplicationActivationPolicy::regular()),
  )
  let window = @UiAppKit.make_vibrant_window(
    title="o11y playground — " + args.tab.label(),
    width=args.width,
    height=args.height,
    min_width=1000.0,
    min_height=640.0,
  )
  let (surface, root) = @UiAppKit.mount_window(
    window,
    @app.playground_app(
      now_ms=now_ms(),
      live=args.live,
      dark=args.dark,
      tab=args.tab,
      width=args.width,
      height=args.height,
    ),
    (),
    setup_session=fn(surface, sess) {
      @UiAppKit.register_canvas_view(surface, sess)
    },
  )
  // Window appearance follows the model's scheme (toggled from the header).
  let applied_dark : Ref[Bool?] = Ref(None)
  let sync_scheme = fn() {
    let dark = root.model().dark
    if applied_dark.val != Some(dark) {
      applied_dark.val = Some(dark)
      @UiAppKit.set_app_appearance(app, Some(dark))
      root.set_dark_mode(dark)
    }
  }
  ignore(root.session().add_after_flush_hook(sync_scheme))
  sync_scheme()
  // Window size → Resize (charts are drawn at fixed pixel widths).
  let last_size : Ref[(Double, Double)] = Ref((0.0, 0.0))
  let sync_size = fn() {
    match window.content_view() {
      Some(v) => {
        let (_, _, w, h) = v.frame_rect()
        if (w - last_size.val.0).abs() >= 1.0 ||
          (h - last_size.val.1).abs() >= 1.0 {
          last_size.val = (w, h)
          root.send(Resize(w, h))
        }
      }
      None => ()
    }
  }
  sync_size()
  let timers : Array[@Foundation.NSTimer] = []
  // `--perf-live`: main-thread time spent per tick / display frame while
  // the dashboard runs live (each send is flushed so its render is timed).
  let busy = LiveBusy::new()
  let timed = fn(kind : Int32, msg : @app.Msg) {
    if args.perf_live > 0.0 {
      let t0 = now_ms()
      root.send(msg)
      if root.needs_flush() {
        root.flush()
      }
      busy.add(kind, now_ms() - t0)
    } else {
      root.send(msg)
    }
  }
  timers.push(
    @Foundation.NSTimer::scheduled_timer_with_time_interval_repeats(
      1.0 / args.fps,
      true,
      block=fn(_t) {
        sync_size()
        // Every delivered message re-renders: a paused dashboard skips ticks.
        if root.model().live {
          timed(0, Tick(now_ms()))
        }
      },
    ),
  )
  // Display frames for chart transitions (y-domain, focus dim); the model
  // only re-renders while one is running.
  timers.push(
    @Foundation.NSTimer::scheduled_timer_with_time_interval_repeats(
      1.0 / 60.0,
      true,
      block=fn(_t) {
        if root.model().wants_frame() {
          timed(1, Frame(now_ms()))
        }
      },
    ),
  )
  let app_del = @AppKit.app_delegate(
    should_terminate_after_last_window_closed=fn(_) { true },
    on_will_terminate=fn(_) {
      for t in timers {
        t.invalidate()
      }
      root.dispose()
      surface.close()
    },
  )
  match app_del {
    Some(del) =>
      app.set_delegate(
        Some(@AppKit.NSApplicationDelegate::from_object(del.as_object())),
      )
    None => ()
  }
  window.make_key_and_order_front()
  if args.perf_live > 0.0 {
    timers.push(
      @Foundation.NSTimer::scheduled_timer_with_time_interval_repeats(
        args.perf_live,
        false,
        block=fn(_t) {
          busy.report(args.perf_live)
          root.dispose()
          surface.close()
          app.stop_and_wake()
        },
      ),
    )
  } else if args.perf {
    timers.push(
      @Foundation.NSTimer::scheduled_timer_with_time_interval_repeats(
        1.0,
        false,
        block=fn(_t) {
          run_perf(root, surface, window, args.perf_loops, args.perf_filter)
          root.dispose()
          surface.close()
          app.stop_and_wake()
        },
      ),
    )
  } else if args.smoke {
    // Each step runs on its own timer turn so the window repaints between.
    let shot = fn(name : String) {
      root.relayout()
      match args.shots {
        Some(dir) => {
          let path = dir + "/" + name + ".png"
          check(surface.capture_window_png(path), "capture " + path)
          println("screenshot " + path)
        }
        None => ()
      }
    }
    let m = root.model()
    let send = fn(msg : @app.Msg) {
      root.send(msg)
      root.flush()
    }
    // Native subviews beside the layer `testid` (the chart's zstack).
    let layer_count = fn(testid : String) -> Int32 {
      guard surface.node_by_testid(testid) is Some(id) else { return -1 }
      guard surface.view_of(id) is Some(v) else { return -1 }
      guard v.superview() is Some(z) else { return -1 }
      let n = z.subviews().len()
      println("layers beside \{testid}: \{n}")
      n
    }
    // A step that calls `settle(false, ..)` runs again on the next tick, up to
    // five times, before failing: for exit animations that need the main
    // thread after a blocking step.
    let again = Ref(false)
    let tries = Ref(0)
    let settle = fn(ok : Bool, what : String) {
      if ok {
        tries.val = 0
      } else if tries.val < 5 {
        tries.val = tries.val + 1
        again.val = true
      } else {
        check(false, what)
      }
    }
    let steps : Array[(String, () -> Unit)] = [
      (
        "metrics",
        fn() {
          check(
            surface.node_by_testid("page-metrics") is Some(_),
            "metrics page",
          )
          check(
            surface.node_by_testid("panel-traffic") is Some(_),
            "traffic panel",
          )
          check(m.traffic.length() >= 2900, "five minutes of history")
          shot("01-metrics")
        },
      ),
      (
        "hover",
        fn() {
          // Real window events: synthetic NSEvents through the window, the
          // same path a mouse takes.
          let plot = m.chart_rect(Traffic)
          let (cx, cy) = (plot.x + plot.w * 0.6, plot.y + plot.h * 0.5)
          check(
            surface.send_mouse_testid("chart-traffic-canvas", Move, cx, cy),
            "move over traffic",
          )
          root.flush()
          check(m.traffic_chart.cursor_index() >= 0, "hover sets the cursor")
          check(m.cpu_chart.cursor_index() >= 0, "hover cursor synced to cpu")
          check(
            surface.node_by_testid("chart-traffic-tooltip") is Some(_),
            "tooltip card under the pointer",
          )
          // Leaving the chart removes the card from the window too.
          check(
            surface.send_mouse_testid("panel-traffic", Move, 4.0, 4.0),
            "move off the chart",
          )
          root.flush()
          check(m.traffic_chart.cursor_index() < 0, "leave clears the cursor")
        },
      ),
      (
        "hover-exit",
        fn() {
          // The card faded out (presence exit) and left the window.
          check(layer_count("chart-traffic-plot") == 2, "card view removed")
          let plot = m.chart_rect(Traffic)
          let (cx, cy) = (plot.x + plot.w * 0.6, plot.y + plot.h * 0.5)
          check(
            surface.send_mouse_testid("chart-traffic-canvas", Move, cx, cy),
            "move over traffic again",
          )
          root.flush()
          check(layer_count("chart-traffic-plot") == 3, "card view back")
          // Legend hover focuses p99; the others dim.
          send(FocusSeries(Latency, Some(2)))
          check(m.latency_chart.focus() == Some(2), "legend focus")
          shot("02-metrics-hover")
          send(FocusSeries(Latency, None))
        },
      ),
      (
        "drag",
        fn() {
          let plot = m.chart_rect(Traffic)
          let y = plot.y + plot.h * 0.5
          let (v0, v1) = m.traffic_chart.viewport()
          // Zoom in first (Cmd+wheel) so a pan has room to move.
          check(
            surface.send_wheel_testid(
              "chart-traffic-canvas",
              plot.x + plot.w * 0.5,
              y,
              0.0,
              120.0,
              mods={ ..@UiHostCore.InputModifiers::none(), meta: true, },
            ),
            "cmd+wheel",
          )
          root.flush()
          let (z0, z1) = m.traffic_chart.viewport()
          check(z1 - z0 < v1 - v0, "cmd+wheel zooms in")
          check(!m.cpu_chart.following(), "zoom is synced to cpu")
          check(
            surface.drag_testid(
              "chart-traffic-canvas",
              (plot.x + plot.w * 0.5, y),
              (plot.x + plot.w * 0.8, y),
            ),
            "drag",
          )
          root.flush()
          let (p0, _) = m.traffic_chart.viewport()
          check(p0 < z0, "drag right pans back in time")
          check((m.latency_chart.viewport().0 - p0).abs() < 1.0, "pan synced")
          // Shift+drag brushes a range and zooms to it.
          check(
            surface.drag_testid(
              "chart-latency-canvas",
              (plot.x + plot.w * 0.3, y),
              (plot.x + plot.w * 0.6, y),
              mods={ ..@UiHostCore.InputModifiers::none(), shift: true, },
            ),
            "shift drag",
          )
          root.flush()
          let (b0, b1) = m.traffic_chart.viewport()
          check(b1 - b0 < z1 - z0, "brush zooms to the range")
          shot("03-metrics-brushed")
          // Keys go to the chart that took the last click.
          check(surface.send_key("Backspace"), "backspace")
          root.flush()
          check(
            (m.traffic_chart.viewport().0 - p0).abs() < 1.0,
            "backspace steps back",
          )
          check(surface.send_key("0"), "key 0")
          root.flush()
          check(m.traffic_chart.following(), "0 resets and follows")
        },
      ),
      (
        "heatmap",
        fn() {
          check(surface.click_testid("latency-heat"), "click latency-heat")
          check(m.latency_heatmap, "heatmap view on")
          check(surface.click_testid("walk-size-5000000"), "click 5M walk")
          check(m.walk.length() == 5000000, "5M walk loaded")
          let hr = m.heat_rect()
          check(
            surface.send_mouse_testid(
              "latency-heatmap-canvas",
              Move,
              hr.x + hr.w * 0.8,
              hr.y + hr.h * 0.7,
            ),
            "move over heatmap",
          )
          root.flush()
          check(
            surface.node_by_testid("latency-heatmap-tooltip") is Some(_),
            "heatmap cell readout",
          )
          // Pointer is over the heatmap: no card is left on the other charts.
          check(m.traffic_chart.cursor_index() < 0, "traffic cursor cleared")
          // Their cards are fading out (presence exit): no longer addressable,
          // and gone from the window by the next step.
          check(
            surface.node_by_testid("chart-traffic-tooltip") is None,
            "no traffic card",
          )
          check(
            surface.node_by_testid("chart-cpu-tooltip") is None,
            "no cpu card",
          )
          shot("04-metrics-heatmap")
          check(surface.click_testid("reset-zoom"), "click reset-zoom")
          check(m.traffic_chart.following(), "reset follows again")
        },
      ),
      (
        "heatmap-settle",
        fn() {
          // The cards that left on the heatmap step finish fading out once the
          // main thread is free again (loading the 5M walk blocks it).
          settle(
            layer_count("chart-traffic-plot") == 2 &&
            layer_count("chart-cpu-plot") == 2,
            "no stale traffic / cpu card",
          )
        },
      ),
      (
        "logs",
        fn() {
          send(SelectTab(Logs))
          check(surface.node_by_testid("page-logs") is Some(_), "logs page")
          check(surface.click_testid("level-debug"), "toggle debug level")
          check(!m.level_shown(Debug), "debug hidden")
          send(SelectLog(0))
          check(m.log_selected is Some(_), "log selected")
          shot("05-logs")
        },
      ),
      (
        "traces",
        fn() {
          send(SelectTab(Traces))
          check(surface.node_by_testid("page-traces") is Some(_), "traces page")
          check(m.trace_id is Some(_), "a trace is open")
          check(m.span_id is Some(_), "deepest failed span selected")
          check(surface.node_by_testid("span-title") is Some(_), "span details")
          // Brush the overview strip: the rows zoom to that window.
          let w = m.full_chart_width()
          check(
            surface.drag_testid(
              "waterfall-overview",
              (w * 0.05, 15.0),
              (w * 0.45, 15.0),
            ),
            "overview brush",
          )
          root.flush()
          check(m.waterfall.zoomed(), "overview brush zooms the waterfall")
          // Hover the second row: span readout.
          let y = m.waterfall.axis_height + m.waterfall.row_height * 1.5
          check(
            surface.send_mouse_testid("waterfall-canvas", Move, w * 0.3, y),
            "move over a span",
          )
          root.flush()
          check(m.waterfall.hover_row() == Some(1), "hover row")
          check(
            surface.node_by_testid("waterfall-tooltip") is Some(_),
            "span readout",
          )
          shot("06-traces-zoomed")
          // Esc on the overview shows the whole trace again.
          check(surface.send_key("Escape"), "escape")
          root.flush()
          check(!m.waterfall.zoomed(), "escape resets the waterfall")
          check(surface.click_testid("errors-only"), "errors only")
          check(m.errors_only, "errors-only on")
        },
      ),
      (
        "large trace",
        fn() {
          // A 10k-span export job: one screenful of rows, scrolled to its
          // deepest failure, wheel scrolls the rest.
          check(surface.click_testid("large-trace-10000"), "open 10k trace")
          root.flush()
          let wf = m.waterfall
          check(wf.model().row_count() > 5000, "10k-span trace open")
          check(wf.scrollable(), "long trace scrolls")
          check(wf.first_row() > 0, "opened at the failed span")
          let w = m.full_chart_width()
          let y = wf.axis_height + wf.row_height * 4.5
          let before = wf.first_row()
          check(
            surface.send_wheel_testid(
              "waterfall-canvas",
              w * 0.5,
              y,
              0.0,
              200.0,
            ),
            "wheel over the rows",
          )
          root.flush()
          check(wf.first_row() < before, "wheel scrolls the rows")
          check(
            surface.send_mouse_testid("waterfall-canvas", Move, w * 0.5, y),
            "hover a row",
          )
          root.flush()
          check(wf.hover_row() == Some(wf.first_row() + 4), "hover row in view")
          check(
            surface.node_by_testid("waterfall-tooltip") is Some(_),
            "span readout on a long trace",
          )
          shot("07-traces-10k")
        },
      ),
      (
        "profiles",
        fn() {
          send(SelectTab(Profiles))
          check(surface.click_testid("top-fn-0"), "click top function")
          check(m.highlight != "", "highlight set")
          check(surface.node_by_testid("flame-match") is Some(_), "match line")
          // Click a depth-2 frame: the flame graph zooms into it.
          let y = 4.0 + m.flame.row_h * 2.5
          check(
            surface.send_mouse_testid("flame-canvas", Down, 40.0, y),
            "down",
          )
          check(surface.send_mouse_testid("flame-canvas", Up, 40.0, y), "up")
          root.flush()
          check(m.flame.zoomed(), "click zooms into the frame")
          check(
            surface.send_mouse_testid(
              "flame-canvas",
              Move,
              120.0,
              y + m.flame.row_h,
            ),
            "move over a frame",
          )
          root.flush()
          check(
            surface.node_by_testid("flame-tooltip") is Some(_),
            "frame readout",
          )
          shot("08-profiles")
        },
      ),
      (
        "analysis",
        fn() {
          send(SelectTab(Analysis))
          check(
            surface.node_by_testid("page-analysis") is Some(_),
            "analysis page",
          )
          let a = m.analysis()
          check(a.points.length() > 0, "traces to analyse")
          // Hover the first donut slice at its mid angle.
          let rect = m.item_rect(@app.ItemId::Services)
          let spans = @charts.donut_angles(a.services)
          let mid = (spans[0].0 + spans[0].1) / 2.0
          let r = rect.w.min(rect.h) / 2.0 - 6.0
          let dx = rect.x + rect.w / 2.0 + r * 0.8 * @math.sin(mid)
          let dy = rect.y + rect.h / 2.0 - r * 0.8 * @math.cos(mid)
          check(
            surface.send_mouse_testid("item-services-canvas", Move, dx, dy),
            "move over slice",
          )
          root.flush()
          check(m.services_hover.hovered() == Some(0), "slice hovered")
          check(
            surface.node_by_testid("item-services-tooltip") is Some(_),
            "slice readout",
          )
          // Hover the slowest point of the scatter.
          let sr = m.item_rect(@app.ItemId::Scatter)
          let mut slow = 0
          for i, p in a.points {
            if p.y > a.points[slow].y {
              slow = i
            }
          }
          let (px, py) = @charts.scatter_position(
            a.scatter_view,
            sr,
            a.points[slow],
          )
          check(
            surface.send_mouse_testid("item-scatter-canvas", Move, px, py),
            "move over dot",
          )
          root.flush()
          check(
            surface.node_by_testid("item-scatter-tooltip") is Some(_),
            "dot readout",
          )
          shot("09-analysis")
          // Click the slice: the other charts filter to that service.
          check(
            surface.send_mouse_testid("item-services-canvas", Down, dx, dy),
            "down",
          )
          check(
            surface.send_mouse_testid("item-services-canvas", Up, dx, dy),
            "up",
          )
          root.flush()
          check(m.analysis_service is Some(_), "service filter")
          check(surface.click_testid("analysis-clear"), "clear filter")
          check(m.analysis_service is None, "filter cleared")
          // Click the slowest dot: its trace opens.
          let id = a.points[slow].id
          check(
            surface.send_mouse_testid("item-scatter-canvas", Down, px, py),
            "down",
          )
          check(
            surface.send_mouse_testid("item-scatter-canvas", Up, px, py),
            "up",
          )
          root.flush()
          check(
            m.tab == Traces && m.trace_id == Some(id),
            "dot opens its trace",
          )
        },
      ),
      (
        "light",
        fn() {
          send(SelectTab(Metrics))
          check(surface.click_testid("scheme"), "toggle scheme")
          check(!m.dark, "light scheme")
          shot("10-metrics-light")
        },
      ),
      (
        "live",
        fn() {
          let before = m.traffic.length()
          check(m.live, "live")
          // Frame cost of a live tick on the metrics page: append samples,
          // rebuild four chart batches, reconcile, lay out.
          let t_start = now_ms()
          let frames = 20
          for i in 0..<frames {
            send(Tick(t_start + 1000.0 + i.to_double() * 250.0))
          }
          let per_frame = (now_ms() - t_start) / frames.to_double()
          println("live tick + render: \{per_frame.round().to_int()} ms/frame")
          let (partial, worst) = check_plot_damage(m, fn(i) {
            send(Tick(t_start + 7000.0 + i.to_double() * 250.0))
          })
          println("partial plot frames: \{partial}, worst error \{worst}")
          check(partial > 0 && worst <= 2, "partial frames match full ones")
          check(m.traffic.length() > before, "tick appends samples")
          check(surface.click_testid("live"), "pause")
          check(!m.live, "paused")
          println(
            "o11y playground smoke test: PASS (ticks=\{m.ticks} samples=\{m.traffic.length()} logs=\{m.logs.length()} gestures=\{m.gestures})",
          )
        },
      ),
    ]
    let next = Ref(0)
    timers.push(
      @Foundation.NSTimer::scheduled_timer_with_time_interval_repeats(
        0.8,
        true,
        block=fn(t) {
          if next.val >= steps.length() {
            t.invalidate()
            root.dispose()
            surface.close()
            app.stop_and_wake()
            return
          }
          let (name, step) = steps[next.val]
          println("step " + name)
          again.val = false
          step()
          if !again.val {
            next.val = next.val + 1
          }
        },
      ),
    )
  } else {
    app.activate()
  }
  app.run()
  ignore(app_del)
  ignore(timers)
}

///|
/// `--perf`: real window input against each interactive chart, timed per
/// event (dispatch + update + view + reconcile + layout + display). With
/// `--perf-filter S` only the sections whose name contains S run.
fn run_perf(
  root : @UiNativeReconciler.MountedNativeRoot[Int32, @app.Playground, @app.Msg],
  surface : @HostAppKit.AppKitSurface,
  window : @AppKit.NSWindow,
  loops : Int32,
  filter : String,
) -> Unit {
  let m = root.model()
  let send = fn(msg : @app.Msg) {
    root.send(msg)
    root.flush()
  }
  if m.live {
    send(ToggleLive)
  }
  let frame = fn() {
    root.flush()
    root.relayout()
    window.display()
  }
  let time = fn(name : String, n : Int32, f : (Int32) -> Unit) {
    frame()
    let t0 = now_ms()
    for i in 0..<n {
      f(i)
      frame()
    }
    let per = (now_ms() - t0) / n.to_double()
    println("perf \{name}: \{(per * 100.0).round() / 100.0} ms/event over \{n}")
  }
  let section = fn(name : String, body : () -> Unit) {
    if filter == "" || name.contains(filter) {
      body()
    }
  }
  // Pointer x sweeping 20%..80% of a rect, 40 positions.
  let sweep = fn(x : Double, w : Double, i : Int32) {
    x + w * (0.2 + 0.6 * ((i % 40).to_double() / 40.0))
  }
  // Drag offsets back and forth around the press point.
  let wobble = fn(i : Int32) {
    let dx = if i / 30 % 2 == 0 { 4.0 } else { -4.0 }
    dx * (i % 30).to_double()
  }
  let mods_cmd = { ..@UiHostCore.InputModifiers::none(), meta: true, }
  // Hover, drag pan and wheel zoom over one chart canvas.
  let gestures = fn(
    label : String,
    testid : String,
    plot : @charts.PlotRect,
    zoom_dy : Double,
  ) {
    let y = plot.y + plot.h * 0.5
    let cx = plot.x + plot.w / 2.0
    time("hover " + label, 120, fn(i) {
      ignore(
        surface.send_mouse_testid(testid, Move, sweep(plot.x, plot.w, i), y),
      )
    })
    ignore(
      surface.send_wheel_testid(testid, cx, y, 0.0, zoom_dy, mods=mods_cmd),
    )
    ignore(surface.send_mouse_testid(testid, Down, cx, y))
    time("drag " + label, 120, fn(i) {
      ignore(surface.send_mouse_testid(testid, Drag, cx + wobble(i), y))
    })
    ignore(surface.send_mouse_testid(testid, Up, cx, y))
    time("wheel zoom " + label, 60, fn(i) {
      let dy = if i / 15 % 2 == 0 { zoom_dy / 6.0 } else { -zoom_dy / 6.0 }
      ignore(surface.send_wheel_testid(testid, cx, y, 0.0, dy, mods=mods_cmd))
    })
    send(ResetZoom)
  }
  // Simulated wall clock for live ticks (each tick is 250 ms of new data).
  let clock = Ref(now_ms())
  for _ in 0..<loops {
    section("raster", fn() {
      send(SelectTab(Metrics))
      let scale = window.backing_scale_factor()
      // Time one rasterization of each chart's plot layer, then of each
      // command kind alone (state commands kept), on a fresh bitmap.
      let raster_ms = fn(
        pw : Int32,
        ph : Int32,
        cmds : Array[@UiCanvas.DrawBatchCmd],
        n : Int32,
      ) {
        let t0 = now_ms()
        for _ in 0..<n {
          let px_w = (pw.to_double() * scale).round().to_int()
          let px_h = (ph.to_double() * scale).round().to_int()
          // The canvas layer's own path: a fresh bitmap handed to the image.
          match
            @CoreGraphics.cg_render_rgba8_image(px_w, px_h, fn(raw) {
              ignore(
                @HostAppleCg.replay_hdb1_on_cg_context(raw, ph, cmds, scale~),
              )
            }) {
            Some(img) => img.release()
            None => ()
          }
        }
        (now_ms() - t0) / n.to_double()
      }
      let is_state = fn(c : @UiCanvas.DrawBatchCmd) {
        c
        is (Save
        | Restore
        | Translate(_, _)
        | Scale(_, _)
        | Rotate(_)
        | SetAlpha(_)
        | ClipRect(_, _, _, _)
        | ClipRoundRect(_, _, _, _, _, _))
      }
      let kinds : Array[(String, (@UiCanvas.DrawBatchCmd) -> Bool)] = [
        ("solid fills", fn(c) { c is FillPath(_, _, Solid(_, _, _, _)) }),
        (
          "gradient fills",
          fn(c) { c is FillPath(_, _, LinearGradient(_, _, _, _, _)) },
        ),
        ("bands", fn(c) { c is FillBand(_, _, _, _, _) }),
        ("strokes", fn(c) { c is StrokePath(_, _, _) }),
        ("text", fn(c) { c is DrawText(_, _, _, _, _, _, _, _, _, _) }),
        (
          "other",
          fn(c) {
            !(c
            is (FillPath(_, _, _)
            | FillBand(_, _, _, _, _)
            | StrokePath(_, _, _)
            | DrawText(_, _, _, _, _, _, _, _, _, _)))
          },
        ),
      ]
      let r2 = fn(v : Double) { (v * 100.0).round() / 100.0 }
      for zoom in [1.0, 4.0, 16.0] {
        send(ResetZoom)
        for
          pair in [
            ("traffic", @app.ChartId::Traffic),
            ("latency", Latency),
            ("cpu", Cpu),
            ("walk", Walk),
          ] {
          if zoom > 1.0 {
            m.engine(pair.1).zoom_at(0.5, zoom)
          }
          let (w, h, bytes) = @app.chart_plot_batch(m, pair.1)
          let pair = if zoom > 1.0 {
            ("\{pair.0} zoomed \{zoom}x", pair.1)
          } else {
            pair
          }
          guard @UiCanvas.draw_batch_decode(bytes) is Some(cmds) else {
            continue
          }
          let pw = w.round().to_int()
          let ph = h.round().to_int()
          let n = 30
          let empty = raster_ms(pw, ph, [], n)
          let full = raster_ms(pw, ph, cmds, n)
          let parts : Array[String] = []
          for k in kinds {
            let keep = k.1
            let sub = cmds.filter(fn(c) { is_state(c) || keep(c) })
            let count = cmds.filter(fn(c) { keep(c) }).length()
            if count > 0 {
              parts.push(
                "\{k.0} ×\{count} \{r2(raster_ms(pw, ph, sub, n) - empty)}",
              )
            }
          }
          println(
            "perf raster \{pair.0} plot (\{pw}×\{ph} @\{scale}x, \{cmds.length()} cmds, \{bytes.length()} B): \{r2(full)} ms = bitmap \{r2(empty)} + \{parts.join(" · ")}",
          )
        }
      }
      send(ResetZoom)
    })
    section("traffic", fn() {
      send(SelectTab(Metrics))
      gestures(
        "traffic (3 linked)",
        "chart-traffic-canvas",
        m.chart_rect(Traffic),
        120.0,
      )
    })
    for n in [1000000, 5000000] {
      section("walk \{n / 1000000}M", fn() {
        send(SelectTab(Metrics))
        send(LoadWalk(n))
        gestures(
          "walk \{n / 1000000}M",
          "chart-walk-canvas",
          m.chart_rect(Walk),
          200.0,
        )
      })
    }
    section("heatmap", fn() {
      send(SelectTab(Metrics))
      send(SetLatencyHeatmap(true))
      let hr = m.heat_rect()
      time("hover heatmap", 120, fn(i) {
        ignore(
          surface.send_mouse_testid(
            "latency-heatmap-canvas",
            Move,
            sweep(hr.x, hr.w, i),
            hr.y + hr.h * 0.6,
          ),
        )
      })
      send(SetLatencyHeatmap(false))
    })
    section("waterfall", fn() {
      send(SelectTab(Traces))
      let w = m.full_chart_width()
      let wf = m.waterfall
      time("hover waterfall rows", 120, fn(i) {
        let y = wf.axis_height + wf.row_height * ((i % 20).to_double() + 0.5)
        ignore(surface.send_mouse_testid("waterfall-canvas", Move, w * 0.5, y))
      })
      ignore(
        surface.send_mouse_testid("waterfall-overview", Down, w * 0.1, 15.0),
      )
      time("brush waterfall overview", 120, fn(i) {
        let x = w * (0.15 + 0.005 * (i % 60).to_double())
        ignore(surface.send_mouse_testid("waterfall-overview", Drag, x, 15.0))
      })
      ignore(surface.send_mouse_testid("waterfall-overview", Up, w * 0.4, 15.0))
      send(SelectTab(Metrics))
    })
    section("large trace", fn() {
      let w = m.full_chart_width()
      let t0 = now_ms()
      send(OpenLargeTrace(10000))
      frame()
      println(
        "perf open 10k-span trace: \{(now_ms() - t0).round()} ms (\{m.waterfall.model().row_count()} rows)",
      )
      let wf = m.waterfall
      let y = wf.axis_height + wf.row_height * 10.5
      time("hover 10k trace rows", 120, fn(i) {
        let yy = wf.axis_height + wf.row_height * ((i % 20).to_double() + 0.5)
        ignore(surface.send_mouse_testid("waterfall-canvas", Move, w * 0.5, yy))
      })
      time("scroll 10k trace rows", 120, fn(i) {
        let dy = if i / 60 % 2 == 0 { -40.0 } else { 40.0 }
        ignore(
          surface.send_wheel_testid("waterfall-canvas", w * 0.5, y, 0.0, dy),
        )
      })
      time("wheel zoom 10k trace", 60, fn(i) {
        let dy = if i / 15 % 2 == 0 { 20.0 } else { -20.0 }
        ignore(
          surface.send_wheel_testid(
            "waterfall-canvas",
            w * 0.6,
            y,
            0.0,
            dy,
            mods=mods_cmd,
          ),
        )
      })
      ignore(surface.send_mouse_testid("waterfall-canvas", Down, w * 0.6, y))
      time("drag 10k trace", 120, fn(i) {
        ignore(
          surface.send_mouse_testid(
            "waterfall-canvas",
            Drag,
            w * 0.6 + wobble(i),
            y,
          ),
        )
      })
      ignore(surface.send_mouse_testid("waterfall-canvas", Up, w * 0.6, y))
      ignore(
        surface.send_mouse_testid("waterfall-overview", Down, w * 0.1, 15.0),
      )
      time("brush 10k trace overview", 60, fn(i) {
        let x = w * (0.15 + 0.005 * (i % 60).to_double())
        ignore(surface.send_mouse_testid("waterfall-overview", Drag, x, 15.0))
      })
      ignore(surface.send_mouse_testid("waterfall-overview", Up, w * 0.4, 15.0))
      send(SelectTab(Metrics))
    })
    section("flame", fn() {
      send(SelectTab(Profiles))
      let w = m.full_chart_width()
      time("hover flame", 120, fn(i) {
        ignore(
          surface.send_mouse_testid(
            "flame-canvas",
            Move,
            sweep(0.0, w, i),
            4.0 + m.flame.row_h * 4.5,
          ),
        )
      })
      send(SelectTab(Metrics))
    })
    section("scatter", fn() {
      send(SelectTab(Analysis))
      let sr = m.item_rect(@app.ItemId::Scatter)
      time("hover scatter", 120, fn(i) {
        ignore(
          surface.send_mouse_testid(
            "item-scatter-canvas",
            Move,
            sweep(sr.x, sr.w, i),
            sr.y + sr.h * 0.8,
          ),
        )
      })
      send(SelectTab(Metrics))
    })
    section("live", fn() {
      send(SelectTab(Metrics))
      send(ToggleLive)
      time("live tick (metrics page)", 40, fn(_) {
        clock.val = clock.val + 250.0
        send(Tick(clock.val))
      })
      // The data half of a tick alone (no view, no raster).
      let t1 = now_ms()
      for _ in 0..<40 {
        clock.val = clock.val + 250.0
        ignore(m.update(Tick(clock.val)))
      }
      println(
        "perf live tick update only: \{((now_ms() - t1) / 40.0 * 100.0).round() / 100.0} ms/tick",
      )
      // Drag the linked charts into the past: streaming data now lands
      // outside their window and leaves the cached plots alone.
      let plot = m.chart_rect(Traffic)
      let y = plot.y + plot.h / 2.0
      ignore(
        surface.send_mouse_testid(
          "chart-traffic-canvas",
          Down,
          plot.x + 100.0,
          y,
        ),
      )
      ignore(
        surface.send_mouse_testid(
          "chart-traffic-canvas",
          Drag,
          plot.x + 300.0,
          y,
        ),
      )
      ignore(
        surface.send_mouse_testid("chart-traffic-canvas", Up, plot.x + 300.0, y),
      )
      time("live tick (charts panned into history)", 40, fn(_) {
        clock.val = clock.val + 250.0
        send(Tick(clock.val))
      })
      send(ResetZoom)
      send(ToggleLive)
    })
  }
}

///|
/// Main-thread time per timer kind (0: data tick, 1: display frame).
priv struct LiveBusy {
  total : Array[Double]
  max : Array[Double]
  count : Array[Int32]
  slow : Array[Int32]
}

///|
fn LiveBusy::new() -> LiveBusy {
  { total: [0.0, 0.0], max: [0.0, 0.0], count: [0, 0], slow: [0, 0], }
}

///|
fn LiveBusy::add(self : LiveBusy, kind : Int32, ms : Double) -> Unit {
  // Frames that found nothing to draw cost microseconds; count real work.
  if ms < 0.3 {
    return
  }
  self.total[kind] = self.total[kind] + ms
  self.max[kind] = self.max[kind].max(ms)
  self.count[kind] = self.count[kind] + 1
  if ms > 16.7 {
    self.slow[kind] = self.slow[kind] + 1
  }
}

///|
fn LiveBusy::report(self : LiveBusy, secs : Double) -> Unit {
  let r2 = fn(x : Double) { (x * 100.0).round() / 100.0 }
  for kind, name in ["tick", "frame"] {
    let n = self.count[kind]
    let mean = if n > 0 { self.total[kind] / n.to_double() } else { 0.0 }
    println(
      "perf live \{name}: \{n} renders in \{secs}s, mean \{r2(mean)} ms, max \{r2(self.max[kind])} ms, over 16.7 ms: \{self.slow[kind]}",
    )
  }
  let busy = (self.total[0] + self.total[1]) / (secs * 1000.0) * 100.0
  println("perf live main thread busy: \{r2(busy)}%")
}

///|
/// Live ticks (`tick(i)`) while repainting each chart's plot the way the
/// canvas does: over the previous frame when its damage allows, else in
/// full. Returns the partial repaints and the worst channel error against
/// full renders of the same batches.
fn check_plot_damage(
  m : @app.Playground,
  tick : (Int32) -> Unit,
) -> (Int32, Int32) {
  let ids : Array[@app.ChartId] = [Traffic, Latency, Cpu]
  let shown : Array[(Int64, @Objc2Runtime.CFRetained[@CoreGraphics.CGImage])?] = Array::make(
    ids.length(),
    None,
  )
  let pixels = fn(img : @Objc2Runtime.CFRetained[@CoreGraphics.CGImage]) {
    match img.raw().to_rgba_bytes(premultiplied=true) {
      Some((_, _, px)) => px
      None => b""
    }
  }
  let mut partial = 0
  let mut worst = 0
  for i in 0..<24 {
    tick(i)
    for k, id in ids {
      let (w, h, bytes) = @app.chart_plot_batch(m, id)
      let damage = m.engine(id).plot_damage()
      let pw = w.round().to_int().max(1)
      let ph = h.round().to_int().max(1)
      let repaint = match shown[k] {
        Some((frame, _)) =>
          damage.repaint_rect(Some(frame), 2.0, pw * 2, ph * 2)
        None => None
      }
      let base = match (repaint, shown[k]) {
        (Some(_), Some((_, img))) => Some(img)
        _ => None
      }
      guard @HostAppleCg.render_hdb1_to_cg_image(
          pw,
          ph,
          bytes,
          scale=2.0,
          base~,
          repaint~,
        )
        is Some((_, img)) else {
        return (0, 255)
      }
      if repaint is Some(_) {
        partial += 1
        guard @HostAppleCg.render_hdb1_to_cg_image(pw, ph, bytes, scale=2.0)
          is Some((_, full)) else {
          return (0, 255)
        }
        let a = pixels(img)
        let b = pixels(full)
        for j in 0..<a.length().min(b.length()) {
          worst = worst.max((a[j].to_int() - b[j].to_int()).abs())
        }
        full.release()
      }
      match shown[k] {
        Some((_, old)) => old.release()
        None => ()
      }
      shown[k] = Some((damage.frame, img))
    }
  }
  for s in shown {
    match s {
      Some((_, img)) => img.release()
      None => ()
    }
  }
  (partial, worst)
}
