///|
/// HDB1 plot & overlay renderers: `render_plot` draws grid, axes, thresholds
/// and series traces; `render_overlay` draws the cursor crosshair, cursor
/// dots and the selection box as a *separate* batch.
///
/// The two-batch split: moving the pointer only re-renders the overlay
/// batch, never the data layer. Both batches are canonical
/// HDB1 (`@UiCanvas.DrawBatchBuilder`) replayed by every host driver
/// (Apple CG, Android Canvas, Win D2D, Linux Cairo, Web Canvas2D).
/// Dash note: HDB1 has no dash op, so dashed thresholds are emitted as
/// manual on/off segments (MVP-1).

///|
#derive(Eq, Debug)
pub(all) struct ChartTheme {
  background : @color.Color
  text : @color.Color
  muted : @color.Color
  grid : @color.Color
  cursor : @color.Color
  selection : @color.Color
  error : @color.Color
  palette : Array[@color.Color]
}

///|
/// Default light theme; series palette is color-blind-checked (Okabe-Ito
/// ordering).
pub fn ChartTheme::default() -> ChartTheme {
  {
    background: @color.Color::rgb(r=255, g=255, b=255),
    text: @color.Color::rgb(r=24, g=24, b=27),
    muted: @color.Color::rgb(r=113, g=113, b=122),
    grid: @color.Color::rgba(r=161, g=161, b=170, a=70),
    cursor: @color.Color::rgb(r=24, g=24, b=27),
    selection: @color.Color::rgb(r=37, g=99, b=235),
    error: @color.Color::rgb(r=227, g=73, b=72),
    palette: default_palette(),
  }
}

///|
/// Dark theme for vibrant/desktop hosts.
pub fn ChartTheme::dark() -> ChartTheme {
  {
    ..ChartTheme::default(),
    background: @color.Color::from_rgb_hex(0x18181BU),
    text: @color.Color::from_rgb_hex(0xFAFAFAU),
    muted: @color.Color::from_rgb_hex(0xA1A1AAU),
    grid: @color.Color::rgba(r=161, g=161, b=170, a=60),
    cursor: @color.Color::from_rgb_hex(0xFAFAFAU),
  }
}

///|
pub fn default_palette() -> Array[@color.Color] {
  [
    @color.Color::from_rgb_hex(0x0072B2U),
    @color.Color::from_rgb_hex(0xE69F00U),
    @color.Color::from_rgb_hex(0x009E73U),
    @color.Color::from_rgb_hex(0xD55E00U),
    @color.Color::from_rgb_hex(0xCC79A7U),
    @color.Color::from_rgb_hex(0x56B4E9U),
    @color.Color::from_rgb_hex(0xF0E442U),
    @color.Color::from_rgb_hex(0x000000U),
  ]
}

///|
fn color_rgba(c : @color.Color) -> (Double, Double, Double, Double) {
  (
    c.r().to_double() / 255.0,
    c.g().to_double() / 255.0,
    c.b().to_double() / 255.0,
    c.a().to_double() / 255.0,
  )
}

///|
fn emit_threshold(
  out : @UiCanvas.DrawBatchBuilder,
  rect : @chart.PlotRect,
  y_frac : Double,
  color : @color.Color,
  dash : Bool,
) -> Unit {
  if y_frac < 0.0 || y_frac > 1.0 {
    return
  }
  let (r, g, b, a) = color_rgba(color)
  let py = rect.plot_y(y_frac)
  if !dash {
    out.draw_line(rect.x, py, rect.x + rect.w, py, 1.0, r, g, b, a~)
  } else {
    // HDB1 has no dash op: emulate with 6px on / 4px off segments.
    let mut x = rect.x
    let mut on = true
    while x < rect.x + rect.w {
      let seg = if on { 6.0 } else { 4.0 }
      let x2 = (x + seg).min(rect.x + rect.w)
      if on {
        out.draw_line(x, py, x2, py, 1.0, r, g, b, a~)
      }
      x = x2
      on = !on
    }
  }
}

