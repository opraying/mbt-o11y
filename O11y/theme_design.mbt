///|
/// Chart themes derived from a design system's semantic color tokens, so
/// charts follow the app's skin (and its light / dark scheme) instead of a
/// fixed palette.
///
/// Token roles: text `foreground`, axis labels `muted-foreground`,
/// hairlines `border`, tooltip / pills `popover`, crosshair `foreground`,
/// selection `primary`, thresholds and errors `destructive`. Categorical
/// series use `chart-1` .. `chart-5`, then `warning`; the latency roles
/// map p50 / p95 / p99 to `info` / `warning` / `destructive`.

///|
fn token(
  spec : @tokens.DesignSystemSpec,
  name : String,
  dark : Bool,
  fallback : @color.Color,
) -> @color.Color {
  match spec.resolve_color(name, dark~) {
    Some(v) => @color.Color::from_packed(v)
    None => fallback
  }
}

///|
/// Theme from `spec`'s `dark` or light token map; tokens the design does
/// not define fall back to `ChartTheme::dark()` / `default()`. The plot
/// background is transparent (charts sit on their card).
pub fn ChartTheme::from_design(
  spec : @tokens.DesignSystemSpec,
  dark~ : Bool = false,
) -> ChartTheme {
  let base = if dark { ChartTheme::dark() } else { ChartTheme::default() }
  let fg = token(spec, "foreground", dark, base.text)
  // Categorical colors must read as different series: skip near-duplicates.
  let palette : Array[@color.Color] = []
  let distinct = fn(c : @color.Color) {
    palette.iter().all(fn(p) { color_distance(p, c) >= 90.0 })
  }
  for name in ["chart-1", "chart-2", "chart-3", "chart-5", "warning", "chart-4"] {
    match spec.resolve_color(name, dark~) {
      Some(v) => {
        let c = @color.Color::from_packed(v)
        if distinct(c) {
          palette.push(c)
        }
      }
      None => ()
    }
  }
  // Pad with the built-in palette so long legends stay distinct.
  for c in base.palette {
    if palette.length() >= 8 {
      break
    }
    if distinct(c) {
      palette.push(c)
    }
  }
  let card = token(spec, "card", dark, base.background)
  {
    background: card.with_alpha(0.0),
    text: fg,
    muted: token(spec, "muted-foreground", dark, base.muted),
    grid: fg.with_alpha(0.14),
    cursor: fg,
    selection: token(spec, "primary", dark, base.selection),
    error: token(spec, "destructive", dark, base.error),
    surface: token(spec, "popover", dark, base.surface),
    border: token(spec, "border", dark, base.border),
    palette,
    series: {
      p50: token(spec, "info", dark, base.series.p50),
      p95: token(spec, "warning", dark, base.series.p95),
      p99: token(spec, "destructive", dark, base.series.p99),
      errors: token(spec, "destructive", dark, base.series.errors),
      throughput: token(spec, "chart-1", dark, base.series.throughput),
      ok: token(spec, "success", dark, base.series.ok),
    },
  }
}

///|
/// "Redmean" weighted RGB distance (0 .. ~765): cheap and close enough to
/// perceptual difference for telling palette entries apart.
fn color_distance(a : @color.Color, b : @color.Color) -> Double {
  let rm = (a.r() + b.r()).to_double() / 2.0
  let dr = (a.r() - b.r()).to_double()
  let dg = (a.g() - b.g()).to_double()
  let db = (a.b() - b.b()).to_double()
  ((2.0 + rm / 256.0) * dr * dr +
  4.0 * dg * dg +
  (2.0 + (255.0 - rm) / 256.0) * db * db).sqrt()
}
