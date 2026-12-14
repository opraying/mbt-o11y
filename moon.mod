name = "opraying/o11y"

version = "0.3.4"

repository = "https://github.com/opraying/mbt-o11y"

readme = "README.md"

license = "Apache-2.0"

keywords = [ "observability", "charts", "canvas", "o11y", "ui" ]

preferred_target = "native"

supported_targets = "native+js"

description = "Observability chart engines and components (time series, heatmap, flame graph, trace waterfall, donut, ranked bars, histogram, scatter, sparkline) on the standardized HDB1 canvas, sharing one pointer / wheel / pinch / keyboard interaction model, with a WebCanvas Canvas2D-style facade. Built on opraying/ui-kit primitives, opraying/tailwind design tokens and opraying/motion curves."

import {
  "opraying/colors@0.4.3",
  "opraying/reactive@0.1.8",
  "opraying/tailwind@0.5.13",
  "opraying/motion@0.3.10",
  "opraying/ui@0.6.1",
  "opraying/ui-host@0.1.69",
  "opraying/ui-kit@0.7.33",
}
