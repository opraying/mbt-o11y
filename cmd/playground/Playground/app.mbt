///|
/// The playground as a mountable `UiComp`. Hosts forward `Tick(now_ms)`
/// from a timer and `Resize(w, h)` when the window changes size.

///|
pub fn playground_app(
  now_ms~ : Double,
  live~ : Bool = true,
  dark~ : Bool = true,
  tab~ : Tab = Metrics,
  width~ : Double = 1280.0,
  height~ : Double = 900.0,
  walk_size~ : Int32 = 1000000,
) -> @Ui.UiComp[Unit, Playground, Msg, @Ui.NoEnv] {
  let env_ref = @UiKitAuthoring.KitEnvRef::new(
    @UiKitComponents.catalog_env(@UiKitSkinCore.default_skin()),
  )
  // Kit components report through Unit callbacks; route them to Msg via
  // the dispatch function captured by a sync subscription.
  let dispatch_ref : Ref[(Msg) -> Unit] = Ref(fn(_) { () })
  let dispatch = fn(msg : Msg) { (dispatch_ref.val)(msg) }
  @Ui.UiComp::make(
    "O11yPlayground",
    shares=[
      @UiKitAuthoring.kit_env_share(fn(_m : Playground) { Some(env_ref) }),
    ],
    subscriptions=fn(_m, _p) {
      [
        @Ui.SubItem::make_sync("playground-dispatch", fn(emit) {
          dispatch_ref.val = emit
          fn() { dispatch_ref.val = fn(_) { () } }
        }),
      ]
    },
    init=fn(ctx) {
      let m = Playground::new(
        now_ms~,
        live~,
        dark~,
        tab~,
        width~,
        height~,
        walk_size~,
      )
      ctx.set(m)
    },
    update=fn(ctx, msg) {
      let m = ctx.model()
      let tab_before = m.tab
      if m.update(msg) {
        if m.tab != tab_before {
          ctx
          .set(m)
          .run_one(
            @UiNative.set_window_title("o11y playground — " + m.tab.label()),
          )
        } else {
          ctx.set(m)
        }
      } else {
        ctx.run([])
      }
    },
    view=fn(ctx, m) { view(ctx, dispatch, m) },
  )
}