///|
/// Render the data layer for `engine` into `rect`. Caller owns sizing;
/// `rect` already excludes axis margins.
pub fn emit_plot(
  out : @UiCanvas.DrawBatchBuilder,
  engine : ChartEngine,
  rect : @chart.PlotRect,
  theme~ : ChartTheme = ChartTheme::default(),
) -> Unit {
  let (x0, x1) = engine.viewport()
  let (y0, y1) = engine.y_range()
  let (br, bgc, bb, ba) = color_rgba(theme.background)
  out.save()
  out.fill_rect(rect.x, rect.y, rect.w, rect.h, br, bgc, bb, a=ba)
  let xscale = @chart.TimeScale::new(x0, x1)
  let yscale = @chart.LinearScale::new(y0, y1)
  let x_count = (rect.w / 90.0).floor().to_int().max(2)
  let x_ticks = xscale.ticks(x_count)
  let raw_y_ticks = yscale.ticks(5)
  let y_ticks : Array[@chart.Tick] = raw_y_ticks.map(fn(tk) {
    {
      at: tk.at,
      value: tk.value,
      label: format_value(tk.value, unit=engine.unit()),
    }
  })
  let grid_c = theme.grid
  @chart.emit_grid_ops(out, rect, x_ticks, y_ticks, grid_c)
  let axis_style : @chart.AxisStyle = {
    ..@chart.AxisStyle::default(),
    stroke_color: theme.muted,
    text_color: theme.muted,
    grid_color: Some(grid_c),
    font_size: 11.0,
  }
  @chart.emit_axis_ops(out, rect, @chart.Bottom, x_ticks, style=axis_style)
  @chart.emit_axis_ops(out, rect, @chart.Left, y_ticks, style=axis_style)
  out.clip_rect(rect.x, rect.y, rect.w, rect.h)
  // Thresholds first so series draw over them.
  for th in engine.thresholds() {
    let frac = (th.value - y0) / (y1 - y0)
    emit_threshold(out, rect, frac, theme.error, th.dash)
    if !th.label.is_empty() && frac >= 0.0 && frac <= 1.0 {
      let (er, eg, eb, ea) = color_rgba(theme.error)
      out.draw_text(
        th.label,
        rect.x + rect.w - 6.0 - th.label.length().to_double() * 6.0,
        rect.plot_y(frac) - 3.0,
        10.0,
        er,
        eg,
        eb,
        a=ea,
      )
    }
  }
  // Annotations: vertical dashed markers with labels at the top.
  for ann in engine.annotations() {
    let fx = (ann.time - x0) / (x1 - x0)
    if fx >= 0.0 && fx <= 1.0 {
      let px = rect.plot_x(fx)
      let (mr, mg, mb, ma) = color_rgba(theme.muted)
      let mut yy = rect.y
      let mut on_seg = true
      while yy < rect.y + rect.h {
        let seg = if on_seg { 6.0 } else { 4.0 }
        let y2 = (yy + seg).min(rect.y + rect.h)
        if on_seg {
          out.draw_line(px, yy, px, y2, 1.0, mr, mg, mb, a=ma)
        }
        yy = y2
        on_seg = !on_seg
      }
      if !ann.label.is_empty() {
        let (tr2, tg2, tb2, ta2) = color_rgba(theme.text)
        out.draw_text(
          ann.label,
          px + 3.0,
          rect.y + 11.0,
          10.0,
          tr2,
          tg2,
          tb2,
          a=ta2,
        )
      }
    }
  }
  match engine.store() {
    Some(st) => {
      let cols = engine.series()
      let mut s = 0
      while s < cols.length() && s < st.series_count() {
        if cols[s].show {
          let (fx, fy) = st.trace(
            s,
            x0,
            x1,
            y0,
            y1,
            engine.width_px(),
            span_gaps=cols[s].span_gaps,
          )
          if fx.length() >= 2 {
            let col = theme.palette[s % theme.palette.length()]
            @chart.emit_line_ops(
              out,
              rect,
              fx,
              fy,
              curve=@chart.CurveKind::Linear,
              stroke_color=col,
              stroke_width=1.5,
            )
          }
        }
        s = s + 1
      }
    }
    None => ()
  }
  out.restore()
}

///|
/// Render the data layer for `engine` into `rect` as its own HDB1 batch.
pub fn render_plot(
  engine : ChartEngine,
  rect : @chart.PlotRect,
  theme~ : ChartTheme = ChartTheme::default(),
) -> @UiCanvas.DrawBatchBuilder {
  let out = @UiCanvas.DrawBatchBuilder::new()
  emit_plot(out, engine, rect, theme~)
  out
}

