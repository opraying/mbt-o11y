///|
/// Log store + volume histogram engine/renderer.
///
/// Store, filter/count queries, and the stacked volume
/// histogram plot layer. The virtualized line list stays a ViewNode list
/// concern (see `UiKitBehaviors` virtual list); this module owns data.

///|
#derive(Eq, Debug)
pub(all) enum LogLevel {
  Debug
  Info
  Warn
  Error
}

///|
pub fn LogLevel::from_str(s : String) -> LogLevel {
  let t = s.trim().to_lower()
  if t.contains("err") || t.contains("fatal") || t.contains("critical") {
    Error
  } else if t.contains("warn") {
    Warn
  } else if t.contains("debug") || t.contains("trace") {
    Debug
  } else {
    Info
  }
}

///|
pub fn LogLevel::label(self : LogLevel) -> String {
  match self {
    Debug => "debug"
    Info => "info"
    Warn => "warn"
    Error => "error"
  }
}

///|
pub fn LogLevel::color(self : LogLevel) -> @color.Color {
  match self {
    Debug => @color.Color::from_rgb_hex(0x8B93A7U)
    Info => @color.Color::from_rgb_hex(0x3B82F6U)
    Warn => @color.Color::from_rgb_hex(0xF59E0BU)
    Error => @color.Color::from_rgb_hex(0xEF4444U)
  }
}

///|
#derive(Eq, Debug)
pub(all) struct LogEntry {
  time_ms : Double
  level : LogLevel
  message : String
  service : String
  trace_id : String
}

///|
#derive(Eq, Debug)
pub(all) struct LogFilter {
  levels : Array[LogLevel]
  text : String
  from_ms : Double?
  to_ms : Double?
}

///|
pub fn LogFilter::all() -> LogFilter {
  { levels: [], text: "", from_ms: None, to_ms: None, }
}

///|
pub struct LogStore {
  priv mut entries : Array[LogEntry]
  priv max_entries : Int32
}

///|
pub fn LogStore::new(max_entries~ : Int32 = 50000) -> LogStore {
  { entries: [], max_entries: if max_entries < 16 { 16 } else { max_entries }, }
}

///|
pub fn LogStore::length(self : LogStore) -> Int32 {
  self.entries.length()
}

///|
fn log_sort_entries(entries : Array[LogEntry]) -> Unit {
  // Insertion sort by time; appends usually arrive near-sorted, set_data
  // pays O(n * avg displacement) which is fine for log ingest sizes.
  let mut i = 1
  while i < entries.length() {
    let mut j = i
    while j > 0 && entries[j - 1].time_ms > entries[j].time_ms {
      let tmp = entries[j - 1]
      entries[j - 1] = entries[j]
      entries[j] = tmp
      j = j - 1
    }
    i = i + 1
  }
}

///|
/// Replace all entries (sorted by time, trimmed to `max_entries` newest).
pub fn LogStore::set_entries(
  self : LogStore,
  entries : Array[LogEntry],
) -> Unit {
  let copy : Array[LogEntry] = []
  for e in entries {
    copy.push(e)
  }
  log_sort_entries(copy)
  if copy.length() > self.max_entries {
    let skip = copy.length() - self.max_entries
    let trimmed : Array[LogEntry] = []
    let mut i = skip
    while i < copy.length() {
      trimmed.push(copy[i])
      i = i + 1
    }
    self.entries = trimmed
  } else {
    self.entries = copy
  }
}

///|
/// Append one entry; drops the oldest batch when over capacity.
pub fn LogStore::append(self : LogStore, entry : LogEntry) -> Unit {
  self.entries.push(entry)
  if self.entries.length() > self.max_entries {
    // Batched drop of the oldest half beyond capacity.
    let drop = (self.entries.length() - self.max_entries).max(1)
    let kept : Array[LogEntry] = []
    let mut i = drop
    while i < self.entries.length() {
      kept.push(self.entries[i])
      i = i + 1
    }
    self.entries = kept
  }
}

