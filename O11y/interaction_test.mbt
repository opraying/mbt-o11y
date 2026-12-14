///|
fn pointer(
  phase : @UiHostCore.PointerPhase,
  x : Double,
  y~ : Double = 40.0,
  clicks~ : Int32 = 1,
  shift~ : Bool = false,
  t~ : Double = 0.0,
) -> @UiHostCore.InputEvent {
  Pointer({
    phase,
    x,
    y,
    button: 0,
    pressed: phase == Down || phase == Move,
    clicks,
    mods: { ..@UiHostCore.InputModifiers::none(), shift, },
    time_ms: t,
  })
}

///|
fn wheel(
  dx : Double,
  dy : Double,
  meta~ : Bool = false,
  t~ : Double = 0.0,
) -> @UiHostCore.InputEvent {
  Wheel({
    x: 150.0,
    y: 40.0,
    dx,
    dy,
    precise: true,
    momentum: false,
    phase: Move,
    mods: { ..@UiHostCore.InputModifiers::none(), meta, },
    time_ms: t,
  })
}

///|
fn key(k : String, alt~ : Bool = false) -> @UiHostCore.InputEvent {
  Key({
    key: k,
    down: true,
    repeat: false,
    mods: { ..@UiHostCore.InputModifiers::none(), alt, },
  })
}

///|
let rect : @chart.PlotRect = { x: 50.0, y: 0.0, w: 200.0, h: 100.0, }

///|
test "hover, click and double click" {
  let ia = @o11y.Interaction::new()
  assert_eq(ia.handle(pointer(Move, 150.0), rect), [Hover(150.0, 40.0, 0.5)])
  assert_eq(ia.pointer(), Some((150.0, 40.0)))
  // Press and release in place: a click, then the cursor comes back.
  assert_eq(ia.handle(pointer(Down, 150.0), rect), [])
  let up = ia.handle(pointer(Up, 151.0), rect)
  assert_true(up[0] is Click(_, _, 1, _))
  assert_eq(ia.handle(pointer(Down, 150.0, clicks=2), rect), [])
  let up2 = ia.handle(pointer(Up, 150.0, clicks=2), rect)
  assert_true(up2[0] is Click(_, _, 2, _))
  assert_eq(up2[1], Reset)
  assert_eq(ia.handle(pointer(Leave, 300.0), rect), [Leave])
  assert_eq(ia.pointer(), None)
}

///|
test "drag pans with one gesture start; shift-drag brushes" {
  let ia = @o11y.Interaction::new()
  ignore(ia.handle(pointer(Down, 150.0), rect))
  // Inside the click slop: nothing yet.
  assert_eq(ia.handle(pointer(Move, 152.0), rect), [])
  assert_eq(ia.handle(pointer(Move, 170.0), rect), [GestureStart, Pan(-0.1)])
  assert_true(ia.dragging())
  assert_eq(ia.handle(pointer(Move, 190.0), rect), [Pan(-0.1)])
  // Leaving mid-drag does not end it.
  assert_eq(ia.handle(pointer(Leave, 400.0), rect), [])
  let up = ia.handle(pointer(Up, 190.0), rect)
  assert_true(up is [Hover(_, _, _)])
  // Shift-drag: brush from 0.25 to 0.75, zoom on release.
  ignore(ia.handle(pointer(Down, 100.0, shift=true), rect))
  assert_eq(ia.handle(pointer(Move, 200.0, shift=true), rect), [
    Brush(0.25, 0.75),
  ])
  let fin = ia.handle(pointer(Up, 200.0, shift=true), rect)
  assert_eq(fin[0], BrushEnd(0.25, 0.75))
  // Esc cancels a brush in progress.
  ignore(ia.handle(pointer(Down, 100.0, shift=true), rect))
  ignore(ia.handle(pointer(Move, 180.0, shift=true), rect))
  assert_eq(ia.handle(key("Escape"), rect), [BrushCancel])
  assert_false(ia.dragging())
}

///|
test "overview strips brush on a plain drag" {
  let ia = @o11y.Interaction::new(config=@o11y.InteractionConfig::overview())
  ignore(ia.handle(pointer(Down, 50.0), rect))
  assert_eq(ia.handle(pointer(Move, 250.0), rect), [Brush(0.0, 1.0)])
}

