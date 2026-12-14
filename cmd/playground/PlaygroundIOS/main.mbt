///|
fn now_ms() -> Double {
  @env.now().to_double()
}

///|
fn pump_runloop(seconds : Double) -> Unit {
  let until = @Foundation.NSDate::date_with_time_interval_since_now(seconds)
  @Foundation.NSRunLoop::main_run_loop().run_until_date(until)
}

///|
fn check(cond : Bool, what : String) -> Unit {
  if !cond {
    abort("o11y playground ios smoke test FAILED: " + what)
  }
}

///|
/// Mount the playground on `win` with ticks and display frames; returns
/// the timers (invalidate them to stop).
fn mount_playground(
  win : @UIKit.UIWindow,
  live~ : Bool,
  dark~ : Bool,
) -> (
  @UiUIKit.UIKitSurface,
  @UiNativeReconciler.MountedNativeRoot[Int32, @app.Playground, @app.Msg],
  Array[@Foundation.NSTimer],
) {
  let b = win.as_uiview().bounds()
  let hub = @UiHostCore.HostDeviceHub::new()
  let (surface, root) = @UiUIKit.mount_window(
    win,
    @app.playground_app(
      now_ms=now_ms(),
      live~,
      dark~,
      width=b.size.width,
      height=b.size.height,
    ),
    (),
    device_hub=hub,
    setup_session=fn(surface, sess) {
      @UiUIKit.register_canvas_view(surface, sess)
    },
  )
  let applied_dark : Ref[Bool?] = Ref(None)
  let sync_scheme = fn() {
    let d = root.model().dark
    if applied_dark.val != Some(d) {
      applied_dark.val = Some(d)
      root.set_dark_mode(d)
      surface.set_appearance(Some(d))
    }
  }
  ignore(root.session().add_after_flush_hook(sync_scheme))
  sync_scheme()
  let last_size = Ref((b.size.width, b.size.height))
  let timers = [
    @Foundation.NSTimer::scheduled_timer_with_time_interval_repeats(
      0.25,
      true,
      block=fn(_t) {
        let nb = win.as_uiview().bounds()
        let size = (nb.size.width, nb.size.height)
        if size.0 > 1.0 && size != last_size.val {
          last_size.val = size
          root.send(Resize(size.0, size.1))
        }
        if root.model().live {
          root.send(Tick(now_ms()))
        }
      },
    ),
    @Foundation.NSTimer::scheduled_timer_with_time_interval_repeats(
      1.0 / 60.0,
      true,
      block=fn(_t) {
        if root.model().wants_frame() {
          root.send(Frame(now_ms()))
        }
      },
    ),
  ]
  (surface, root, timers)
}

///|
fn run_smoke_test(shots : String?) -> Unit {
  let win = @UiUIKit.make_uikit_window(width=1194.0, height=834.0)
  let (surface, root, timers) = mount_playground(win, live=true, dark=true)
  win.make_key_and_visible()
  pump_runloop(1.5)
  let m = root.model()
  check(m.ticks > 0, "no ticks delivered")
  // Every chart canvas takes the input stream: its gesture recognizers
  // (drag, tap, pinch, hover) are installed.
  for t in ["chart-traffic-canvas", "chart-latency-canvas", "chart-cpu-canvas"] {
    let n = match surface.node_by_testid(t) {
      Some(id) =>
        match surface.view_of(id) {
          Some(v) =>
            match v.gesture_recognizers() {
              Some(arr) => arr.count().to_int()
              None => 0
            }
          None => -1
        }
      None => -1
    }
    println("\{t}: \{n} gesture recognizers")
    check(n >= 4, "\{t} has no input recognizers")
  }
  match shots {
    Some(dir) => {
      let ok = surface.capture_window_png("\{dir}/ios-metrics.png")
      println("screenshot metrics saved=\{ok}")
      root.send(SelectTab(@app.Tab::Analysis))
      pump_runloop(0.8)
      let ok2 = surface.capture_window_png("\{dir}/ios-analysis.png")
      println("screenshot analysis saved=\{ok2}")
    }
    None => ()
  }
  for t in timers {
    t.invalidate()
  }
  println(
    "o11y playground ios smoke test: PASS (ticks=\{root.model().ticks} gestures=\{root.model().gestures})",
  )
  root.dispose()
  surface.close()
}

///|
fn run_interactive_app() -> Unit {
  let win_slot : @ref.Ref[@UIKit.UIWindow?] = @ref.Ref(None)
  let keep : Array[@Foundation.NSTimer] = []
  let scene_del = @Objc2Runtime.ClassDecl::new("O11yPlaygroundSceneDelegate")
    .conform("UISceneDelegate")
    .conform("UIWindowSceneDelegate")
    |> @UIKit.UISceneDelegate::on_will_connect_to_session(fn(
      _me,
      scene,
      _session,
      _options,
    ) {
      guard @UIKit.UIWindowScene::cast(scene) is Some(ws) else { return }
      let win = @UiUIKit.make_uikit_window()
      win.set_window_scene(Some(ws))
      let bounds = win.as_uiview().bounds()
      if bounds.size.width > 0.0 && bounds.size.height > 0.0 {
        win.as_uiview().set_frame(bounds)
      }
      let (_surface, root, timers) = mount_playground(win, live=true, dark=true)
      for t in timers {
        keep.push(t)
      }
      win_slot.val = Some(win)
      win.make_key_and_visible()
      root.relayout()
    })
    |> @UIKit.UIWindowSceneDelegate::on_window(fn(_me) { win_slot.val })
    |> @UIKit.UIWindowSceneDelegate::on_set_window(fn(_me, w) {
      win_slot.val = w
    })
    |> @Objc2Runtime.ClassDecl::register_default()
  ignore(scene_del)
  let app_del = @Objc2Runtime.ClassDecl::new("O11yPlaygroundAppDelegate").conform(
      "UIApplicationDelegate",
    )
    |> @UIKit.UIApplicationDelegate::on_did_finish_launching_with_options(fn(
      _me,
      _app,
      _opts,
    ) {
      true
    })
    |> @Objc2Runtime.ClassDecl::register_default()
  ignore(app_del)
  ignore(@UIKit.run_app(delegate_class=Some("O11yPlaygroundAppDelegate"))) catch {
    _ => ()
  }
}

///|
fn main {
  let args = @env.args()
  let mut smoke = false
  let mut shots : String? = None
  let mut i = 1
  while i < args.length() {
    match args[i] {
      "--smoke-test" => smoke = true
      "--screenshots" if i + 1 < args.length() => {
        i += 1
        shots = Some(args[i])
      }
      _ => ()
    }
    i += 1
  }
  if !@UiUIKit.is_uikit_available() {
    println("o11y playground ios: SKIP (UIKit runtime unavailable)")
    return
  }
  if smoke {
    run_smoke_test(shots)
  } else {
    run_interactive_app()
  }
}
