///|
test "extent_range sees values appended one by one (live tail)" {
  let st = @o11y.TimeSeriesStore::new(series=1)
  let n = 3000
  for i in 0..<n {
    let v = if i >= 2500 && i < 2600 {
      700.0
    } else {
      100.0 + (i % 7).to_double()
    }
    st.append(i.to_double() * 100.0, [v])
  }
  for (a, b) in [(0, n), (2000, 2900), (2450, 2999), (1000, 2700)] {
    let (_, hi) = st.extent_range(
      0,
      a.to_double() * 100.0,
      b.to_double() * 100.0,
    )
    assert_eq(hi, 700.0)
  }
}

///|
test "range_minmax matches a brute-force scan across pyramid levels" {
  // xorshift data with NaN holes; ranges of every size class.
  let n = 40000
  let xs : Array[Double] = []
  let ys : Array[Double] = []
  let mut seed = 0x2545F491
  for i in 0..<n {
    seed = seed ^ (seed << 13)
    seed = seed ^ (seed >> 17)
    seed = seed ^ (seed << 5)
    xs.push(i.to_double())
    ys.push(if seed % 97 == 0 { 0.0 / 0.0 } else { (seed % 10007).to_double() })
  }
  let st = @o11y.TimeSeriesStore::new(series=1)
  st.set_data(xs, [ys])
  let mut q = 7
  for _ in 0..<400 {
    q = (q * 1103515245 + 12345) & 0x7fffffff
    let a = q % n
    q = (q * 1103515245 + 12345) & 0x7fffffff
    let len = match q % 4 {
      0 => q % 9
      1 => q % 600
      2 => q % 9000
      _ => n
    }
    let b = (a + len).min(n)
    let mut mn = 1.0 / 0.0
    let mut mx = -1.0 / 0.0
    for i in a..<b {
      let v = ys[i]
      if !v.is_nan() {
        if v < mn {
          mn = v
        }
        if v > mx {
          mx = v
        }
      }
    }
    let (gmn, gmx, gmni, gmxi) = st.range_minmax(0, a, b)
    assert_eq(gmn, mn)
    assert_eq(gmx, mx)
    if gmni >= 0 {
      assert_true(gmni >= a && gmni < b && ys[gmni] == mn)
      assert_true(gmxi >= a && gmxi < b && ys[gmxi] == mx)
    } else {
      assert_true(b == a || mn.is_inf())
    }
  }
}

///|
test "max_points trim keeps an exact window while compacting lazily" {
  let cap = 3000
  let st = @o11y.TimeSeriesStore::new(series=1, max_points=cap)
  let all_v : Array[Double] = []
  let mut seed = 99
  for i in 0..<20000 {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff
    let v = (seed % 1000).to_double()
    all_v.push(v)
    st.append(i.to_double() * 10.0, [v])
    if i % 997 == 0 || i == 19999 {
      let n = i + 1
      let live = n.min(cap)
      let first = n - live
      assert_eq(st.length(), live)
      assert_eq(st.x(0), first.to_double() * 10.0)
      assert_eq(st.y(0, live - 1), v)
      assert_eq(st.lower_bound(first.to_double() * 10.0), 0)
      if live > 10 {
        assert_eq(st.nearest((first + 5).to_double() * 10.0 + 1.0), 5)
      }
      // Extent over the newest half against a scan.
      let a = first + live / 2
      let mut mx = -1.0
      for k in a..<n {
        if all_v[k] > mx {
          mx = all_v[k]
        }
      }
      let (_, hi) = st.extent_range(
        0,
        a.to_double() * 10.0,
        (n - 1).to_double() * 10.0,
      )
      assert_eq(hi, mx)
      let (_, gmx, _, gmxi) = st.range_minmax(0, a - first, live)
      assert_eq(gmx, mx)
      assert_eq(st.y(0, gmxi), mx)
    }
  }
}
