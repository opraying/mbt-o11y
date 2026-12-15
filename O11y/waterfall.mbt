///|
/// Trace waterfall engine + renderer: span tree model (self time, critical
/// path, pre-order rows) and folded-row bar rendering.
///
/// Rendering draws only the visible row window (caller passes
/// `first_row`/`row_count`), so 10k-span traces stay O(window) per frame.

///|
#derive(Eq, Debug)
pub(all) struct SpanEvent {
  offset_ms : Double
  name : String
  is_error : Bool
}

///|
#derive(Eq, Debug)
pub(all) struct Span {
  span_id : String
  trace_id : String
  parent_id : String?
  name : String
  service : String
  start_ms : Double
  duration_ms : Double
  is_error : Bool
  events : Array[SpanEvent]
}

///|
#derive(Eq, Debug)
pub(all) struct WaterfallRow {
  span_id : String
  trace_id : String
  has_children : Bool
  ancestor_lines : Array[Bool]
  name : String
  service : String
  depth : Int32
  start_ms : Double
  duration_ms : Double
  self_ms : Double
  is_error : Bool
  on_critical_path : Bool
  events : Array[SpanEvent]
}

///|
pub struct TraceModel {
  priv rows : Array[WaterfallRow]
  priv start_ms : Double
  priv end_ms : Double
}

///|
fn waterfall_dfs(
  idx : Int32,
  depth : Int32,
  lines_stack : Array[Bool],
  spans : Array[Span],
  first_child : FixedArray[Int32],
  next_sibling : FixedArray[Int32],
  child_count : FixedArray[Int32],
  critical : Array[Bool],
  collapsed_set : Map[String, Bool]?,
  rows : Array[WaterfallRow],
) -> Unit {
  let sp = spans[idx]
  let mut child_sum = 0.0
  let mut ch = first_child[idx]
  while ch >= 0 {
    child_sum = child_sum + spans[ch].duration_ms.max(0.0)
    ch = next_sibling[ch]
  }
  rows.push({
    span_id: sp.span_id,
    trace_id: sp.trace_id,
    has_children: child_count[idx] > 0,
    ancestor_lines: if lines_stack.is_empty() {
      []
    } else {
      lines_stack.copy()
    },
    name: sp.name,
    service: sp.service,
    depth,
    start_ms: sp.start_ms,
    duration_ms: sp.duration_ms.max(0.0),
    self_ms: (sp.duration_ms.max(0.0) - child_sum).max(0.0),
    is_error: sp.is_error,
    on_critical_path: critical[idx],
    events: if sp.events.is_empty() {
      []
    } else {
      sp.events.copy()
    },
  })
  match collapsed_set {
    Some(set) => if set.contains(sp.span_id) { return }
    None => ()
  }
  ch = first_child[idx]
  while ch >= 0 {
    let nxt = next_sibling[ch]
    lines_stack.push(nxt >= 0)
    waterfall_dfs(
      ch,
      depth + 1,
      lines_stack,
      spans,
      first_child,
      next_sibling,
      child_count,
      critical,
      collapsed_set,
      rows,
    )
    ignore(lines_stack.pop())
    ch = nxt
  }
}

