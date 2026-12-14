///|
/// The mounted playground and its frame loop.
priv struct Running {
  surface : @UiAndroid.AndroidSurface
  root : @UiNativeReconciler.MountedNativeRoot[Int32, @app.Playground, @app.Msg]
  started : Double
  mut last_tick : Double
  mut last_size : (Double, Double)
  mut frame_sub : @JniRuntime.Subscription?
  mut active : Bool
}

///|
let running : @ref.Ref[Running?] = @ref.Ref(None)

///|
let device_hub : @UiNative.DeviceHub = @UiNative.DeviceHub::new()

///|
fn now_ms() -> Double {
  @env.now().to_double()
}

///|
fn log_status(msg : String) -> Unit {
  ignore(@AndroidUtil.Log::i(Some("o11y-playground"), msg))
}

///|
/// Root view size in points (`(0, 0)` before the first layout).
fn root_size(r : Running) -> (Double, Double) {
  match r.surface.view_of(r.surface.root_id()) {
    Some(v) => {
      let d = r.surface.density()
      (v.width().to_double() / d, v.height().to_double() / d)
    }
    None => (0.0, 0.0)
  }
}

///|
/// One loop on Choreographer frames: display frames for chart transitions,
/// a 250 ms tick with resize polling and a logcat status line.
fn schedule_frame(r : Running) -> Unit {
  if !r.active {
    r.frame_sub = None
    return
  }
  r.frame_sub = Some(
    @AndroidView.on_vsync_frame(fn(_nanos) {
      on_frame(r)
      schedule_frame(r)
    }),
  ) catch {
    _ => None
  }
}

///|
fn on_frame(r : Running) -> Unit {
  let root = r.root
  if root.model().wants_frame() {
    root.send(Frame(now_ms()))
  }
  let t_now = now_ms()
  if t_now - r.last_tick < 250.0 {
    return
  }
  r.last_tick = t_now
  let size = root_size(r)
  if size.0 > 100.0 && size.1 > 100.0 && size != r.last_size {
    r.last_size = size
    root.send(Resize(size.0, size.1))
  }
  if root.model().live {
    root.send(Tick(t_now))
  }
  let m = root.model()
  let tip = if r.surface.node_by_testid("chart-traffic-tooltip") is Some(_) {
    "traffic"
  } else {
    "none"
  }
  log_status(
    "status t=\{(t_now - r.started).to_int()} tab=\{m.tab.id()} ticks=\{m.ticks} gestures=\{m.gestures} tooltip=\{tip} dark=\{m.dark} size=\{size.0.to_int()}x\{size.1.to_int()}",
  )
}

///|
fn on_activity_create(activity : @AndroidApp.Activity) -> Unit {
  let (surface, root) = @UiAndroid.mount_activity(
    activity,
    @app.playground_app(
      now_ms=now_ms(),
      live=true,
      dark=true,
      width=400.0,
      height=800.0,
    ),
    (),
    device_hub~,
  )
  // The window scheme follows the model's (toggled from the header).
  let applied_dark : Ref[Bool?] = Ref(None)
  let sync_scheme = fn() {
    let dark = root.model().dark
    if applied_dark.val != Some(dark) {
      applied_dark.val = Some(dark)
      root.set_dark_mode(dark)
      surface.set_appearance(Some(dark))
    }
  }
  ignore(root.session().add_after_flush_hook(sync_scheme))
  sync_scheme()
  let t = now_ms()
  let r : Running = {
    surface,
    root,
    started: t,
    last_tick: t,
    last_size: (0.0, 0.0),
    frame_sub: None,
    active: true,
  }
  running.val = Some(r)
  schedule_frame(r)
  log_status("mounted")
}

///|
fn on_activity_resume(_activity : @AndroidApp.Activity) -> Unit {
  guard running.val is Some(r) else { return }
  r.surface.on_resume()
  if !r.active {
    r.active = true
    schedule_frame(r)
  }
}

///|
fn on_activity_pause(_activity : @AndroidApp.Activity) -> Unit {
  guard running.val is Some(r) else { return }
  r.surface.on_pause()
  r.active = false
  match r.frame_sub {
    Some(sub) => sub.cancel()
    None => ()
  }
  r.frame_sub = None
}

///|
fn on_activity_stop(_activity : @AndroidApp.Activity) -> Unit {
  match running.val {
    Some(r) => r.surface.on_stop()
    None => ()
  }
}

///|
fn on_activity_destroy(activity : @AndroidApp.Activity) -> Unit {
  on_activity_pause(activity)
  match running.val {
    Some(r) => {
      r.root.dispose()
      r.surface.close()
    }
    None => ()
  }
  running.val = None
}

///|
fn init {
  @AndroidApp.run_app(
    on_create=on_activity_create,
    on_resume=on_activity_resume,
    on_pause=on_activity_pause,
    on_stop=on_activity_stop,
    on_destroy=on_activity_destroy,
  )
}
