name = "opraying/o11y"

version = "0.3.4"

repository = "https://github.com/opraying/mbt-o11y"

readme = "README.md"

license = "Apache-2.0"

keywords = [ "observability", "charts", "canvas", "o11y", "ui" ]

preferred_target = "native"

supported_targets = "native+js"

description = "Observability domain engines (Logs, Trace Waterfall, Flame Graph, O11yUi shells) built cleanly on `opraying/charts` (`ChartsCore`/`ChartsUi`), `opraying/ui-core` (`HDB1` + `resize_enabled`), and `opraying/ui-kit` with zero OS FFI or `motion` dependencies."

import {
  "opraying/colors@0.4.3",
  "opraying/ui@0.6.1",
  "opraying/ui-core@0.1.0",
  "opraying/ui-kit@0.7.33",
  "opraying/charts@0.1.0",
}