///|
pub fn TraceModel::from_spans(
  spans : Array[Span],
  collapsed~ : Array[String] = [],
) -> TraceModel {
  let n = spans.length()
  if n == 0 {
    return { rows: [], start_ms: 0.0, end_ms: 0.0, }
  }
  // Index children by parent id; roots are spans whose parent is missing.
  let by_id : Map[String, Int32] = Map([], capacity=n)
  let mut i = 0
  while i < n {
    by_id.set(spans[i].span_id, i)
    i = i + 1
  }
  let first_child : FixedArray[Int32] = FixedArray::make(n, -1)
  let last_child : FixedArray[Int32] = FixedArray::make(n, -1)
  let next_sibling : FixedArray[Int32] = FixedArray::make(n, -1)
  let child_count : FixedArray[Int32] = FixedArray::make(n, 0)
  let roots : Array[Int32] = []
  let mut s0 = 0.0
  let mut s1 = 0.0
  let mut any = false
  let mut i2 = 0
  while i2 < n {
    let sp = spans[i2]
    if !any {
      s0 = sp.start_ms
      s1 = sp.start_ms + sp.duration_ms.max(0.0)
      any = true
    } else {
      if sp.start_ms < s0 {
        s0 = sp.start_ms
      }
      let e = sp.start_ms + sp.duration_ms.max(0.0)
      if e > s1 {
        s1 = e
      }
    }
    match sp.parent_id {
      Some(pid) => {
        let pi = match by_id.get(pid) {
          Some(idx) => idx
          None => -1
        }
        if pi >= 0 && pi != i2 {
          let prev_last = last_child[pi]
          if prev_last < 0 {
            first_child[pi] = i2
          } else {
            next_sibling[prev_last] = i2
          }
          last_child[pi] = i2
          child_count[pi] = child_count[pi] + 1
        } else {
          roots.push(i2)
        }
      }
      None => roots.push(i2)
    }
    i2 = i2 + 1
  }
  // Children ordered by start time within each parent (stable via index tie-break).
  let scratch : Array[Int32] = Array(capacity=64)
  let mut u = 0
  while u < n {
    let cnt = child_count[u]
    if cnt > 1 {
      scratch.clear()
      let mut ch = first_child[u]
      while ch >= 0 {
        scratch.push(ch)
        ch = next_sibling[ch]
      }
      scratch.sort_by(fn(a, b) {
        let cmp = spans[a].start_ms.compare(spans[b].start_ms)
        if cmp != 0 {
          cmp
        } else {
          a.compare(b)
        }
      })
      first_child[u] = scratch[0]
      let mut k = 0
      while k + 1 < cnt {
        next_sibling[scratch[k]] = scratch[k + 1]
        k = k + 1
      }
      let tail = scratch[cnt - 1]
      next_sibling[tail] = -1
      last_child[u] = tail
    }
    u = u + 1
  }
  // Critical path: from the longest root, greedily follow the
  // longest-duration child (MVP approximation of the true critical path).
  let critical : Array[Bool] = Array::make(n, false)
  if roots.length() > 0 {
    let mut best_root = roots[0]
    let mut r = 1
    while r < roots.length() {
      if spans[roots[r]].duration_ms > spans[best_root].duration_ms {
        best_root = roots[r]
      }
      r = r + 1
    }
    let mut cur = best_root
    while true {
      critical[cur] = true
      let mut ch = first_child[cur]
      if ch < 0 {
        break
      }
      let mut best_child = ch
      ch = next_sibling[ch]
      while ch >= 0 {
        if spans[ch].duration_ms > spans[best_child].duration_ms {
          best_child = ch
        }
        ch = next_sibling[ch]
      }
      cur = best_child
    }
  }
  let collapsed_set : Map[String, Bool]? = if collapsed.is_empty() {
    None
  } else {
    let m : Map[String, Bool] = Map([], capacity=collapsed.length())
    for cid in collapsed {
      m[cid] = true
    }
    Some(m)
  }
  // Pre-order DFS rows.
  let rows : Array[WaterfallRow] = Array(capacity=n)
  if any {
    if roots.length() > 1 {
      roots.sort_by(fn(a, b) {
        let cmp = spans[a].start_ms.compare(spans[b].start_ms)
        if cmp != 0 {
          cmp
        } else {
          a.compare(b)
        }
      })
    }
    let lines_stack : Array[Bool] = Array(capacity=32)
    for ridx in roots {
      waterfall_dfs(
        ridx, 0, lines_stack, spans, first_child, next_sibling, child_count, critical,
        collapsed_set, rows,
      )
    }
  }
  { rows, start_ms: s0, end_ms: s1, }
}

///|
pub fn TraceModel::row(self : TraceModel, i : Int32) -> WaterfallRow? {
  self.rows.get(i)
}

///|
/// Row index of span `span_id` (`None` when absent or folded away).
pub fn TraceModel::row_index(self : TraceModel, span_id : String) -> Int32? {
  for i, r in self.rows {
    if r.span_id == span_id {
      return Some(i)
    }
  }
  None
}

///|
/// A copy of the rows (prefer `row` / `row_index` / `row_count` on long
/// traces).
pub fn TraceModel::rows(self : TraceModel) -> Array[WaterfallRow] {
  let out : Array[WaterfallRow] = []
  for r in self.rows {
    out.push(r)
  }
  out
}

///|
pub fn TraceModel::row_count(self : TraceModel) -> Int32 {
  self.rows.length()
}

///|
pub fn TraceModel::extent(self : TraceModel) -> (Double, Double) {
  (self.start_ms, self.end_ms)
}

///|
fn hash_str(s : String) -> Int32 {
  let mut h = 5381
  for c in s {
    h = ((h * 33) ^ c.to_int()) & 0x7fffffff
  }
  h
}

