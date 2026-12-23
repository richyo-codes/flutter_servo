#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
library="${1:?Usage: bash tools/run_windowproxy_stress.sh PATH_TO_RUST_LIBRARY}"
logs="${LOG_DIR:-$root/logs/windowproxy-$(date +%Y%m%d_%H%M%S)}"
attempts="${ATTEMPTS:-3}"
observe_ms="${OBSERVE_MS:-1000}"
read -r -a delays <<< "${NAVIGATION_DELAYS_MS:-0 5 100 250 500}"
if [[ ! "$attempts" =~ ^[1-9][0-9]*$ || ! "$observe_ms" =~ ^[1-9][0-9]*$ ]] ||
   (( observe_ms <= 100 || observe_ms > 15000 )); then
  printf 'ATTEMPTS must be positive; OBSERVE_MS must be between 101 and 15000.\n' >&2
  exit 2
fi
for delay in "${delays[@]}"; do
  if [[ ! "$delay" =~ ^(0|[1-9][0-9]*)$ ]] || (( delay >= observe_ms )); then
    printf 'Each NAVIGATION_DELAYS_MS value must be nonnegative and less than OBSERVE_MS.\n' >&2
    exit 2
  fi
done
mkdir -p "$logs"
export RUST_BACKTRACE=full

# Compile the probe once and establish that the basic session works.
timeout 60s bash "$root/tools/run_native_session_probe.sh" "$library" > "$logs/baseline.log" 2>&1
probe="$root/.dart_tool/native_session_probe/native_session_probe"
failed=0
for delay in "${delays[@]}"; do
  for (( attempt=1; attempt<=attempts; attempt++ )); do
    log="$logs/navigation-${delay}-${attempt}.log"
    status=0
    timeout 20s "$probe" --html-file "$root/tools/fixtures/iframe_navigation_stress.html" \
      --close-loading --observe-ms "$observe_ms" --navigate-after-ms "$delay" \
      --verify-destination "$library" \
      > "$log" 2>&1 || status=$?
    # A child script-thread panic does not necessarily change the process exit
    # status or reach WebViewDelegate::notify_crashed.
    if [[ "$status" -ne 0 ]] || grep -Eq 'panicked at|assertion failed|Servo page crashed|reported a page crash' "$log"; then
      printf 'FAIL delay=%s attempt=%s exit=%s log=%s\n' "$delay" "$attempt" "$status" "$log"
      failed=1
    else
      printf 'PASS delay=%s attempt=%s\n' "$delay" "$attempt"
    fi
  done
done
printf 'Backtrace logs: %s\n' "$logs"
exit "$failed"