///|
test "wheel: horizontal pans, modified zooms, runs share one gesture" {
  let ia = @o11y.Interaction::new()
  assert_eq(ia.handle(wheel(20.0, 0.0, t=0.0), rect), [GestureStart, Pan(-0.1)])
  assert_eq(ia.handle(wheel(20.0, 0.0, t=50.0), rect), [Pan(-0.1)])
  let z = ia.handle(wheel(0.0, 50.0, meta=true, t=60.0), rect)
  match z {
    [Zoom(f, factor)] => {
      assert_eq(f, 0.5)
      assert_true(factor > 1.0)
    }
    _ => fail("expected one zoom")
  }
  // A pause opens a new gesture.
  assert_eq(ia.handle(wheel(-20.0, 0.0, t=1000.0), rect), [
    GestureStart,
    Pan(0.1),
  ])
}

///|
test "keyboard pans, zooms around the pointer, steps the cursor" {
  let ia = @o11y.Interaction::new()
  assert_eq(ia.handle(key("ArrowRight"), rect), [GestureStart, Pan(0.1)])
  assert_eq(ia.handle(key("ArrowLeft", alt=true), rect), [Step(-1)])
  ignore(ia.handle(pointer(Move, 100.0), rect))
  assert_eq(ia.handle(key("+"), rect), [GestureStart, Zoom(0.25, 1.5)])
  assert_eq(ia.handle(key("0"), rect), [Reset])
  assert_eq(ia.handle(key("Backspace"), rect), [Back])
  assert_eq(ia.handle(key("End"), rect), [Latest])
}

///|
test "engines apply intents: linked pan, brush zoom, undo per gesture" {
  let st = @o11y.TimeSeriesStore::new(series=1)
  for i in 0..<100 {
    st.append(i.to_double() * 1000.0, [i.to_double()])
  }
  let a = @o11y.ChartEngine::new(["a"])
  let b = @o11y.ChartEngine::new(["b"])
  a.attach(st)
  b.attach(st)
  let ia = @o11y.Interaction::new()
  // Brush the middle half: both charts zoom to it.
  ignore(ia.handle(pointer(Down, 100.0, shift=true), rect))
  ignore(
    @o11y.apply_intents(
      [a, b],
      ia.handle(pointer(Move, 200.0, shift=true), rect),
    ),
  )
  assert_true(a.selection_fracs() is Some(_))
  assert_true(
    @o11y.apply_intents([a, b], ia.handle(pointer(Up, 200.0, shift=true), rect)),
  )
  let (x0, x1) = a.viewport()
  assert_true((x0 - 24750.0).abs() < 1.0 && (x1 - 74250.0).abs() < 1.0)
  assert_eq(b.viewport(), a.viewport())
  assert_false(a.following())
  // A drag is one undo step however many samples it has.
  ignore(ia.handle(pointer(Down, 150.0), rect))
  for x in [170.0, 190.0, 210.0] {
    ignore(@o11y.apply_intents([a], ia.handle(pointer(Move, x), rect)))
  }
  ignore(ia.handle(pointer(Up, 210.0), rect))
  assert_true(a.viewport().0 < x0)
  assert_true(a.back())
  assert_eq(a.viewport(), (x0, x1))
  // Panning never leaves the data.
  ignore(@o11y.apply_intents([a], [GestureStart, Pan(-50.0)]))
  assert_eq(a.viewport().0, 0.0)
  // Reaching the live tail resumes following.
  ignore(@o11y.apply_intents([a], [Pan(50.0)]))
  assert_eq(a.viewport().1, 99000.0)
  // Keyboard stepping moves the cursor sample by sample.
  ignore(@o11y.apply_intents([a], [Hover(150.0, 10.0, 0.5), Step(1)]))
  let i0 = a.cursor_index()
  ignore(@o11y.apply_intents([a], [Step(1)]))
  assert_eq(a.cursor_index(), i0 + 1)
  // Reset follows again.
  ignore(@o11y.apply_intents([a], [Reset]))
  assert_true(a.following())
}

///|
test "viewport 1d: pan, zoom, brush, clamp and back" {
  let v = @o11y.Viewport1D::new(0.0, 100.0)
  assert_true(v.is_full())
  assert_true(v.apply(GestureStart) == false)
  assert_true(v.apply(Zoom(0.5, 2.0)))
  assert_eq(v.range(), (25.0, 75.0))
  ignore(v.apply(Pan(-10.0)))
  assert_eq(v.range(), (0.0, 50.0))
  ignore(v.apply(BrushEnd(0.2, 0.4)))
  assert_eq(v.range(), (10.0, 20.0))
  assert_true(v.apply(Back))
  assert_eq(v.range(), (0.0, 50.0))
  // Zooming out past the extent stops at it.
  ignore(v.apply(Zoom(0.5, 0.01)))
  assert_true(v.is_full())
  assert_eq(v.frac(25.0), 0.25)
}
