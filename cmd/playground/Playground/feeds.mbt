///|
/// Synthetic telemetry for one checkout service: live metrics (rate, errors,
/// latency percentiles, per-host CPU), per-request latencies for the
/// heatmap, log lines with the traces they link to, a CPU profile as folded
/// stacks, and a large random walk. All seeded and pure: callers pass the
/// clock, so the same times always give the same data.

///|
pub(all) struct MetricSample {
  rate : Double
  errors : Double
  p50 : Double
  p95 : Double
  p99 : Double
  cpu : Array[Double]
}

///|
/// Live service metrics: one sample per `next(t)`. `incidents` are
/// `[start, end)` windows when latency, errors and CPU rise; after the last
/// one, incidents arrive at random now and then.
pub struct ServiceMetrics {
  priv rng : Rng
  priv incidents : Array[(Double, Double)]
  priv planned : Double
  priv mut rate : Double
  priv cpu : Array[Double]
  priv mut incident : Int32
  priv noise : Array[Double]
  priv mut hot : Double
}

///|
pub fn ServiceMetrics::new(
  seed~ : Int32 = 7,
  incidents~ : Array[(Double, Double)] = [],
) -> ServiceMetrics {
  let mut planned = -1.0e300
  for inc in incidents {
    planned = planned.max(inc.1)
  }
  {
    rng: Rng::new(seed),
    incidents,
    planned,
    rate: 1200.0,
    cpu: [35.0, 42.0, 28.0, 55.0],
    incident: 0,
    noise: [0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
    hot: 0.0,
  }
}

///|
/// Each sample is a rollup, so noise is smoothed: an AR(1) process per
/// signal rather than fresh noise every sample.
fn ServiceMetrics::smooth(self : ServiceMetrics, i : Int32) -> Double {
  let a = 0.92
  self.noise[i] = self.noise[i] * a + self.rng.gauss() * (1.0 - a * a).sqrt()
  self.noise[i]
}

///|
fn in_windows(t : Double, windows : Array[(Double, Double)]) -> Bool {
  for w in windows {
    if t >= w.0 && t < w.1 {
      return true
    }
  }
  false
}

///|
pub fn ServiceMetrics::next(self : ServiceMetrics, t : Double) -> MetricSample {
  let minute = t / 60000.0 % 60.0
  self.rate = self.rate +
    (1200.0 + @math.sin(minute / 9.5) * 300.0 - self.rate) * 0.02 +
    self.smooth(0) * 9.0
  if t > self.planned && self.incident <= 0 && self.rng.next() < 0.0004 {
    self.incident = 80 + (self.rng.next() * 120.0).floor().to_int()
  }
  if self.incident > 0 {
    self.incident = self.incident - 1
  }
  let on = self.incident > 0 || in_windows(t, self.incidents)
  // Incidents ramp in and out over a couple of seconds.
  self.hot = self.hot + ((if on { 1.0 } else { 0.0 }) - self.hot) * 0.08
  let errors = (self.rate *
  (0.004 + self.hot * 0.05) *
  (1.0 + self.smooth(1) * 0.25)).max(0.0)
  let p50 = 42.0 + self.smooth(2) * 2.5 + self.hot * 30.0
  let p95 = p50 * 2.5 + self.smooth(3) * 6.0 + self.hot * 120.0
  let p99 = p95 * 1.75 + self.smooth(4) * 14.0 + self.hot * 200.0
  for i in 0..<self.cpu.length() {
    let c = self.cpu[i]
    let target = 40.0 + i.to_double() * 6.0
    self.cpu[i] = (c +
      (target - c) * 0.01 +
      self.rng.gauss() * 0.6 +
      self.hot * 0.6)
      .max(1.0)
      .min(100.0)
  }
  { rate: self.rate, errors, p50, p95, p99, cpu: self.cpu.copy(), }
}

///|
/// Single requests' latencies to go with a metric sample: log-normal draws
/// with the sample's p50, spread so its p99 matches, plus failures past the
/// usual 1% as a second, slow band (requests that waited on retries), which
/// percentiles blur and a heatmap shows apart.
pub struct RequestLatencies {
  priv rng : Rng
  priv per_sample : Int32
}

///|
pub fn RequestLatencies::new(
  per_sample~ : Int32 = 20,
  seed~ : Int32 = 13,
) -> RequestLatencies {
  { rng: Rng::new(seed), per_sample, }
}

///|
pub fn RequestLatencies::draw(
  self : RequestLatencies,
  m : MetricSample,
  failed : Double,
) -> Array[Double] {
  let sigma = (@math.ln(m.p99.max(m.p50 * 1.01) / m.p50) / 2.326).max(0.05)
  let slow = (failed - 0.01).max(0.0) * 3.0
  let out : Array[Double] = []
  for _ in 0..<self.per_sample {
    let u1 = self.rng.next()
    let u2 = self.rng.next()
    let z = (-2.0 * @math.ln(1.0 - u1)).sqrt() * @math.cos(2.0 * @math.PI * u2)
    out.push(
      if self.rng.next() < slow {
        600.0 + self.rng.next() * 900.0
      } else {
        m.p50 * @math.exp(sigma * z)
      },
    )
  }
  out
}

///|
/// Mutable span under construction (durations are known only after the
/// children are laid out).
priv struct SpanDraft {
  span_id : String
  parent_id : String?
  name : String
  service : String
  start : Double
  mut duration : Double
  mut is_error : Bool
  events : Array[@O11y.SpanEvent]
}

///|
/// One checkout request as a trace: the gateway, the checkout service
/// fanning out to cart, inventory and pricing in parallel, then payment
/// (retried when `error`), the order written to the database, and events
/// published. About 30 spans; `slow` makes the database calls 4x slower.
pub fn checkout_trace(
  seed : Int32,
  start : Double,
  error~ : Bool = false,
  slow~ : Bool = false,
) -> (String, Array[@O11y.Span]) {
  let r = Rng::new(seed)
  let trace_id = r.hex(32)
  let drafts : Array[SpanDraft] = []
  let slow_k = if slow { 4.0 } else { 1.0 }
  let jitter = fn(ms : Double) { ms * (0.7 + r.next() * 0.6) }
  let add = fn(
    parent : SpanDraft?,
    name : String,
    service : String,
    at : Double,
    duration : Double,
  ) -> SpanDraft {
    let s : SpanDraft = {
      span_id: r.hex(16),
      parent_id: parent.map(fn(p) { p.span_id }),
      name,
      service,
      start: at,
      duration,
      is_error: false,
      events: [],
    }
    drafts.push(s)
    s
  }
  let end_of = fn(s : SpanDraft) { s.start + s.duration }
  let root = add(None, "POST /api/checkout", "frontend", start, 0.0)
  let gw = add(
    Some(root),
    "gateway.route",
    "api-gateway",
    start + jitter(1.5),
    0.0,
  )
  let auth = add(
    Some(gw),
    "auth.verify_token",
    "auth",
    gw.start + jitter(0.8),
    jitter(6.0),
  )
  ignore(
    add(
      Some(auth),
      "redis GET session",
      "auth",
      auth.start + jitter(0.6),
      jitter(1.8),
    ),
  )
  let co = add(
    Some(gw),
    "CheckoutService.PlaceOrder",
    "checkout",
    end_of(auth) + jitter(0.5),
    0.0,
  )
  let mut t = co.start + jitter(0.6)
  // Fan out: cart, inventory and pricing at once.
  let cart = add(Some(co), "CartService.GetCart", "cart", t, 0.0)
  let cart_get = add(
    Some(cart),
    "redis HGETALL cart",
    "cart",
    t + jitter(0.5),
    jitter(2.5),
  )
  cart.duration = end_of(cart_get) - cart.start + jitter(1.0)
  if r.next() < 0.3 {
    cart_get.events.push({
      offset_ms: cart_get.duration * 0.6,
      name: "cache miss",
      is_error: false,
    })
  }
  let items = 2 + r.below(4)
  let inv = add(
    Some(co),
    "InventoryService.Reserve",
    "inventory",
    t + jitter(0.4),
    0.0,
  )
  let mut it = inv.start + jitter(0.5)
  for _ in 0..<items {
    let q = add(
      Some(inv),
      "SELECT stock FROM items",
      "inventory",
      it,
      jitter(3.0) * slow_k,
    )
    it = end_of(q) + jitter(0.3)
  }
  inv.duration = it - inv.start + jitter(1.0)
  let price = add(
    Some(co),
    "PricingService.Quote",
    "pricing",
    t + jitter(0.5),
    0.0,
  )
  let tax = add(
    Some(price),
    "TaxService.Compute",
    "tax",
    price.start + jitter(1.0),
    jitter(9.0),
  )
  ignore(
    add(
      Some(tax),
      "GET /v2/rates",
      "tax",
      tax.start + jitter(0.5),
      tax.duration * 0.8,
    ),
  )
  price.duration = end_of(tax) - price.start + jitter(2.0)
  t = end_of(cart).max(end_of(inv)).max(end_of(price)) + jitter(0.5)
  // Payment, retried after failures.
  let pay = add(Some(co), "PaymentService.Charge", "payment", t, 0.0)
  let mut pt = pay.start + jitter(1.0)
  let attempts = if error { 3 } else { 1 }
  let mut prev_end = pt
  for a in 0..<attempts {
    let failed = error && a < attempts - 1
    let call = add(
      Some(pay),
      "POST /v1/charges",
      "payment",
      pt,
      jitter(if failed { 250.0 } else { 45.0 }) * slow_k,
    )
    if failed {
      call.is_error = true
      call.events.push({
        offset_ms: call.duration - 0.2,
        name: "exception: 503 from card processor",
        is_error: true,
      })
    }
    if a > 0 {
      pay.events.push({
        offset_ms: call.start - pay.start,
        name: "retry \{a} (backoff \{(call.start - prev_end).round().to_int()}ms)",
        is_error: false,
      })
    }
    prev_end = end_of(call)
    pt = end_of(call) + (if failed { jitter(40.0) } else { jitter(0.5) })
  }
  pay.duration = pt - pay.start + jitter(1.0)
  t = end_of(pay) + jitter(0.4)
  // Persist, then publish.
  let tx = add(Some(co), "db.transaction", "checkout", t, 0.0)
  let mut dt = tx.start + jitter(0.3)
  for
    stmt in [
      "INSERT INTO orders", "INSERT INTO order_items", "UPDATE carts", "COMMIT",
    ] {
    let q = add(
      Some(tx),
      stmt,
      "checkout",
      dt,
      jitter(if stmt == "COMMIT" { 2.0 } else { 3.5 }),
    )
    dt = end_of(q) + jitter(0.2)
  }
  tx.duration = dt - tx.start
  let publish = add(
    Some(co),
    "kafka publish order.placed",
    "checkout",
    dt + jitter(0.3),
    jitter(2.5),
  )
  co.duration = end_of(publish) - co.start + jitter(0.5)
  ignore(
    add(
      Some(publish),
      "EmailService.SendReceipt",
      "email",
      end_of(publish) + jitter(4.0),
      jitter(30.0),
    ),
  )
  ignore(
    add(
      Some(publish),
      "AnalyticsService.Track",
      "analytics",
      end_of(publish) + jitter(2.0),
      jitter(8.0),
    ),
  )
  gw.duration = end_of(co) - gw.start + jitter(0.4)
  root.duration = end_of(gw) - root.start + jitter(0.5)
  if error {
    pay.is_error = true
    co.is_error = true
    gw.is_error = true
    root.is_error = true
  }
  let spans = drafts.map(fn(d) -> @O11y.Span {
    {
      span_id: d.span_id,
      trace_id,
      parent_id: d.parent_id,
      name: d.name,
      service: d.service,
      start_ms: d.start,
      duration_ms: d.duration,
      is_error: d.is_error,
      events: d.events,
    }
  })
  (trace_id, spans)
}

///|
priv struct LogTemplate {
  level : @O11y.LogLevel
  service : String
  message : (Rng) -> String
  traced : Bool
}

///|
fn normal_templates() -> Array[LogTemplate] {
  [
    {
      level: Info,
      service: "checkout",
      message: fn(r) {
        "order placed order_id=\{r.hex(8)} items=\{1 + r.below(5)} total=\{fixed(r.next() * 300.0 + 5.0, 2)} EUR"
      },
      traced: true,
    },
    {
      level: Info,
      service: "frontend",
      message: fn(r) {
        "POST /api/checkout 200 \{(80.0 + r.next() * 140.0).round().to_int()}ms"
      },
      traced: true,
    },
    {
      level: Info,
      service: "frontend",
      message: fn(r) {
        "GET /api/cart 200 \{(8.0 + r.next() * 30.0).round().to_int()}ms"
      },
      traced: false,
    },
    {
      level: Debug,
      service: "cart",
      message: fn(r) {
        "cache hit cart:\{r.hex(6)} ttl=\{(r.next() * 900.0).round().to_int()}s"
      },
      traced: false,
    },
    {
      level: Debug,
      service: "inventory",
      message: fn(r) {
        "reserved sku=SKU-\{1000 + r.below(9000)} qty=\{1 + r.below(3)}"
      },
      traced: false,
    },
    {
      level: Info,
      service: "payment",
      message: fn(_) { "charge succeeded provider=cards" },
      traced: true,
    },
    {
      level: Debug,
      service: "pricing",
      message: fn(r) {
        "quote computed in \{fixed(r.next() * 4.0, 2)}ms rules=\{r.below(30)}"
      },
      traced: false,
    },
    {
      level: Warn,
      service: "inventory",
      message: fn(r) {
        "slow query \{(120.0 + r.next() * 300.0).round().to_int()}ms: SELECT stock FROM items WHERE sku = $1 FOR UPDATE"
      },
      traced: true,
    },
    {
      level: Info,
      service: "email",
      message: fn(_) { "receipt queued template=order_receipt" },
      traced: false,
    },
  ]
}

///|
fn incident_templates() -> Array[LogTemplate] {
  [
    {
      level: Error,
      service: "payment",
      message: fn(r) {
        "charge failed: upstream 503 from card processor after \{(200.0 + r.next() * 200.0).round().to_int()}ms (attempt \{1 + r.below(3)}/3)"
      },
      traced: true,
    },
    {
      level: Warn,
      service: "payment",
      message: fn(_) { "circuit breaker half-open for cards-api" },
      traced: false,
    },
    {
      level: Error,
      service: "frontend",
      message: fn(_) { "POST /api/checkout 502 Bad Gateway" },
      traced: true,
    },
    {
      level: Warn,
      service: "checkout",
      message: fn(r) {
        "retrying PaymentService.Charge in \{(r.next() * 100.0).round().to_int()}ms"
      },
      traced: true,
    },
  ]
}

///|
/// Live log lines and the traces some of them link to: `next(t0, t1)` gives
/// the lines in `[t0, t1)` (about 6 a second; 30, mostly errors, during an
/// incident), `trace(id)` the spans of a trace a line names.
pub struct ServiceLogs {
  priv rng : Rng
  priv incidents : Array[(Double, Double)]
  priv traces : Map[String, Array[@O11y.Span]]
  priv order : Array[String]
  priv mut trace_seed : Int32
  priv normal : Array[LogTemplate]
  priv incident : Array[LogTemplate]
  priv max_traces : Int32
}

///|
pub fn ServiceLogs::new(
  seed~ : Int32 = 11,
  incidents~ : Array[(Double, Double)] = [],
  max_traces~ : Int32 = 3000,
) -> ServiceLogs {
  {
    rng: Rng::new(seed),
    incidents,
    traces: Map([]),
    order: [],
    trace_seed: seed * 1000,
    normal: normal_templates(),
    incident: incident_templates(),
    max_traces,
  }
}

///|
fn ServiceLogs::keep_trace(
  self : ServiceLogs,
  error : Bool,
  at : Double,
) -> String {
  let slow = !error && self.rng.next() < 0.1
  let (trace_id, spans) = checkout_trace(self.trace_seed, at, error~, slow~)
  self.trace_seed = self.trace_seed + 1
  self.traces.set(trace_id, spans)
  self.order.push(trace_id)
  if self.order.length() > self.max_traces {
    let dropped = self.order.remove(0)
    self.traces.remove(dropped)
  }
  trace_id
}

///|
pub fn ServiceLogs::next(
  self : ServiceLogs,
  t0 : Double,
  t1 : Double,
) -> Array[@O11y.LogEntry] {
  let out : Array[@O11y.LogEntry] = []
  let mut t = t0
  while true {
    let busy = in_windows(t, self.incidents)
    let per_sec = if busy { 30.0 } else { 6.0 }
    t = t + -@math.ln(1.0 - self.rng.next()) / per_sec * 1000.0
    if t >= t1 {
      break
    }
    let tpl = if in_windows(t, self.incidents) && self.rng.next() < 0.6 {
      self.rng.pick(self.incident)
    } else {
      self.rng.pick(self.normal)
    }
    let time_ms = t.round()
    let message = (tpl.message)(self.rng)
    let trace_id = if tpl.traced {
      self.keep_trace(tpl.level == Error, time_ms)
    } else {
      ""
    }
    out.push({
      time_ms,
      level: tpl.level,
      message,
      service: tpl.service,
      trace_id,
    })
  }
  out
}

///|
pub fn ServiceLogs::trace(
  self : ServiceLogs,
  id : String,
) -> Array[@O11y.Span]? {
  self.traces.get(id)
}

///|
/// The newest `n` trace ids, newest first.
pub fn ServiceLogs::recent(self : ServiceLogs, n : Int32) -> Array[String] {
  let out : Array[String] = []
  let mut i = self.order.length() - 1
  while i >= 0 && out.length() < n {
    out.push(self.order[i])
    i = i - 1
  }
  out
}

///|
pub fn ServiceLogs::trace_count(self : ServiceLogs) -> Int32 {
  self.order.length()
}

///|
priv struct Frame {
  name : String
  weight : Double
  children : Array[Frame]
}

///|
fn frame(name : String, weight : Double, children : Array[Frame]) -> Frame {
  { name, weight, children, }
}

///|
fn leaf(name : String, weight~ : Double = 1.0) -> Frame {
  { name, weight, children: [], }
}

///|
/// Where the checkout service spends its CPU, as a weighted call tree.
fn checkout_program() -> Array[Frame] {
  [
    frame("runtime.main", 0.83, [
      frame("main.main", 1.0, [
        frame("http.(*conn).serve", 1.0, [
          leaf("http.(*conn).readRequest", weight=0.06),
          frame("api.(*Router).ServeHTTP", 0.94, [
            frame("api.authMiddleware", 0.12, [
              frame("jwt.Parse", 0.6, [
                frame("rsa.VerifyPKCS1v15", 0.8, [leaf("big.nat.expNN")]),
                leaf("base64.(*Encoding).Decode", weight=0.2),
              ]),
              frame("session.(*Store).Get", 0.4, [leaf("redis.(*Client).Get")]),
            ]),
            frame("api.(*Handler).PlaceOrder", 0.88, [
              frame("json.(*Decoder).Decode", 0.14, [
                leaf("json.(*decodeState).object", weight=0.8),
                leaf("runtime.mallocgc", weight=0.2),
              ]),
              frame("order.(*Service).Place", 0.62, [
                frame("pricing.(*Client).Quote", 0.22, [
                  frame("rpc.(*ClientConn).Invoke", 0.7, [
                    leaf("proto.Marshal", weight=0.35),
                    leaf("transport.(*http2Client).Write", weight=0.65),
                  ]),
                  frame("pricing.applyRules", 0.3, [
                    leaf("regexp.(*Regexp).MatchString"),
                  ]),
                ]),
                frame("inventory.(*Client).Reserve", 0.2, [
                  frame("pg.(*Conn).Query", 0.85, [
                    leaf("pg.(*Conn).sendPreparedQuery", weight=0.4),
                    leaf("pg.(*Frontend).Receive", weight=0.6),
                  ]),
                  leaf("runtime.mallocgc", weight=0.15),
                ]),
                frame("payment.(*Client).Charge", 0.33, [
                  frame("http.(*Client).Do", 0.75, [
                    frame("tls.(*Conn).Write", 0.55, [leaf("aes.gcmAesEnc")]),
                    frame("tls.(*Conn).Read", 0.45, [leaf("aes.gcmAesDec")]),
                  ]),
                  frame("json.Marshal", 0.25, [
                    leaf("json.(*encodeState).reflectValue"),
                  ]),
                ]),
                frame("order.(*Repo).Insert", 0.25, [
                  leaf("pg.(*Conn).Exec", weight=0.8),
                  leaf("pg.(*Tx).Commit", weight=0.2),
                ]),
              ]),
              frame("json.(*Encoder).Encode", 0.12, [
                leaf("json.(*encodeState).reflectValue", weight=0.85),
                leaf("runtime.mallocgc", weight=0.15),
              ]),
              frame("kafka.(*Writer).WriteMessages", 0.12, [
                leaf("zstd.(*Encoder).EncodeAll", weight=0.7),
                frame("net.(*conn).Write", 0.3, [leaf("syscall.write")]),
              ]),
            ]),
          ]),
        ]),
      ]),
    ]),
    frame("runtime.gcBgMarkWorker", 0.13, [
      frame("runtime.gcDrain", 1.0, [
        frame("runtime.scanobject", 0.7, [leaf("runtime.findObject")]),
        leaf("runtime.markroot", weight=0.3),
      ]),
    ]),
    frame("runtime.mcall", 0.04, [
      frame("runtime.schedule", 1.0, [leaf("runtime.findRunnable")]),
    ]),
  ]
}

///|
/// A CPU profile of the checkout service as folded stacks
/// (`a;b;c count` per line), `samples` in all.
pub fn checkout_profile(seed~ : Int32 = 3, samples~ : Int32 = 20000) -> String {
  let program = checkout_program()
  let r = Rng::new(seed)
  let counts : Map[String, Int32] = Map([])
  let order : Array[String] = []
  for _ in 0..<samples {
    let mut level = program
    let frames : Array[String] = []
    while level.length() > 0 {
      let mut total = 0.0
      for f in level {
        total = total + f.weight
      }
      let mut x = r.next() * total
      let mut node = level[level.length() - 1]
      for f in level {
        x = x - f.weight
        if x <= 0.0 {
          node = f
          break
        }
      }
      frames.push(node.name)
      // Now and then a sample stops in a function itself: its self time.
      if r.next() < 0.04 {
        break
      }
      level = node.children
    }
    let key = frames.join(";")
    match counts.get(key) {
      Some(c) => counts.set(key, c + 1)
      None => {
        counts.set(key, 1)
        order.push(key)
      }
    }
  }
  let sb = StringBuilder()
  for key in order {
    sb.write_string("\{key} \{counts.get(key).unwrap_or(0)}\n")
  }
  sb.to_string()
}

///|
/// `n` samples `step_ms` apart ending at `end_ms`: a daily cycle, noise,
/// slow drift, and a few incidents (one-sample spikes and a dropout of
/// NaNs) that a decimating renderer must not lose.
pub fn random_walk(
  n : Int32,
  end_ms~ : Double,
  step_ms~ : Double = 1000.0,
  seed~ : Int32 = 1,
) -> (Array[Double], Array[Double]) {
  let xs = Array::make(n, 0.0)
  let ys = Array::make(n, 0.0)
  let start = end_ms - (n - 1).to_double() * step_ms
  let mean = 100.0
  let day = 86400000.0
  let tau = 2.0 * @math.PI
  let inv_day_tau = tau / day
  let mut phase = start % day
  if phase < 0.0 {
    phase = phase + day
  }
  let step_phase = step_ms % day
  let use_phase = step_ms >= 0.0
  let mut rnd = (seed * 7919).reinterpret_as_uint()
  if rnd == 0U {
    rnd = 1U
  }
  let mut level = mean
  for i in 0..<n {
    let x = start + i.to_double() * step_ms
    xs[i] = x
    rnd = rnd ^ (rnd << 13)
    rnd = rnd ^ (rnd >> 17)
    rnd = rnd ^ (rnd << 5)
    let a = rnd.to_double() / 4294967296.0
    rnd = rnd ^ (rnd << 13)
    rnd = rnd ^ (rnd >> 17)
    rnd = rnd ^ (rnd << 5)
    let b = rnd.to_double() / 4294967296.0
    rnd = rnd ^ (rnd << 13)
    rnd = rnd ^ (rnd >> 17)
    rnd = rnd ^ (rnd << 5)
    let c = rnd.to_double() / 4294967296.0
    level = level + (a + b - 1.0) * 1.2 + (mean - level) * 0.001
    let angle = if use_phase {
      let p = phase
      phase = phase + step_phase
      if phase >= day {
        phase = phase - day
      }
      p * inv_day_tau
    } else {
      x % day * inv_day_tau
    }
    ys[i] = level + @math.sin(angle) * 25.0 + (c - 0.5) * 8.0
  }
  // Incidents: a few one-sample spikes and a dropout.
  let r = Rng::new(seed + 17)
  let spikes = (n.to_double() / 1000000.0 * 5.0).round().to_int().max(1)
  for _ in 0..<spikes {
    let at = r.below(n)
    ys[at] = ys[at] + 250.0 + r.next() * 200.0
  }
  if n > 1000 {
    let gap = (n.to_double() * (0.3 + r.next() * 0.4)).floor().to_int()
    let len = (n / 2000).max(3)
    for i in gap..<(gap + len).min(n) {
      ys[i] = @double.not_a_number
    }
  }
  (xs, ys)
}

///|
/// A large batch-export trace of about `n` spans (stress input for the
/// waterfall): a root job fanning out to worker chunks, each reading a page
/// of rows, rendering it and uploading the result; a few uploads fail and
/// are retried.
pub fn export_trace(
  n : Int32,
  start : Double,
  seed~ : Int32 = 7,
) -> (String, Array[@O11y.Span]) {
  let r = Rng::new(seed)
  let trace_id = r.hex(32)
  let spans : Array[@O11y.Span] = []
  let add = fn(
    parent : String?,
    name : String,
    service : String,
    at : Double,
    duration : Double,
    is_error : Bool,
  ) -> String {
    let id = r.hex(16)
    spans.push({
      span_id: id,
      trace_id,
      parent_id: parent,
      name,
      service,
      start_ms: at,
      duration_ms: duration,
      is_error,
      events: [],
    })
    id
  }
  // Each chunk adds 4 spans (5 with a retry); four workers run in parallel.
  let chunks = ((n - 2) / 4).max(1)
  let lanes : Array[Double] = Array::make(4, start + 2.0)
  let chunk_spans : Array[(Double, Double, Int32, Bool)] = []
  for c in 0..<chunks {
    let lane = c % 4
    let at = lanes[lane] + 0.2 + r.next() * 0.6
    let read = 2.0 + r.next() * 6.0
    let render = 4.0 + r.next() * 10.0
    let upload = 3.0 + r.next() * 5.0
    let failed = r.next() < 0.02
    let total = read + render + upload * (if failed { 2.0 } else { 1.0 }) + 1.5
    chunk_spans.push((at, total, c, failed))
    lanes[lane] = at + total
  }
  let end = lanes.fold(init=start, fn(a, b) { a.max(b) }) + 1.0
  let root = add(
    None,
    "POST /api/reports/export",
    "reports",
    start,
    end - start,
    false,
  )
  let plan = add(
    Some(root),
    "ExportJob.plan",
    "reports",
    start + 0.3,
    1.5,
    false,
  )
  ignore(plan)
  for chunk in chunk_spans {
    let (at, total, c, failed) = chunk
    let w = add(
      Some(root),
      "ExportWorker.chunk #\{c}",
      "export-worker",
      at,
      total,
      failed,
    )
    let read = 2.0 + r.next() * 6.0
    let q = add(
      Some(w),
      "SELECT * FROM orders LIMIT 500",
      "orders-db",
      at + 0.3,
      read,
      false,
    )
    ignore(q)
    let rd = add(
      Some(w),
      "render page",
      "export-worker",
      at + 0.4 + read,
      total - read - 1.0,
      false,
    )
    let mut t = at + 0.6 + read + (total - read) * 0.4
    if failed {
      ignore(add(Some(rd), "s3.PutObject", "storage", t, 3.0, true))
      t = t + 3.2
    }
    ignore(
      add(Some(rd), "s3.PutObject", "storage", t, 3.0 + r.next() * 2.0, false),
    )
  }
  (trace_id, spans)
}