///|
pub fn LogStore::clear(self : LogStore) -> Unit {
  self.entries = []
}

///|
fn log_matches(e : LogEntry, f : LogFilter) -> Bool {
  if f.levels.length() > 0 {
    let mut ok = false
    for lv in f.levels {
      if lv == e.level {
        ok = true
      }
    }
    if !ok {
      return false
    }
  }
  match f.from_ms {
    Some(t) if e.time_ms < t => return false
    _ => ()
  }
  match f.to_ms {
    Some(t) if e.time_ms > t => return false
    _ => ()
  }
  if !f.text.is_empty() {
    let needle = f.text.to_lower()
    if !e.message.to_lower().contains(needle) &&
      !e.service.to_lower().contains(needle) {
      return false
    }
  }
  true
}

///|
/// Entries matching `filter`, in time order.
pub fn LogStore::query(self : LogStore, filter : LogFilter) -> Array[LogEntry] {
  let out : Array[LogEntry] = []
  for e in self.entries {
    if log_matches(e, filter) {
      out.push(e)
    }
  }
  out
}

///|
/// Per-level counts over `filter` (level selection in the filter ignored).
pub fn LogStore::level_counts(
  self : LogStore,
  filter : LogFilter,
) -> Array[(LogLevel, Int32)] {
  let mut debug = 0
  let mut info = 0
  let mut warn = 0
  let mut error = 0
  for e in self.entries {
    if log_matches(e, { ..filter, levels: [], }) {
      match e.level {
        Debug => debug = debug + 1
        Info => info = info + 1
        Warn => warn = warn + 1
        Error => error = error + 1
      }
    }
  }
  [(Debug, debug), (Info, info), (Warn, warn), (Error, error)]
}

///|
#derive(Eq, Debug)
pub(all) struct LogBucket {
  start_ms : Double
  debug : Int32
  info : Int32
  warn : Int32
  error : Int32
}

///|
pub fn LogBucket::total(self : LogBucket) -> Int32 {
  self.debug + self.info + self.warn + self.error
}

///|
/// Stacked histogram buckets over `[t0, t1]` with `bucket_count` buckets.
/// Buckets are built from filtered entries; empty ranges yield zeroes.
pub fn LogStore::histogram(
  self : LogStore,
  t0 : Double,
  t1 : Double,
  bucket_count~ : Int32 = 48,
  filter~ : LogFilter = LogFilter::all(),
) -> Array[LogBucket] {
  let nb = bucket_count.max(1)
  let buckets : Array[LogBucket] = []
  let span = (t1 - t0).max(1.0)
  let mut i = 0
  while i < nb {
    buckets.push({
      start_ms: t0 + span * i.to_double() / nb.to_double(),
      debug: 0,
      info: 0,
      warn: 0,
      error: 0,
    })
    i = i + 1
  }
  for e in self.entries {
    if e.time_ms < t0 || e.time_ms > t1 {
      continue
    }
    if !log_matches(e, filter) {
      continue
    }
    let idx = ((e.time_ms - t0) / span * nb.to_double())
      .floor()
      .to_int()
      .max(0)
      .min(nb - 1)
    let b = buckets[idx]
    buckets[idx] = match e.level {
      Debug => { ..b, debug: b.debug + 1, }
      Info => { ..b, info: b.info + 1, }
      Warn => { ..b, warn: b.warn + 1, }
      Error => { ..b, error: b.error + 1, }
    }
  }
  buckets
}

