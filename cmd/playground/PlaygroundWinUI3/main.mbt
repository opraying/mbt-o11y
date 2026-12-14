///|
extern "C" fn c_place(hwnd : UInt64, w : Int32, h : Int32) -> Unit = "o11y_winui3_place"

///|
extern "C" fn c_client_w(hwnd : UInt64) -> Double = "o11y_winui3_client_w"

///|
extern "C" fn c_client_h(hwnd : UInt64) -> Double = "o11y_winui3_client_h"

///|
extern "C" fn c_exit(app_raw : UInt64) -> Unit = "o11y_winui3_exit"

///|
#borrow(path)
extern "C" fn c_capture(hwnd : UInt64, path : Bytes) -> Int32 = "o11y_winui3_capture"

///|
fn now_ms() -> Double {
  @env.now().to_double()
}

///|
priv struct Args {
  mut light : Bool
  mut paused : Bool
  mut tab : @app.Tab
  mut width : Int32
  mut height : Int32
  /// `ms:path` pairs: capture the window to a BMP at that time.
  shots : Array[(Int32, String)]
  /// `ms:tab` pairs: switch tabs at that time.
  tabs_at : Array[(Int32, @app.Tab)]
  mut quit_after : Int32
}

///|
fn parse_args() -> Args {
  let a : Args = {
    light: false,
    paused: false,
    tab: Metrics,
    width: 1320,
    height: 900,
    shots: [],
    tabs_at: [],
    quit_after: 0,
  }
  let argv = @env.args()
  let int = fn(s : String, d : Int32) {
    match @UiHostCore.parse_double_wire(s) {
      Some(v) => v.to_int()
      None => d
    }
  }
  let timed = fn(s : String) -> (Int32, String)? {
    let parts = s.split(":").map(fn(p) { p.to_owned() }).to_array()
    if parts.length() < 2 {
      return None
    }
    let rest = parts[1:]
      .iter()
      .fold(init="", fn(acc, p) {
        if acc.is_empty() {
          p
        } else {
          acc + ":" + p
        }
      })
    Some((int(parts[0], 0), rest))
  }
  for i in 1..<argv.length() {
    let v = if i + 1 < argv.length() { Some(argv[i + 1]) } else { None }
    match (argv[i], v) {
      ("--light", _) => a.light = true
      ("--paused", _) => a.paused = true
      ("--tab", Some(t)) =>
        match @app.Tab::from_id(t) {
          Some(tab) => a.tab = tab
          None => ()
        }
      ("--width", Some(n)) => a.width = int(n, a.width)
      ("--height", Some(n)) => a.height = int(n, a.height)
      ("--shot", Some(s)) =>
        match timed(s) {
          Some(p) => a.shots.push(p)
          None => ()
        }
      ("--tab-at", Some(s)) =>
        match timed(s) {
          Some((t, id)) =>
            match @app.Tab::from_id(id) {
              Some(tab) => a.tabs_at.push((t, tab))
              None => ()
            }
          None => ()
        }
      ("--quit-after", Some(n)) => a.quit_after = int(n, 0)
      _ => ()
    }
  }
  a
}

///|
fn main {
  let args = parse_args()
  let keep : Array[@UiWinUI3.WinUI3Surface] = []
  @Microsoft_UI_Xaml.run_application(fn(app) {
    match @Microsoft_UI_Xaml.runtime_mode() {
      Some(m) => println("o11y playground winui3: runtime \{m.label()}")
      None => ()
    }
    try {
      let win_raw = @Roapi.ro_activate_instance("Microsoft.UI.Xaml.Window")
      let win = @Microsoft_UI_Xaml.IWindow::query(win_raw)
      win.set_title("o11y playground")
      let hub = @UiHostCore.HostDeviceHub::new()
      let (surface, root) = @UiWinUI3.mount_window(
        win,
        @app.playground_app(
          now_ms=now_ms(),
          live=!args.paused,
          dark=!args.light,
          tab=args.tab,
          width=args.width.to_double(),
          height=args.height.to_double(),
        ),
        (),
        width=args.width.to_double(),
        height=args.height.to_double(),
        dark=!args.light,
        device_hub=hub,
      )
      keep.push(surface)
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
      win.activate()
      let hwnd = win.hwnd()
      c_place(hwnd, args.width, args.height)
      let started = now_ms()
      let last_tick = Ref(started)
      let last_size = Ref((0.0, 0.0))
      let shots = args.shots.copy()
      let tabs_at = args.tabs_at.copy()
      let quit = Ref(false)
      // One loop on the host's frame clock: display frames for chart
      // transitions, a 250 ms tick with resize polling and a status line.
      fn frame(_now : Double) -> Unit {
        if quit.val {
          return
        }
        if root.model().wants_frame() {
          root.send(Frame(now_ms()))
        }
        let t_now = now_ms()
        if t_now - last_tick.val >= 250.0 {
          last_tick.val = t_now
          let size = (c_client_w(hwnd), c_client_h(hwnd))
          if size.0 > 100.0 && size.1 > 100.0 && size != last_size.val {
            last_size.val = size
            surface.set_viewport_size(size.0, size.1)
            root.send(Resize(size.0, size.1))
          }
          if root.model().live {
            root.send(Tick(t_now))
          }
          let t = (t_now - started).to_int()
          let m = root.model()
          let tip = if surface.node_by_testid("chart-traffic-tooltip")
            is Some(_) {
            "traffic"
          } else {
            "none"
          }
          println(
            "status t=\{t} tab=\{m.tab.id()} ticks=\{m.ticks} gestures=\{m.gestures} tooltip=\{tip} dark=\{m.dark} size=\{size.0.to_int()}x\{size.1.to_int()}",
          )
          while tabs_at.length() > 0 && tabs_at[0].0 <= t {
            let (_, tab) = tabs_at.remove(0)
            root.send(SelectTab(tab))
          }
          while shots.length() > 0 && shots[0].0 <= t {
            let (_, path) = shots.remove(0)
            let colors = c_capture(hwnd, @utf8.encode(path))
            println("shot \{path} colors=\{colors}")
          }
          if args.quit_after > 0 && t >= args.quit_after {
            quit.val = true
            root.dispose()
            surface.close()
            c_exit(app.as_com().raw())
            return
          }
        }
        surface.request_frame(frame)
      }
      surface.request_frame(frame)
    } catch {
      e => println("o11y playground winui3: launch error: \{e}")
    }
  }) catch {
    @Win32Runtime.Win32Failure::RequiresWindows(api, _, _) =>
      println("o11y playground winui3: skip (\{api} requires Windows 11)")
    e => println("o11y playground winui3 failed: \{e}")
  }
  ignore(keep)
}
