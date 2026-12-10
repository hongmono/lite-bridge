#!/bin/sh
# Measures LiteBridge's idle cost with the screen off. Run it once with the old build and once
# with the new one, under the same conditions (same network, Tailscale on, Mac awake).
#
#   ./idle-drain.sh start    phone on USB: resets the stats; then unplug and turn the screen off
#   (leave the phone alone for 1 hour, screen off, unplugged)
#   ./idle-drain.sh report   phone back on USB: prints this app's wakeups, radio and CPU since start
#
# Unplug for the hour: while charging Android does not count battery stats, and adb over Wi-Fi
# keeps the radio awake and skews the numbers.
set -eu
PKG=com.litebridge.android
OUT=${OUT:-idle-drain-$(date +%Y%m%d-%H%M)}

case "${1:-}" in
start)
  adb shell dumpsys batterystats enable no-auto-reset >/dev/null
  adb shell dumpsys batterystats --reset
  adb shell dumpsys battery | grep -E '^ +level:'
  adb shell dumpsys package "$PKG" | grep -m1 versionName
  echo "Unplug now, turn the screen off, and wait 1 hour. Then plug in and run: $0 report"
  ;;
report)
  mkdir -p "$OUT"
  adb shell dumpsys batterystats > "$OUT/batterystats.txt"
  adb shell dumpsys batterystats --checkin > "$OUT/checkin.csv"
  adb shell dumpsys package "$PKG" | grep -m1 versionName | tee "$OUT/version.txt"
  APP_UID=$(adb shell dumpsys package "$PKG" | sed -n 's/.*appId=\([0-9]*\).*/\1/p' | head -1)
  echo "app uid $APP_UID; full dumps in $OUT/"
  echo
  echo "== Whole phone, time on battery and screen off =="
  grep -m1 -E '^  Time on battery:' "$OUT/batterystats.txt" || true
  grep -m1 -E 'Time on battery screen off:' "$OUT/batterystats.txt" || true
  grep -m1 -E 'Discharge:|Total run time' "$OUT/batterystats.txt" || true
  grep -m1 -E 'Mobile radio active time:' "$OUT/batterystats.txt" || true
  echo
  echo "== LiteBridge (checkin rows: nt=network incl. mobile active time and count, wua=wakeup alarms, wl=wake locks, cpu) =="
  grep -E "^9,$APP_UID,l,(nt|wua|wl|cpu|pr)," "$OUT/checkin.csv" || echo "(no rows: did the app run?)"
  echo
  echo "== LiteBridge, readable =="
  awk -v uid="u0a$((APP_UID - 10000)):" '
    $1 == uid { on = 1; print; next }
    on && !/^    / { exit }
    on && /Mobile|Wi-?Fi|Wake lock LiteBridge|Wakeup alarm|Cpu:|Total cpu|Network/ { print }
  ' "$OUT/batterystats.txt"
  ;;
*)
  echo "usage: $0 start|report" >&2
  exit 2
  ;;
esac
