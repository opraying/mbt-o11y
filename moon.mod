name = "opraying/o11y"

version = "0.3.2"

repository = "https://github.com/opraying/mbt-o11y"

readme = "README.md"

license = "Apache-2.0"

keywords = [ "observability", "charts", "canvas", "o11y", "ui" ]

preferred_target = "native"

supported_targets = "native+js"

description = "Observability chart engines and components (time series, heatmap, flame graph, trace waterfall) on the standardized HDB1 canvas, with a WebCanvas Canvas2D-style facade. Depends on opraying/ui-kit primitives; independent of the ui-kit module."

import {
  "opraying/colors@0.4.2",
  "opraying/reactive@0.1.7",
  "opraying/ui@0.6.0",
  "opraying/ui-host@0.1.67",
  "opraying/ui-kit@0.7.31",
}
