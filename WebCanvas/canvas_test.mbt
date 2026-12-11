///|
test "WebCanvas path fill/stroke/dash/text compile to valid HDB1" {
  let ctx = @wc.CanvasCtx::new()
  ctx.set_fill_style(@color.Color::rgba(r=200, g=40, b=40, a=255))
  ctx.set_stroke_style(@color.Color::rgba(r=20, g=20, b=200, a=255))
  ctx.set_line_width(2.0)
  // Triangle path: fill + stroke.
  ctx.begin_path()
  ctx.move_to(10.0, 10.0)
  ctx.line_to(90.0, 10.0)
  ctx.line_to(50.0, 80.0)
  ctx.close_path()
  ctx.fill()
  ctx.stroke()
  // Bezier curve, dashed.
  ctx.set_line_dash([6.0, 4.0])
  ctx.begin_path()
  ctx.move_to(10.0, 100.0)
  ctx.bezier_curve_to(40.0, 40.0, 70.0, 140.0, 110.0, 100.0)
  ctx.stroke()
  let solid_len = ctx.builder().len()
  assert_true(solid_len > 10)
  // Arc + text with center align.
  ctx.set_line_dash([])
  ctx.set_font(size=12.0)
  ctx.set_text_align(@wc.TextAlign::Center)
  ctx.begin_path()
  ctx.arc(150.0, 60.0, 30.0, 0.0, 3.14159265)
  ctx.stroke()
  ctx.set_fill_style(@color.Color::rgba(r=0, g=0, b=0, a=255))
  let w = ctx.measure_text("hello")
  assert_true(w > 20.0 && w < 60.0)
  ctx.fill_text("hello", 100.0, 150.0)
  let bytes = ctx.to_bytes()
  assert_true(@UiCanvas.draw_batch_is_hdb1(bytes))
  let cmds = @UiCanvas.draw_batch_decode(bytes).unwrap()
  assert_true(cmds.length() > 40)
  // Filled triangle must contain fill_rect strips; text must appear.
  let mut saw_fill_rect = false
  let mut saw_text = false
  let mut text_x = -1000.0
  for c in cmds {
    match c {
      @UiCanvas.DrawBatchCmd::FillRect(_, _, _, _, _, _, _, _) =>
        saw_fill_rect = true
      @UiCanvas.DrawBatchCmd::DrawText(t, x, _, _, _, _, _, _, _) if t ==
        "hello" => {
        saw_text = true
        text_x = x
      }
      _ => ()
    }
  }
  assert_true(saw_fill_rect)
  assert_true(saw_text)
  // Center-aligned: text starts left of the anchor x=100.
  assert_true(text_x < 100.0 && text_x > 60.0)
}

///|
test "WebCanvas dash segmentation splits a long stroke into on-chunks" {
  let mk = fn(dash : Array[Double]) -> Int32 {
    let ctx = @wc.CanvasCtx::new()
    ctx.set_line_dash(dash)
    ctx.begin_path()
    ctx.move_to(0.0, 0.0)
    ctx.line_to(200.0, 0.0)
    ctx.stroke()
    ctx.builder().len()
  }
  let solid = mk([])
  let dashed = mk([8.0, 8.0])
  assert_eq(solid, 1)
  // 200px at 8-on/8-off => 13 on-chunks (200/16 = 12.5).
  assert_true(dashed >= 12 && dashed <= 14)
  let bytes_ok = {
    let ctx = @wc.CanvasCtx::new()
    ctx.set_line_dash([8.0, 8.0])
    ctx.begin_path()
    ctx.move_to(0.0, 0.0)
    ctx.line_to(200.0, 0.0)
    ctx.stroke()
    @UiCanvas.draw_batch_is_hdb1(ctx.to_bytes())
  }
  assert_true(bytes_ok)
}
