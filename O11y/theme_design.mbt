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
let design_default_base : ChartTheme = ChartTheme::default()

///|
let design_dark_base : ChartTheme = ChartTheme::dark()

///|
let design_chart_tokens : Array[String] = [
  "chart-1", "chart-2", "chart-3", "chart-5", "warning", "chart-4",
]

///|
fn is_distinct_color(palette : Array[@color.Color], c : @color.Color) -> Bool {
  for p in palette {
    if color_distance(p, c) < 90.0 {
      return false
    }
  }
  true
}

///|
/// Theme from `spec`'s `dark` or light token map; tokens the design does
/// not define fall back to `ChartTheme::dark()` / `default()`. The plot
/// background is transparent (charts sit on their card).
pub fn ChartTheme::from_design(
  spec : @tokens.DesignSystemSpec,
  dark~ : Bool = false,
) -> ChartTheme {
  let base = if dark { design_dark_base } else { design_default_base }
  let fg = token(spec, "foreground", dark, base.text)
  // Categorical colors must read as different series: skip near-duplicates.
  let palette : Array[@color.Color] = Array(capacity=8)
  for name in design_chart_tokens {
    match spec.resolve_color(name, dark~) {
      Some(v) => {
        let c = @color.Color::from_packed(v)
        if is_distinct_color(palette, c) {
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
    if is_distinct_color(palette, c) {
      palette.push(c)
    }
  }
  let card = token(spec, "card", dark, base.background)
  let destr = spec.resolve_color("destructive", dark~)
  let warn = spec.resolve_color("warning", dark~)
  let chart1 = spec.resolve_color("chart-1", dark~)
  {
    background: card.with_alpha(0.0),
    text: fg,
    muted: token(spec, "muted-foreground", dark, base.muted),
    grid: fg.with_alpha(0.14),
    cursor: fg,
    selection: token(spec, "primary", dark, base.selection),
    error: match destr {
      Some(v) => @color.Color::from_packed(v)
      None => base.error
    },
    surface: token(spec, "popover", dark, base.surface),
    border: token(spec, "border", dark, base.border),
    palette,
    series: {
      p50: token(spec, "info", dark, base.series.p50),
      p95: match warn {
        Some(v) => @color.Color::from_packed(v)
        None => base.series.p95
      },
      p99: match destr {
        Some(v) => @color.Color::from_packed(v)
        None => base.series.p99
      },
      errors: match destr {
        Some(v) => @color.Color::from_packed(v)
        None => base.series.errors
      },
      throughput: match chart1 {
        Some(v) => @color.Color::from_packed(v)
        None => base.series.throughput
      },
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