///|
/// Truncate `s` to about `max_chars` characters with an ellipsis.
fn truncate_label(s : String, max_chars : Int32) -> String {
  if max_chars <= 0 {
    return ""
  }
  let sb = StringBuilder()
  let mut n = 0
  for c in s {
    if n >= max_chars - 1 {
      sb.write_string("…")
      return sb.to_string()
    }
    sb.write_char(c)
    n = n + 1
  }
  sb.to_string()
}

///|
/// Render the visible row window of the waterfall into `rect`.
/// `label_width` reserves the left gutter for span names; the remaining
/// width maps the trace extent linearly. Non-critical bars are faded
/// unless `fade_non_critical` is false.
pub fn render_waterfall(
  model : TraceModel,
  rect : @chart.PlotRect,
  label_width~ : Double = 180.0,
  row_height~ : Double = 18.0,
  first_row~ : Int32 = 0,
  row_count~ : Int32 = 20,
  selected_id~ : String? = None,
  fade_non_critical~ : Bool = true,
  minimap_height~ : Double = 18.0,
  right_gutter~ : Double = 0.0,
  segmented~ : Bool = false,
  palette~ : Array[@color.Color] = [],
  view~ : (Double, Double)? = None,
  hover_row~ : Int32? = None,
  axis_height~ : Double = 0.0,
  bg~ : @color.Color = @color.Color::rgba(r=24, g=24, b=27, a=255),
  label_color~ : @color.Color = @color.Color::rgba(r=228, g=228, b=231, a=255),
  error_color~ : @color.Color = @color.Color::rgba(r=248, g=113, b=113, a=255),
) -> @UiCanvas.DrawBatchBuilder {
  let out = @UiCanvas.DrawBatchBuilder::new()
  let (br, bgc, bb, ba) = (
    bg.r().to_double() / 255.0,
    bg.g().to_double() / 255.0,
    bg.b().to_double() / 255.0,
    bg.a().to_double() / 255.0,
  )
  // A transparent background (the card shows through) costs a full-canvas
  // blend on raster hosts for nothing.
  if ba > 0.0 {
    out.fill_rect(rect.x, rect.y, rect.w, rect.h, br, bgc, bb, a=ba)
  }
  out.save()
  out.clip_rect(rect.x, rect.y, rect.w, rect.h)
  let pal = if palette.length() == 0 { flame_palette() } else { palette }
  let (lr, lg, lb, la) = (
    label_color.r().to_double() / 255.0,
    label_color.g().to_double() / 255.0,
    label_color.b().to_double() / 255.0,
    label_color.a().to_double() / 255.0,
  )
  let (er, eg, eb, ea) = (
    error_color.r().to_double() / 255.0,
    error_color.g().to_double() / 255.0,
    error_color.b().to_double() / 255.0,
    error_color.a().to_double() / 255.0,
  )
  let (trace_t0, _) = model.extent()
  let (t0, t1) = match view {
    Some(v) => v
    None => model.extent()
  }
  let span = (t1 - t0).max(1.0e-6)
  let bar_x0 = rect.x + label_width
  let bar_w_total = (rect.w - label_width - right_gutter).max(1.0)
  let rows = model.rows
  let start = first_row.max(0).min(rows.length())
  let end = (start + row_count.max(0)).min(rows.length())
  let bars_top = rect.y +
    (if minimap_height > 0.0 { minimap_height + 4.0 } else { 0.0 }) +
    axis_height
  let bar_x1 = bar_x0 + bar_w_total
  if axis_height > 0.0 {
    // Time axis of the shown window, offsets from the trace start; light
    // guides run down through the rows.
    let scale = @chart.LinearScale::new(t0 - trace_t0, t1 - trace_t0)
    let ticks = scale.ticks((bar_w_total / 90.0).floor().to_int().max(2))
    let rows_bottom = bars_top +
      (first_row.max(0) + row_count.max(0)).min(model.rows.length()).to_double() *
      row_height -
      first_row.max(0).to_double() * row_height
    for tk in ticks {
      let tx = bar_x0 + (tk.value + trace_t0 - t0) / span * bar_w_total
      if tx < bar_x0 - 0.5 || tx > bar_x1 + 0.5 {
        continue
      }
      out.draw_line(
        tx.round() + 0.5,
        bars_top - 2.0,
        tx.round() + 0.5,
        rows_bottom,
        1.0,
        lr,
        lg,
        lb,
        a=la * 0.08,
      )
      out.draw_text(
        format_value(tk.value, unit="ms"),
        tx,
        bars_top - 6.0,
        10.0,
        lr,
        lg,
        lb,
        a=la * 0.6,
        align=Center,
      )
    }
  }
  if minimap_height > 0.0 && rows.length() > 0 {
    // Minimap: every span compressed into the strip; outline = visible rows.
    out.fill_rect(rect.x, rect.y, rect.w, minimap_height, 1.0, 1.0, 1.0, a=0.05)
    let total_rows = rows.length().max(1)
    let mut mi = 0
    while mi < rows.length() {
      let mrow = rows[mi]
      let my = rect.y + mi.to_double() * minimap_height / total_rows.to_double()
      let mx = rect.x + (mrow.start_ms - t0) / span * rect.w
      let mw = (mrow.duration_ms / span * rect.w).max(1.0)
      let mcol = pal[hash_str(mrow.service) % pal.length()]
      out.fill_rect(
        mx,
        my,
        mw,
        (minimap_height / total_rows.to_double()).max(1.0),
        mcol.r().to_double() / 255.0,
        mcol.g().to_double() / 255.0,
        mcol.b().to_double() / 255.0,
        a=0.85,
      )
      mi = mi + 1
    }
    let band_y = rect.y +
      start.to_double() * minimap_height / total_rows.to_double()
    let band_h = ((end - start).to_double() *
    minimap_height /
    total_rows.to_double()).max(2.0)
    out.stroke_rect(rect.x, band_y, rect.w, band_h, 1.0, 1.0, 1.0, 1.0, a=0.8)
  }
  let mut i = start
  while i < end {
    let row = rows[i]
    let y = bars_top + (i - start).to_double() * row_height
    let selected = match selected_id {
      Some(id) => id == row.span_id
      None => false
    }
    if selected {
      out.fill_rect(rect.x, y, rect.w, row_height, 1.0, 1.0, 1.0, a=0.08)
    } else if hover_row == Some(i) {
      out.fill_rect(rect.x, y, rect.w, row_height, 1.0, 1.0, 1.0, a=0.045)
    }
    let indent = row.depth.to_double() * 12.0
    // Tree guides: continuing vertical lines for ancestors with siblings.
    let mut gl = 0
    while gl < row.ancestor_lines.length() {
      if row.ancestor_lines[gl] {
        let gx = rect.x + gl.to_double() * 12.0 + 5.0
        out.draw_line(gx, y, gx, y + row_height, 1.0, lr, lg, lb, a=la * 0.35)
      }
      gl = gl + 1
    }
    if row.depth > 0 {
      let gx = rect.x + (row.depth - 1).to_double() * 12.0 + 5.0
      let mid_y = y + row_height * 0.5
      out.draw_line(
        gx,
        mid_y,
        rect.x + indent + 1.0,
        mid_y,
        1.0,
        lr,
        lg,
        lb,
        a=la * 0.35,
      )
    }
    let expanded = i + 1 < rows.length() && rows[i + 1].depth > row.depth
    let label_dx = if row.has_children { 14.0 } else { 2.0 }
    if row.has_children {
      out.draw_text(
        if expanded {
          "▾"
        } else {
          "▸"
        },
        rect.x + indent + 1.0,
        y + row_height - 5.0,
        11.0,
        lr,
        lg,
        lb,
        a=la,
      )
    }
    let max_label_chars = ((label_width - indent - label_dx - 4.0) / 6.0)
      .floor()
      .to_int()
      .max(0)
    let label = truncate_label(row.name, max_label_chars)
    if label.length() > 0 {
      out.draw_text(
        label,
        rect.x + indent + label_dx,
        y + row_height - 5.0,
        11.0,
        lr,
        lg,
        lb,
        a=la,
      )
    }
    // Bars are clipped to the shown window.
    let raw_x = bar_x0 + (row.start_ms - t0) / span * bar_w_total
    let raw_w = (row.duration_ms / span * bar_w_total).max(1.0)
    let bx = raw_x.max(bar_x0)
    let bw = (raw_x + raw_w).min(bar_x1) - bx
    let visible = bw > 0.0
    let col = pal[hash_str(row.service) % pal.length()]
    let alpha = col.a().to_double() /
      255.0 *
      (if fade_non_critical && !row.on_critical_path { 0.45 } else { 1.0 })
    let by = y + row_height * 0.28
    let bh = (row_height * 0.44).max(1.0)
    let (fr, fg, fb) = (
      col.r().to_double() / 255.0,
      col.g().to_double() / 255.0,
      col.b().to_double() / 255.0,
    )
    if !visible {
      ()
    } else if segmented && bw >= 10.0 {
      // Faint track + segment blocks (gaps read as waiting/self time).
      out.fill_rect(bx, by, bw, bh, 1.0, 1.0, 1.0, a=0.07)
      let mut sx = bx
      while sx < bx + bw {
        let sw = (bx + bw - sx).min(3.5)
        out.fill_rect(sx, by, sw, bh, fr, fg, fb, a=alpha)
        sx = sx + 5.0
      }
    } else {
      out.fill_round_rect(
        bx,
        by,
        bw,
        bh,
        (bh / 2.0).min(bw / 2.0).min(2.0),
        (bh / 2.0).min(bw / 2.0).min(2.0),
        fr,
        fg,
        fb,
        a=alpha,
      )
    }
    if right_gutter > 0.0 {
      let dur_text = format_value(row.duration_ms, unit="ms")
      let (dr2, dg2, db2, da2) = if row.is_error {
        (er, eg, eb, ea)
      } else {
        (lr, lg, lb, la * 0.85)
      }
      out.draw_text(
        dur_text,
        rect.x + rect.w - 4.0 - dur_text.length().to_double() * 6.0,
        y + row_height - 5.0,
        11.0,
        dr2,
        dg2,
        db2,
        a=da2,
      )
    }
    if visible && row.is_error && bw >= 2.0 && raw_x + raw_w <= bar_x1 {
      // Red edge at the bar's right end.
      out.draw_line(
        bx + bw - 1.0,
        by,
        bx + bw - 1.0,
        by + bh,
        2.0,
        er,
        eg,
        eb,
        a=ea,
      )
    }
    for ev in row.events {
      let ex = bar_x0 + (row.start_ms + ev.offset_ms - t0) / span * bar_w_total
      if ex < bar_x0 || ex > bar_x1 {
        continue
      }
      let ey = y + row_height * 0.5
      let s = 3.0
      let (dr, dg, db, da) = if ev.is_error {
        (er, eg, eb, ea)
      } else {
        (lr, lg, lb, la)
      }
      out.draw_line(ex, ey - s, ex + s, ey, 1.0, dr, dg, db, a=da)
      out.draw_line(ex + s, ey, ex, ey + s, 1.0, dr, dg, db, a=da)
      out.draw_line(ex, ey + s, ex - s, ey, 1.0, dr, dg, db, a=da)
      out.draw_line(ex - s, ey, ex, ey - s, 1.0, dr, dg, db, a=da)
    }
    i = i + 1
  }
  out.restore()
  out
}

