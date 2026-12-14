///|
/// Flame graph engine + renderer: folded-stack profiles, prefix-tree
/// layout, search highlighting, top-functions aggregation.
///
/// Frames narrower than a pixel are never laid out by the renderer, search
/// greys non-matching frames, and module coloring follows the top-level
/// stack segment.

///|
#derive(Eq, Debug)
pub(all) struct ProfileNode {
  name : String
  // Total samples in this subtree, including self.
  mut value : Double
  children : Array[ProfileNode]
}

///|
pub fn ProfileNode::make(name : String) -> ProfileNode {
  { name, value: 0.0, children: [], }
}

///|
pub fn ProfileNode::self_value(self : ProfileNode) -> Double {
  let child_sum = self.children.fold(fn(acc, c) { acc + c.value }, init=0.0)
  (self.value - child_sum).max(0.0)
}

///|
fn profile_insert(
  node : ProfileNode,
  stack : Array[String],
  depth : Int32,
  delta : Double,
) -> Unit {
  node.value = node.value + delta
  if depth >= stack.length() {
    return
  }
  let name = stack[depth]
  let mut found : ProfileNode? = None
  for c in node.children {
    if c.name == name {
      found = Some(c)
      break
    }
  }
  let child = match found {
    Some(c) => c
    None => {
      let fresh = ProfileNode::make(name)
      node.children.push(fresh)
      fresh
    }
  }
  profile_insert(child, stack, depth + 1, delta)
}

///|
fn parse_count(raw : String) -> Double {
  let mut sign = 1.0
  let mut result = 0.0
  let mut frac_div = 0.0
  let mut exp = 0
  let mut in_exp = false
  let mut exp_sign = 1
  let mut exp_val = 0
  let mut seen_digit = false
  for c in raw {
    if c == '-' && !seen_digit {
      sign = -1.0
    } else if c == '+' && !seen_digit {
      ()
    } else if c == 'e' || c == 'E' {
      in_exp = true
    } else if in_exp {
      if c == '-' {
        exp_sign = -1
      } else if c >= '0' && c <= '9' {
        exp_val = exp_val * 10 + (c.to_int() - '0'.to_int())
        seen_digit = true
      }
    } else if c == '.' {
      frac_div = 10.0
    } else if c >= '0' && c <= '9' {
      seen_digit = true
      let d = (c.to_int() - '0'.to_int()).to_double()
      if frac_div > 0.0 {
        result = result + d / frac_div
        frac_div = frac_div * 10.0
      } else {
        result = result * 10.0 + d
      }
    }
  }
  if !seen_digit {
    return 0.0
  }
  exp = exp_sign * exp_val
  let mut scaled = result
  while exp > 0 {
    scaled = scaled * 10.0
    exp = exp - 1
  }
  while exp < 0 {
    scaled = scaled / 10.0
    exp = exp + 1
  }
  sign * scaled
}

///|
/// Parse flamegraph.pl folded text: `frame;frame;frame count` per line.
pub fn profile_from_folded(text : String) -> ProfileNode {
  let root = ProfileNode::make("all")
  for line in text.split("\n") {
    let trimmed = line.trim()
    if trimmed.is_empty() {
      continue
    }
    // Last whitespace separates the count.
    let mut last_space = -1
    let mut idx = 0
    for ch in trimmed {
      if ch == ' ' || ch == '\t' {
        last_space = idx
      }
      idx = idx + 1
    }
    if last_space <= 0 {
      continue
    }
    let count_sb = StringBuilder()
    let stack_sb = StringBuilder()
    let mut ci = 0
    for ch in trimmed {
      if ci > last_space {
        count_sb.write_char(ch)
      } else if ci < last_space {
        stack_sb.write_char(ch)
      }
      ci = ci + 1
    }
    let count = parse_count(count_sb.to_string().trim().to_owned())
    if count <= 0.0 {
      continue
    }
    let stack_str = stack_sb.to_string()
    let stack : Array[String] = []
    for seg in stack_str.split(";") {
      let s = seg.trim()
      if !s.is_empty() {
        stack.push(s.to_owned())
      }
    }
    if stack.length() == 0 {
      continue
    }
    profile_insert(root, stack, 0, count)
  }
  root
}

///|
/// Build a profile from explicit stacks: `(frames root→leaf, samples)`.
pub fn profile_from_stacks(
  stacks : Array[(Array[String], Double)],
) -> ProfileNode {
  let root = ProfileNode::make("all")
  for (stack, count) in stacks {
    if stack.length() > 0 && count > 0.0 {
      profile_insert(root, stack, 0, count)
    }
  }
  root
}

