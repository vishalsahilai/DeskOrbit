# Performance

Measured on 26 December 2026 with `scripts/measure.sh`.

| Measure | Target | Result |
| --- | --- | --- |
| Idle CPU, averaged over 60 s | Below 1% | 0.18% |
| Memory footprint, idle | Below 100 MB | 59 MB |
| App size, universal | Below 50 MB | 6.6 MB |
| Open network connections | None | None |

**Machine:** MacBook Pro, Apple M4, 16 GB, macOS 27.3.1.

**Method:** the release build starts with a new, isolated profile, with every feature on and the main window open on the setup page. After 15 seconds, the script reads the processor time used by the process, waits 60 seconds, and reads it again. Memory is the footprint reported by the `footprint` tool.

**Limits:** this describes an idle app. Clipboard capture or history adds a short check every 0.35 to 2 seconds. Tracking outside window changes and linked groups add work while windows move. Those situations, launch time, and Intel Macs were not measured. Accessibility was not allowed during the measurement.

To repeat it: `make build && scripts/measure.sh`
