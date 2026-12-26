#!/bin/bash
# Measures launch time, idle CPU and memory of build/PaneHarbor.app with an isolated profile.
# The CPU figure is processor time used over a full 60 seconds, not a momentary sample.
source "$(dirname "$0")/common.sh"
bin="$BUILD/$APP_NAME.app/Contents/MacOS/$APP_NAME"; profile="$BUILD/measure-$$"; seconds="${1:-60}"
[[ -x "$bin" ]] || fail "Run scripts/build.sh first"
mkdir -p "$profile"
PANEHARBOR_DATA_DIR="$profile" "$bin" >/dev/null 2>&1 & pid=$!
trap 'kill $pid 2>/dev/null || true; wait $pid 2>/dev/null || true; remove_generated "${BUILD:?}/measure-$$"' EXIT
# Startup work must finish first, or it would be counted as idle use.
sleep 15
cpu() { ps -o cputime= -p $pid | awk -F'[:.]' '{print ($1*60+$2)*100+$3}'; }
before="$(cpu)"; last="$before"; slices=""
for _ in $(seq $((seconds / 10))); do sleep 10; now="$(cpu)"; slices+=" $((now-last))"; last="$now"; done; after="$last"
echo "Machine: $(sysctl -n machdep.cpu.brand_string), macOS $(sw_vers -productVersion)"
echo "Idle CPU over $seconds s: $(echo "scale=3; ($after-$before)/$seconds" | bc)%"
echo "Processor time per 10 s, in hundredths of a second:$slices"
echo "Memory footprint: $(footprint $pid 2>/dev/null | sed -n 's/.*Footprint: \([0-9.]* [KMG]B\).*/\1/p' | head -1)"
echo "App size: $(du -sh "$BUILD/$APP_NAME.app" | cut -f1)"
echo "Open network connections: $(lsof -nP -a -p $pid -i 2>/dev/null | awk 'NR>1' | wc -l | tr -d ' ')"