///|
/// Sort children by descending value (stable enough for layout).
pub fn sort_profile(node : ProfileNode) -> Unit {
  // Insertion sort: child lists are typically small.
  let mut i = 1
  while i < node.children.length() {
    let mut j = i
    while j > 0 && node.children[j - 1].value < node.children[j].value {
      let tmp = node.children[j - 1]
      node.children[j - 1] = node.children[j]
      node.children[j] = tmp
      j = j - 1
    }
    i = i + 1
  }
  for c in node.children {
    sort_profile(c)
  }
}

///|
#derive(Eq, Debug)
pub(all) struct FlameFrame {
  name : String
  module_name : String
  depth : Int32
  x : Double
  w : Double
  y : Double
  h : Double
  value : Double
  self_value : Double
}

///|
fn flame_layout_walk(
  node : ProfileNode,
  depth : Int32,
  x : Double,
  w : Double,
  row_h : Double,
  top_y : Double,
  mod_label : String,
  out : Array[FlameFrame],
  direction_up : Bool,
) -> Unit {
  let y = if direction_up {
    top_y - depth.to_double() * row_h
  } else {
    top_y + depth.to_double() * row_h
  }
  let mod_name = if depth <= 1 { node.name } else { mod_label }
  out.push({
    name: node.name,
    module_name: mod_name,
    depth,
    x,
    w,
    y,
    h: row_h - 1.0,
    value: node.value,
    self_value: node.self_value(),
  })
  if node.value <= 0.0 {
    return
  }
  let mut cx = x
  for c in node.children {
    let cw = w * (c.value / node.value)
    if cw >= 1.0 {
      flame_layout_walk(
        c,
        depth + 1,
        cx,
        cw,
        row_h,
        top_y,
        mod_name,
        out,
        direction_up,
      )
    }
    cx = cx + cw
  }
}

///|
/// Lay out `root` into frames across `width` px. Frames under 1px wide are
/// omitted (large-profile guard).
pub fn flame_layout(
  root : ProfileNode,
  width : Double,
  rect_y~ : Double = 0.0,
  row_h~ : Double = 16.0,
  direction_up~ : Bool = false,
) -> Array[FlameFrame] {
  let out : Array[FlameFrame] = []
  if root.value > 0.0 && width > 0.0 {
    flame_layout_walk(
      root,
      0,
      0.0,
      width,
      row_h,
      if direction_up {
        rect_y + row_h
      } else {
        rect_y
      },
      root.name,
      out,
      direction_up,
    )
  }
  out
}

///|
/// Depth (max stack height) of the profile.
pub fn profile_depth(node : ProfileNode) -> Int32 {
  let mut best = 0
  for c in node.children {
    let d = profile_depth(c)
    if d > best {
      best = d
    }
  }
  best + 1
}

///|
fn hash_name(s : String) -> Int32 {
  let mut h = 5381
  for c in s {
    h = ((h * 33) ^ c.to_int()) & 0x7fffffff
  }
  h
}

///|
/// Per-function totals; recursion counted once per root-to-leaf path per
/// function (a frame already counted on the current path is skipped).
pub fn top_functions(
  root : ProfileNode,
  limit~ : Int32 = 20,
) -> Array[(String, Double, Double)] {
  // name -> (self_sum, total_sum)
  let self_map : Map[String, Double] = Map([])
  let total_map : Map[String, Double] = Map([])
  fn walk_top(
    node : ProfileNode,
    seen : Array[String],
    self_map : Map[String, Double],
    total_map : Map[String, Double],
  ) -> Unit {
    let already = seen.contains(node.name)
    if !already {
      let sv = self_map.get(node.name).unwrap_or(0.0) + node.self_value()
      self_map.set(node.name, sv)
      let tv = total_map.get(node.name).unwrap_or(0.0) + node.value
      // Total counts the outermost occurrence only; nested same-name
      // frames are already inside it.
      total_map.set(node.name, tv)
    }
    let next_seen = if already {
      seen
    } else {
      let cp : Array[String] = []
      for sname in seen {
        cp.push(sname)
      }
      cp.push(node.name)
      cp
    }
    for c in node.children {
      walk_top(c, next_seen, self_map, total_map)
    }
  }
  walk_top(root, [], self_map, total_map)
  let mut rows : Array[(String, Double, Double)] = []
  for (name, _) in total_map {
    rows.push(
      (
        name,
        self_map.get(name).unwrap_or(0.0),
        total_map.get(name).unwrap_or(0.0),
      ),
    )
  }
  // Sort by self descending (insertion sort; function counts are modest).
  let mut i = 1
  while i < rows.length() {
    let mut j = i
    while j > 0 && rows[j - 1].1 < rows[j].1 {
      let tmp = rows[j - 1]
      rows[j - 1] = rows[j]
      rows[j] = tmp
      j = j - 1
    }
    i = i + 1
  }
  if limit > 0 && rows.length() > limit {
    let trimmed : Array[(String, Double, Double)] = []
    let mut k = 0
    while k < limit {
      trimmed.push(rows[k])
      k = k + 1
    }
    rows = trimmed
  }
  rows
}

