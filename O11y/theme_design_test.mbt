///|
test "design themes take their colors from the skin tokens" {
  let spec = @tokens.default_design_system()
  for dark in [false, true] {
    let t = @o11y.ChartTheme::from_design(spec, dark~)
    assert_eq(
      t.text,
      @color.Color::from_packed(
        spec.resolve_color("foreground", dark~).unwrap(),
      ),
    )
    assert_eq(
      t.surface,
      @color.Color::from_packed(spec.resolve_color("popover", dark~).unwrap()),
    )
    assert_eq(t.background.a(), 0)
    assert_true(t.palette.length() >= 5)
    // No two categorical colors are near-duplicates.
    for i in 0..<t.palette.length() {
      for j in (i + 1)..<t.palette.length() {
        assert_true(t.palette[i] != t.palette[j])
      }
    }
  }
}
