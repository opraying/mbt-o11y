///|
/// Seeded randomness for the synthetic telemetry feeds: every feed draws
/// from its own `Rng`, so a seed always yields the same history (tests and
/// screenshots see identical data run to run).

///|
/// Small 32-bit mixing PRNG (one add, two multiplies, three shifts per draw).
pub struct Rng {
  priv mut state : UInt32
}

///|
pub fn Rng::new(seed : Int32) -> Rng {
  { state: seed.reinterpret_as_uint(), }
}

///|
/// Uniform draw in `[0, 1)`.
pub fn Rng::next(self : Rng) -> Double {
  self.state = self.state + 0x6d2b79f5U
  let mut t = self.state
  t = (t ^ (t >> 15)) * (t | 1U)
  t = t ^ (t + (t ^ (t >> 7)) * (t | 61U))
  (t ^ (t >> 14)).to_double() / 4294967296.0
}

///|
/// Uniform integer in `[0, n)`.
pub fn Rng::below(self : Rng, n : Int32) -> Int32 {
  if n <= 1 {
    return 0
  }
  (self.next() * n.to_double()).floor().to_int().min(n - 1)
}

///|
/// Sum of 12 uniforms: roughly normal, mean 0, standard deviation 1.
pub fn Rng::gauss(self : Rng) -> Double {
  let mut s = 0.0
  for _ in 0..<12 {
    s = s + self.next()
  }
  s - 6.0
}

///|
/// `n` lowercase hex digits.
pub fn Rng::hex(self : Rng, n : Int32) -> String {
  let digits = "0123456789abcdef"
  let sb = StringBuilder()
  for _ in 0..<n {
    sb.write_char(digits[self.below(16)].to_int().unsafe_to_char())
  }
  sb.to_string()
}

///|
pub fn[T] Rng::pick(self : Rng, xs : Array[T]) -> T {
  xs[self.below(xs.length())]
}

///|
/// `v` with exactly `decimals` fraction digits ("12.50", "3.00", "7").
pub fn fixed(v : Double, decimals : Int32) -> String {
  if v.is_nan() {
    return "—"
  }
  let neg = v < 0.0
  let mut scale = 1.0
  for _ in 0..<decimals {
    scale = scale * 10.0
  }
  let scaled = (v.abs() * scale).round()
  let int_part = (scaled / scale).floor()
  let frac = (scaled - int_part * scale).round().to_int64()
  let head = (if neg && scaled > 0.0 { "-" } else { "" }) +
    int_part.to_int64().to_string()
  if decimals <= 0 {
    return head
  }
  let mut digits = frac.to_string()
  while digits.length() < decimals {
    digits = "0" + digits
  }
  head + "." + digits
}

///|
/// Integer with thousands separators ("1,234,567").
pub fn grouped(n : Int32) -> String {
  let s = n.abs().to_string()
  let sb = StringBuilder()
  let len = s.length()
  for i, c in s {
    if i > 0 && (len - i) % 3 == 0 {
      sb.write_char(',')
    }
    sb.write_char(c)
  }
  (if n < 0 { "-" } else { "" }) + sb.to_string()
}