///|
/// Render the stacked log-volume histogram into `rect`.
/// Segment order bottom→top: debug, info, warn, error.
pub fn render_log_volume(
  store : LogStore,
  rect : @charts.PlotRect,
  t0 : Double,
  t1 : Double,
  bucket_count~ : Int32 = 48,
  filter~ : LogFilter = LogFilter::all(),
  bg~ : @color.Color = @color.Color::rgba(r=24, g=24, b=27, a=255),
) -> @UiCanvas.DrawBatchBuilder {
  let out = @UiCanvas.DrawBatchBuilder::new()
  let (br, bgc, bb, ba) = (
    bg.r().to_double() / 255.0,
    bg.g().to_double() / 255.0,
    bg.b().to_double() / 255.0,
    bg.a().to_double() / 255.0,
  )
  if ba > 0.0 {
    out.fill_rect(rect.x, rect.y, rect.w, rect.h, br, bgc, bb, a=ba)
  }
  let lum = 0.299 * br + 0.587 * bgc + 0.114 * bb
  let (lr3, lg3, lb3) = if lum > 0.6 {
    (0.15, 0.15, 0.18)
  } else {
    (1.0, 1.0, 1.0)
  }
  let buckets = store.histogram(t0, t1, bucket_count~, filter~)
  let mut max_total = 1
  for b in buckets {
    if b.total() > max_total {
      max_total = b.total()
    }
  }
  let nb = buckets.length().max(1)
  let slot_w = rect.w / nb.to_double()
  let bar_w = (slot_w - 1.0).max(1.0)
  let levels : Array[LogLevel] = [Debug, Info, Warn, Error]
  let mut i = 0
  while i < buckets.length() {
    let b = buckets[i]
    let counts : Array[Int32] = [b.debug, b.info, b.warn, b.error]
    let x = rect.x + i.to_double() * slot_w
    let mut y_bottom = rect.y + rect.h
    let mut li = 0
    while li < levels.length() {
      let c = counts[li]
      if c > 0 {
        let h = c.to_double() / max_total.to_double() * rect.h
        let col = levels[li].color()
        out.fill_rect(
          x,
          y_bottom - h,
          bar_w,
          h,
          col.r().to_double() / 255.0,
          col.g().to_double() / 255.0,
          col.b().to_double() / 255.0,
          a=1.0,
        )
        y_bottom = y_bottom - h
      }
      li = li + 1
    }
    i = i + 1
  }
  // Baseline + max-count and time labels.
  out.draw_line(
    rect.x,
    rect.y + rect.h,
    rect.x + rect.w,
    rect.y + rect.h,
    1.0,
    lr3,
    lg3,
    lb3,
    a=0.35,
  )
  out.draw_text(
    "\{max_total}",
    rect.x + 4.0,
    rect.y + 11.0,
    10.0,
    lr3,
    lg3,
    lb3,
    a=0.9,
  )
  out.draw_text(
    @charts.format_time_clock(t0),
    rect.x + 4.0,
    rect.y + rect.h + 12.0,
    10.0,
    lr3,
    lg3,
    lb3,
    a=0.9,
  )
  let t1_label = @charts.format_time_clock(t1)
  out.draw_text(
    t1_label,
    rect.x + rect.w - 4.0 - t1_label.length().to_double() * 6.0,
    rect.y + rect.h + 12.0,
    10.0,
    lr3,
    lg3,
    lb3,
    a=0.9,
  )
  out
}

///|
/// Newest `count` entries, newest first (log-list default order).
pub fn LogStore::recent(
  self : LogStore,
  count~ : Int32 = 50,
) -> Array[LogEntry] {
  let out : Array[LogEntry] = []
  let n = self.entries.length()
  let take = count.max(0).min(n)
  let mut i = 0
  while i < take {
    out.push(self.entries[n - 1 - i])
    i = i + 1
  }
  out
}

///|
/// Windowed slice `[first_row, first_row+row_count)` of `entries`
/// (caller supplies the ordering, typically `recent` or `query`).
pub fn log_window(
  entries : Array[LogEntry],
  first_row~ : Int32 = 0,
  row_count~ : Int32 = 20,
) -> Array[LogEntry] {
  let out : Array[LogEntry] = []
  let start = first_row.max(0).min(entries.length())
  let end = (start + row_count.max(0)).min(entries.length())
  let mut i = start
  while i < end {
    out.push(entries[i])
    i = i + 1
  }
  out
}