///|
/// One trace row for trace-list views (grouped by `trace_id`).
#derive(Eq, Debug)
pub(all) struct TraceSummary {
  trace_id : String
  root_name : String
  root_service : String
  services : Array[String]
  span_count : Int32
  duration_ms : Double
  start_ms : Double
  is_error : Bool
}

///|
/// Group spans by trace and summarize each trace (first-seen order).
/// Root = the span with no present parent (first such, else first span).
pub fn summarize_traces(spans : Array[Span]) -> Array[TraceSummary] {
  let order : Array[String] = []
  let groups : Map[String, Array[Int32]] = Map([])
  let mut i = 0
  while i < spans.length() {
    let tid = spans[i].trace_id
    match groups.get(tid) {
      Some(g) => g.push(i)
      None => {
        let g : Array[Int32] = [i]
        groups.set(tid, g)
        order.push(tid)
      }
    }
    i = i + 1
  }
  let out : Array[TraceSummary] = []
  for tid in order {
    let idxs = groups.get(tid).unwrap()
    let services : Array[String] = []
    let mut is_error = false
    let mut start_ms = spans[idxs[0]].start_ms
    let mut end_ms = spans[idxs[0]].start_ms +
      spans[idxs[0]].duration_ms.max(0.0)
    for ix in idxs {
      let sp = spans[ix]
      if !services.contains(sp.service) {
        services.push(sp.service)
      }
      if sp.is_error {
        is_error = true
      }
      if sp.start_ms < start_ms {
        start_ms = sp.start_ms
      }
      let e = sp.start_ms + sp.duration_ms.max(0.0)
      if e > end_ms {
        end_ms = e
      }
    }
    // Root: span whose parent is absent from this trace (prefer parent_id
    // empty/None, else first span).
    let mut root_idx = idxs[0]
    for ix in idxs {
      let mut parent_present = false
      match spans[ix].parent_id {
        Some(pid) =>
          for jx in idxs {
            if spans[jx].span_id == pid {
              parent_present = true
            }
          }
        None => ()
      }
      if !parent_present {
        root_idx = ix
        break
      }
    }
    out.push({
      trace_id: tid,
      root_name: spans[root_idx].name,
      root_service: spans[root_idx].service,
      services,
      span_count: idxs.length(),
      duration_ms: (end_ms - start_ms).max(0.0),
      start_ms,
      is_error,
    })
  }
  out
}
