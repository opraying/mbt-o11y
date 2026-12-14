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
  /// Times (ms after start) to print the geometry of the charts and tabs.
  geometry_at : Array[Int32]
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
    geometry_at: [],
    quit_after: 0,
  }
  let argv = @env.args()
  let int = fn(s : String, d : Int32) {
    match @UiHostCore.parse_double_wire(s) {
      Some(v) => v.to_int()
      None => d
    }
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
      ("--geometry-at", Some(list)) =>
        for part in list.split(",") {
          a.geometry_at.push(int(part.to_owned(), 0))
        }
      ("--quit-after", Some(n)) => a.quit_after = int(n, 0)
      _ => ()
    }
  }
  a
}

///|
/// `geom <testid> x y w h` in window coordinates, for driving the window
/// with real pointer events (`xdotool`).
fn print_geometry(
  surface : @HostGtk.GtkSurface,
  win : @Gtk.Window,
  testids : Array[String],
) -> Unit {
  for t in testids {
    guard surface.node_by_testid(t) is Some(id) else {
      println("geom \{t} missing")
      continue
    }
    guard surface.widget_of(id) is Some(w) else { continue }
    match w.compute_bounds(win) {
      Some(r) =>
        println(
          "geom \{t} \{r.x().to_double().to_int()} \{r.y().to_double().to_int()} \{r.width().to_double().to_int()} \{r.height().to_double().to_int()}",
        )
      None => println("geom \{t} unplaced")
    }
  }
}

///|
fn main {
  let args = parse_args()
  @Gtk.run_app("org.opraying.o11y.playground", on_activate=fn(app) {
    let win = @Gtk.ApplicationWindow::new(app)
    let gwin = win.as_gtk_window()
    gwin.set_title("o11y playground")
    gwin.set_default_size(args.width, args.height)
    let hub = @UiHostCore.HostDeviceHub::new()
    let (surface, root) = @UiGtk.mount_window(
      gwin,
      @app.playground_app(
        now_ms=now_ms(),
        live=!args.paused,
        dark=!args.light,
        tab=args.tab,
        width=args.width.to_double(),
        height=args.height.to_double(),
      ),
      (),
      device_hub=hub,
      setup_session=fn(surface, sess) {
        @HostGtk.register_canvas_view(surface, sess)
      },
    )
    // The page scheme follows the model's (toggled from the header).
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
    let last_size = Ref((args.width, args.height))
    let started = now_ms()
    let geometry_at = args.geometry_at.copy()
    let quit = Ref(false)
    ignore(
      @GLib.timeout_add_full(0, 250U, fn() {
        if quit.val {
          return false
        }
        let size = (gwin.width(), gwin.height())
        if size.0 > 1 && size.1 > 1 && size != last_size.val {
          last_size.val = size
          root.send(Resize(size.0.to_double(), size.1.to_double()))
        }
        if root.model().live {
          root.send(Tick(now_ms()))
        }
        let t = (now_ms() - started).to_int()
        let m = root.model()
        let tip = if surface.node_by_testid("chart-traffic-tooltip") is Some(_) {
          "traffic"
        } else {
          "none"
        }
        println(
          "status t=\{t} tab=\{m.tab.id()} gestures=\{m.gestures} tooltip=\{tip} dark=\{m.dark}",
        )
        while geometry_at.length() > 0 && geometry_at[0] <= t {
          ignore(geometry_at.remove(0))
          print_geometry(surface, gwin, [
            "chart-traffic-canvas", "chart-latency-canvas", "tabs",
          ])
        }
        if args.quit_after > 0 && t >= args.quit_after {
          quit.val = true
          root.dispose()
          surface.close()
          app.quit()
          return false
        }
        true
      }),
    )
    // Display frames for chart transitions.
    ignore(
      @GLib.timeout_add_full(0, 16U, fn() {
        if quit.val {
          return false
        }
        if root.model().wants_frame() {
          root.send(Frame(now_ms()))
        }
        true
      }),
    )
    ignore(
      gwin.on_close_request(fn(_) {
        quit.val = true
        root.dispose()
        surface.close()
        false
      }),
    )
    win.present()
  })
}