///|
/// Render the interaction layer (cursor + selection) into a separate batch.
/// Cheap enough to rebuild on every pointer move.
pub fn emit_overlay(
  out : @UiCanvas.DrawBatchBuilder,
  engine : ChartEngine,
  rect : @chart.PlotRect,
  theme~ : ChartTheme = ChartTheme::default(),
) -> Unit {
  let (x0, x1) = engine.viewport()
  let (y0, y1) = engine.y_range()
  let _ = (x0, x1)
  out.save()
  out.clip_rect(rect.x, rect.y, rect.w, rect.h)
  match engine.selection_fracs() {
    Some((fa, fb)) => {
      let (r, g, b, a) = color_rgba(theme.selection)
      let sx = rect.plot_x(fa.max(0.0).min(1.0))
      let sw = rect.plot_x(fb.max(0.0).min(1.0)) - sx
      if sw > 0.0 {
        out.fill_rect(sx, rect.y, sw, rect.h, r, g, b, a=0.10)
        out.stroke_rect(sx, rect.y, sw, rect.h, 1.0, r, g, b, a~)
      }
    }
    None => ()
  }
  match engine.cursor_frac() {
    Some(fc) if fc >= 0.0 && fc <= 1.0 => {
      let (r, g, b, a) = color_rgba(theme.cursor)
      let px = rect.plot_x(fc)
      out.draw_line(px, rect.y, px, rect.y + rect.h, 1.0, r, g, b, a~)
      let values = engine.cursor_values()
      let cols = engine.series()
      let mut s = 0
      while s < values.length() && s < cols.length() {
        match values[s] {
          Some(v) if cols[s].show => {
            let fy = (v - y0) / (y1 - y0)
            if fy >= 0.0 && fy <= 1.0 {
              let (cr, cg, cb, ca) = color_rgba(
                theme.palette[s % theme.palette.length()],
              )
              out.fill_circle(px, rect.plot_y(fy), 3.0, cr, cg, cb, a=ca)
            }
          }
          _ => ()
        }
        s = s + 1
      }
      // Cursor readout: time + per-series values, top-left inside the plot.
      let (tr4, tg4, tb4, ta4) = color_rgba(theme.text)
      let mut line_y = rect.y + 12.0
      match engine.store() {
        Some(st) if engine.cursor_index() >= 0 &&
          engine.cursor_index() < st.length() =>
          out.draw_text(
            format_time_clock(st.x(engine.cursor_index())),
            rect.x + 6.0,
            line_y,
            11.0,
            tr4,
            tg4,
            tb4,
            a=ta4,
          )
        _ => ()
      }
      line_y = line_y + 14.0
      let mut s2 = 0
      while s2 < values.length() && s2 < cols.length() {
        if cols[s2].show {
          let vtxt = match values[s2] {
            Some(v) => format_value(v, unit=engine.unit())
            None => "—"
          }
          let (cr, cg, cb, ca) = color_rgba(
            theme.palette[s2 % theme.palette.length()],
          )
          out.fill_circle(rect.x + 9.0, line_y - 3.5, 3.0, cr, cg, cb, a=ca)
          out.draw_text(
            "\{cols[s2].label} \{vtxt}",
            rect.x + 16.0,
            line_y,
            11.0,
            tr4,
            tg4,
            tb4,
            a=ta4,
          )
          line_y = line_y + 14.0
        }
        s2 = s2 + 1
      }
    }
    _ => ()
  }
  out.restore()
}

///|
/// Render the interaction layer for `engine` into `rect` as its own batch.
pub fn render_overlay(
  engine : ChartEngine,
  rect : @chart.PlotRect,
  theme~ : ChartTheme = ChartTheme::default(),
) -> @UiCanvas.DrawBatchBuilder {
  let out = @UiCanvas.DrawBatchBuilder::new()
  emit_overlay(out, engine, rect, theme~)
  out
}

///|
/// Plot + overlay merged into one HDB1 batch for single-canvas hosts
/// (MVP component shell). Prefer separate batches when the host can stack
/// two canvas views (pointer moves then only redraw the overlay).
pub fn render_merged(
  engine : ChartEngine,
  rect : @chart.PlotRect,
  theme~ : ChartTheme = ChartTheme::default(),
) -> @UiCanvas.DrawBatchBuilder {
  let out = @UiCanvas.DrawBatchBuilder::new()
  emit_plot(out, engine, rect, theme~)
  emit_overlay(out, engine, rect, theme~)
  out
}
