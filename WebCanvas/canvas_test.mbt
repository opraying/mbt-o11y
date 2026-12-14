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
  // fill + stroke + dashed curve: one path command each.
  assert_eq(solid_len, 3)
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
  assert_true(cmds.length() >= 5)
  // The triangle is one filled path; text must appear.
  let mut saw_fill_rect = false
  let mut saw_text = false
  let mut text_x = -1000.0
  for c in cmds {
    match c {
      @UiCanvas.DrawBatchCmd::FillPath(_, _, _) => saw_fill_rect = true
      @UiCanvas.DrawBatchCmd::DrawText(t, x, _, _, _, align, _, _, _, _) if t ==
        "hello" => {
        saw_text = true
        text_x = x
        assert_eq(align, Center)
      }
      _ => ()
    }
  }
  assert_true(saw_fill_rect)
  assert_true(saw_text)
  // Center-aligned: the host anchors the run at x = 100.
  assert_eq(text_x, 100.0)
}

///|
test "WebCanvas dashed stroke is one dashed path that lowers to on-chunks" {
  let ctx = @wc.CanvasCtx::new()
  ctx.set_line_dash([8.0, 8.0])
  ctx.begin_path()
  ctx.move_to(0.0, 0.0)
  ctx.line_to(200.0, 0.0)
  ctx.stroke()
  let cmds = @UiCanvas.draw_batch_decode(ctx.to_bytes()).unwrap()
  assert_eq(cmds.length(), 1)
  match cmds[0] {
    StrokePath(_, s, _) => assert_eq(s.dash, [8.0, 8.0])
    _ => fail("expected StrokePath")
  }
  // 200px at 8-on/8-off => 13 on-chunks (200/16 = 12.5).
  let lowered = @UiCanvas.lower_draw_batch(cmds)
  assert_true(lowered.length() >= 12 && lowered.length() <= 14)
}
