# Shared helpers for the Android emulator checks (android-smoke-test.sh and
# android-update-test.sh). Expects $out (output folder) and $step (screenshot counter).

# uiautomator can't capture a screen that never goes idle (such as a player whose timer
# ticks), so remove the old capture first rather than reread it by mistake.
dump() {
  adb shell rm -f /sdcard/ui.xml
  adb shell uiautomator dump /sdcard/ui.xml > /dev/null 2>&1
  adb exec-out cat /sdcard/ui.xml > "$out/ui.xml" 2> /dev/null
}

screen_text() {
  grep -o -E '(text|content-desc)="[^"]+"' "$out/ui.xml" 2> /dev/null | sed -E 's/^[a-z-]+="//;s/"$//' | paste -sd '|' -
}

shot() {
  step=$((step + 1))
  adb exec-out screencap -p > "$out/$step-$1.png"
}

# Player-related log lines, printed to the job log (artifacts can't always be fetched).
player_log() {
  echo "::group::Player log"
  grep -iE "ExoPlayer|TrackPlayer|Media3|MediaSession|HttpDataSource|CacheDataSource|DefaultLoadControl|PlaybackException|AudioTrack" "$out/logcat.txt" | grep -vE "chatty|AccessibilityNodeInfoDumper" | tail -300
  echo "::endgroup::"
}

fail() {
  dump
  shot failure
  adb logcat -d > "$out/logcat.txt"
  echo "::error title=Android check failed::$1 Screen shows: $(screen_text)"
  # GitHub shows only a few annotations, so print the relevant log lines too.
  echo "--- Relevant logcat lines ---"
  grep -E "PackageInstaller|InstallStart|ActivityTaskManager: START|ReactNativeJS|ShelfUpdater|AndroidRuntime" "$out/logcat.txt" | tail -60
  player_log
  if grep -q "FATAL EXCEPTION" "$out/logcat.txt"; then
    echo "::error title=Crash::$(grep -m1 -A4 'FATAL EXCEPTION' "$out/logcat.txt" | tr '\n' ' ' | cut -c1-900)"
  fi
  exit 1
}

# Prints the centre "x y" of the first node whose text or content-desc equals $1 exactly,
# or of the Nth (0-based) node of class $1 when $2 is given.
find_node() {
  python3 - "$out/ui.xml" "$@" <<'PY'
import re, sys
import xml.etree.ElementTree as ET
path, key = sys.argv[1], sys.argv[2]
index = int(sys.argv[3]) if len(sys.argv) > 3 else None
try:
    nodes = list(ET.parse(path).iter("node"))
except Exception:
    sys.exit(1)
if index is None:
    matches = [n for n in nodes if key in (n.get("text"), n.get("content-desc"))]
else:
    matches = [n for n in nodes if n.get("class") == key][index:index + 1]
if not matches:
    sys.exit(1)
x1, y1, x2, y2 = map(int, re.findall(r"\d+", matches[0].get("bounds")))
print((x1 + x2) // 2, (y1 + y2) // 2)
PY
}

# Waits up to $2 seconds for text $1 to appear on screen.
wait_for() {
  local deadline=$((SECONDS + ${2:-45}))
  while [ $SECONDS -lt $deadline ]; do
    dump
    find_node "$1" > /dev/null && return 0
    sleep 2
  done
  return 1
}

tap_text() {
  local xy
  xy=$(find_node "$1") || fail "Could not find \"$1\" to tap."
  adb shell input tap $xy
}

hide_keyboard() {
  if adb shell dumpsys input_method | grep -q "mInputShown=true"; then
    adb shell input keyevent KEYCODE_BACK
    sleep 1
  fi
}

type_into_field() {
  local xy
  # The keyboard resizes the screen, so read positions afresh with it closed.
  hide_keyboard
  dump
  xy=$(find_node android.widget.EditText "$1") || fail "Could not find text field $1."
  adb shell input tap $xy
  sleep 1
  adb shell input keyevent KEYCODE_MOVE_END
  adb shell input keyevent $(printf 'KEYCODE_DEL %.0s' $(seq 1 60))
  adb shell input text "$2"
}


# A step's result: a GitHub annotation (only the first few are shown) and a log line.
note() {
  echo "::notice title=$1::$2"
  echo "[$1] $2"
}