///|
/// Total samples under frames whose name contains `query`.
pub fn matched_value(root : ProfileNode, query : String) -> Double {
  if query.is_empty() {
    return root.value
  }
  fn walk(node : ProfileNode, query : String, inside_match : Bool) -> Double {
    let m = inside_match || node.name.contains(query)
    if node.children.length() == 0 {
      return if m { node.value } else { 0.0 }
    }
    if m && inside_match {
      return node.value
    }
    let mut sum = 0.0
    for c in node.children {
      sum = sum + walk(c, query, m)
    }
    sum
  }
  // Root ("all") never matches a real query meaningfully; start below it.
  let mut sum = 0.0
  let root_matches = root.name.contains(query)
  for c in root.children {
    sum = sum + walk(c, query, root_matches)
  }
  sum
}

///|
/// Render laid-out frames. `highlight` (substring) dims non-matching
/// frames to 25% alpha; empty highlight shows everything at full alpha.
pub fn render_flame(
  frames : Array[FlameFrame],
  rect : @chart.PlotRect,
  palette~ : Array[@color.Color] = [],
  highlight~ : String = "",
  text_color~ : @color.Color = @color.Color::rgba(r=255, g=255, b=255, a=255),
) -> @UiCanvas.DrawBatchBuilder {
  let out = @UiCanvas.DrawBatchBuilder::new()
  let pal = if palette.length() == 0 { flame_palette() } else { palette }
  let (tr, tg, tb, ta) = (
    text_color.r().to_double() / 255.0,
    text_color.g().to_double() / 255.0,
    text_color.b().to_double() / 255.0,
    text_color.a().to_double() / 255.0,
  )
  for f in frames {
    if f.w < 1.0 {
      continue
    }
    let matched = highlight.is_empty() || f.name.contains(highlight)
    let col = pal[hash_name(f.module_name) % pal.length()]
    let alpha = col.a().to_double() / 255.0 * (if matched { 1.0 } else { 0.22 })
    // 1 px gutter between neighbours; rounded once there is room.
    let fw = if f.w > 3.0 { f.w - 1.0 } else { f.w.max(1.0) }
    let radius = if fw > 6.0 { 2.0 } else { 0.0 }
    out.fill_round_rect(
      rect.x + f.x,
      rect.y + f.y,
      fw,
      f.h,
      radius,
      radius,
      col.r().to_double() / 255.0,
      col.g().to_double() / 255.0,
      col.b().to_double() / 255.0,
      a=alpha,
    )
    // Label when at least a few characters fit (6px per char at 11px),
    // truncated with an ellipsis when the whole name does not.
    let label = flame_label(f.name, f.w)
    if !label.is_empty() {
      out.draw_text(
        label,
        rect.x + f.x + 2.0,
        rect.y + f.y + f.h - 3.0,
        11.0,
        tr,
        tg,
        tb,
        a=ta,
      )
    }
  }
  out
}

///|
pub fn flame_palette() -> Array[@color.Color] {
  [
    @color.Color::from_rgb_hex(0xE69F00U),
    @color.Color::from_rgb_hex(0x56B4E9U),
    @color.Color::from_rgb_hex(0x009E73U),
    @color.Color::from_rgb_hex(0xF0E442U),
    @color.Color::from_rgb_hex(0x0072B2U),
    @color.Color::from_rgb_hex(0xD55E00U),
    @color.Color::from_rgb_hex(0xCC79A7U),
    @color.Color::from_rgb_hex(0xE76F51U),
    @color.Color::from_rgb_hex(0x2A9D8FU),
    @color.Color::from_rgb_hex(0x8ECAE6U),
  ]
}

///|
/// The part of `name` that fits a frame `width` px wide at 11px text:
/// the whole name, a prefix ending in "…", or "" when under 4 chars fit.
pub fn flame_label(name : String, width : Double) -> String {
  let fit = ((width - 4.0) / 6.0).floor().to_int()
  let chars = name.to_array()
  if fit >= chars.length() {
    name
  } else if fit < 4 {
    ""
  } else {
    String::from_array(chars[0:fit - 1]) + "…"
  }
}
