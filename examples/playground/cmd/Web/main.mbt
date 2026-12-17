///|
fn now_ms() -> Double {
  @env.now().to_double()
}

///|
/// `(clientWidth, clientHeight)` of `el`, or `fallback` before layout.
fn client_size(
  el : @Dom.Element,
  fallback : (Double, Double),
) -> (Double, Double) {
  let any = el.as_any()
  let w_any = any.get_prop("clientWidth")
  let h_any = any.get_prop("clientHeight")
  if @JsRuntime.is_nullish(w_any) || @JsRuntime.is_nullish(h_any) {
    return fallback
  }
  let w : Double = @JsRuntime.from_any(w_any)
  let h : Double = @JsRuntime.from_any(h_any)
  if w > 0.0 && h > 0.0 {
    (w, h)
  } else {
    fallback
  }
}

///|
/// `location.hash` asks for the light scheme (`#light`) or a paused feed
/// (`#paused`); both may be combined (`#light,paused`).
fn hash_flag(name : String) -> Bool {
  let loc = @JsRuntime.global_this().get_prop("location")
  if @JsRuntime.is_nullish(loc) {
    return false
  }
  let hash_any = loc.get_prop("hash")
  if @JsRuntime.is_nullish(hash_any) {
    return false
  }
  let hash : String = @JsRuntime.from_any(hash_any)
  hash.contains(name)
}

///|
fn main {
  let doc_any = @JsRuntime.global_this().get_prop("document")
  if !@JsRuntime.is_object(doc_any) {
    return
  }
  let doc : @Dom.Document = @JsRuntime.from_any(doc_any)
  let container = match (doc.get_element_by_id("app") catch { _ => None }) {
    Some(el) => el
    None => {
      let body_any = doc.as_any().get_prop("body")
      if !@JsRuntime.is_object(body_any) {
        return
      }
      @JsRuntime.from_any(body_any)
    }
  }
  let (w, h) = client_size(container, (1320.0, 920.0))
  let (surface, root) = @UiNativeDom.mount_css_native(
    doc,
    container,
    @app.playground_app(
      now_ms=now_ms(),
      live=!hash_flag("paused"),
      dark=!hash_flag("light"),
      width=w,
      height=h,
    ),
    (),
    setup_session=fn(surface, sess) {
      @UiNativeDom.register_canvas_view(surface, sess)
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
      let html = doc.as_any().get_prop("documentElement")
      if !@JsRuntime.is_nullish(html) {
        let style = html.get_prop("style")
        style.set_prop(
          "colorScheme",
          @JsRuntime.any(if dark { "dark" } else { "light" }),
        )
      }
    }
  }
  ignore(root.session().add_after_flush_hook(sync_scheme))
  sync_scheme()
  // Container size → Resize (charts are drawn at fixed pixel widths).
  let last_size : Ref[(Double, Double)] = Ref((w, h))
  let sync_size = fn() {
    let (cw, ch) = client_size(container, last_size.val)
    if (cw - last_size.val.0).abs() >= 1.0 ||
      (ch - last_size.val.1).abs() >= 1.0 {
      last_size.val = (cw, ch)
      root.send(Resize(cw, ch))
    }
  }
  // Every delivered message re-renders: a paused dashboard skips ticks.
  ignore(
    @JsRuntime.set_interval(
      fn() {
        sync_size()
        if root.model().live {
          root.send(Tick(now_ms()))
        }
      },
      250,
    ),
  )
  // Display frames for chart transitions (y-domain, focus dim).
  fn frame(_ts : Double) -> Unit {
    if root.model().wants_frame() {
      root.send(Frame(now_ms()))
    }
    ignore(@JsRuntime.request_animation_frame(frame) catch { _ => 0 })
  }
  ignore(@JsRuntime.request_animation_frame(frame) catch { _ => 0 })
}
