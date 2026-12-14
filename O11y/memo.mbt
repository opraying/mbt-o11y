///|
/// Memo for one encoded draw batch, rebuilt only when its key changes.
/// Charts keep their expensive layers (series, cells, bars) in a memo and
/// redraw only a small overlay on hover, so an unchanged `batch` prop
/// reaches the host and nothing is re-rasterized.
pub struct BatchMemo[K] {
  priv mut key : K?
  priv mut bytes : Bytes
  priv mut builds : Int32
}

///|
pub fn[K] BatchMemo::new() -> BatchMemo[K] {
  { key: None, bytes: b"", builds: 0, }
}

///|
/// The batch for `key`: the memoized bytes when `key` equals the last
/// one, else `build()` (remembered for next time).
pub fn[K : Eq] BatchMemo::get(
  self : BatchMemo[K],
  key : K,
  build : () -> Bytes,
) -> Bytes {
  match self.key {
    Some(k) if k == key => self.bytes
    _ => {
      self.bytes = build()
      self.key = Some(key)
      self.builds = self.builds + 1
      self.bytes
    }
  }
}

///|
/// Drop the memoized batch; the next `get` rebuilds.
pub fn[K] BatchMemo::invalidate(self : BatchMemo[K]) -> Unit {
  self.key = None
}

///|
/// How many times the batch was built (tests, perf counters).
pub fn[K] BatchMemo::builds(self : BatchMemo[K]) -> Int32 {
  self.builds
}
