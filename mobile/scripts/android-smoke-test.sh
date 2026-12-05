#!/usr/bin/env bash
# End-to-end check of the Android APK on a running emulator, used by
# .github/workflows/android.yml. It installs the APK, signs in to a real Shelf server
# (the workflow starts one on the runner, reachable from the emulator at 10.0.2.2),
# opens the Audio tab, opens the test audiobook and plays it with the native player.
#
# Usage: android-smoke-test.sh <apk> <out-dir> <server-url> <username> <password> <audiobook-title>
set -uo pipefail
apk=$1 out=$2 server=$3 username=$4 password=$5 title=$6
pkg=com.shelfstream.mobile
mkdir -p "$out"
step=0

dump() {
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

fail() {
  dump
  shot failure
  adb logcat -d > "$out/logcat.txt"
  echo "::error title=Android check failed::$1 Screen shows: $(screen_text)"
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

# 1. Install and open.
adb install -r "$apk" > /dev/null || { echo "::error::The APK did not install."; exit 1; }
adb logcat -c
adb shell am start -W -n "$pkg/.MainActivity" > /dev/null
wait_for "Sign in" 60 || fail "The sign-in screen did not appear."
shot sign-in
echo "::notice title=1. Opened::$(screen_text)"

# 2. Sign in to the test server.
type_into_field 0 "$server"
type_into_field 1 "$username"
type_into_field 2 "$password"
hide_keyboard
dump
shot filled-in
echo "::notice title=2a. Sign-in form::$(screen_text)"
tap_text "Sign in"
wait_for "Audio" 60 || fail "Signing in to $server did not reach the home screen."
sleep 3
dump
shot home
echo "::notice title=2. Signed in::$(screen_text)"

# 3. Audiobooks list.
tap_text "Audio"
wait_for "$title" 30 || fail "The Audio tab does not list \"$title\"."
shot audiobooks
echo "::notice title=3. Audio tab::$(screen_text)"

# 4. Open the audiobook and play it.
tap_text "$title"
wait_for "Track 1 of 1" 45 || fail "The player did not open for \"$title\"."
sleep 3
dump
if find_node "Play" > /dev/null; then
  tap_text "Play"
fi
sleep 12
dump
shot playing
echo "::notice title=4. Player::$(screen_text)"
sessions=$(adb shell dumpsys media_session)
printf '%s\n' "$sessions" > "$out/media_session.txt"
if ! printf '%s\n' "$sessions" | grep -q -E "state=PlaybackState \{state=(PLAYING|3)"; then
  fail "The audiobook is not playing (no PLAYING media session for Shelf)."
fi
echo "::notice title=5. Playing::Android reports Shelf's media session as PLAYING."

# The session can say PLAYING while the audio is stuck, so check that the player's
# elapsed-time label moves.
elapsed() {
  dump
  screen_text | tr '|' '\n' | grep -m1 -E '^[0-9]+:[0-9]{2}$' | awk -F: '{print $1 * 60 + $2}'
}
first=$(elapsed)
sleep 10
second=$(elapsed)
shot still-playing
echo "::notice title=6. Position::Elapsed time went from ${first:-?}s to ${second:-?}s. Screen: $(screen_text)"
if [ -z "$first" ] || [ -z "$second" ] || [ "$second" -le "$first" ]; then
  adb logcat -d > "$out/logcat.txt"
  echo "--- Audio players (dumpsys audio)"; adb shell dumpsys audio | grep -iE "AudioPlaybackConfiguration|state:" | head -20
  echo "--- Media sessions (full)"; adb shell dumpsys media_session | grep -E "^\s+(.*\s)?(package=|ownerPid=|active=|state=PlaybackState|Sessions Stack|  [A-Za-z].* com\.)|^\s+[^ ].*(\/|tag=)" | head -60
  echo "--- Player-related log lines"; grep -E "ShelfPlayerDebug|MediaController|MediaSession|TrackPlayer|ExoPlayer|ReactNativeJS|PlaybackService" "$out/logcat.txt" | grep -v BufferPool | grep -v "getProgress" ; grep ShelfPlayerDebug "$out/logcat.txt" | grep getProgress | sed -n "1p;\$p" ; grep -c "getProgress" "$out/logcat.txt"
  echo "--- App log"; app_pid=$(adb shell pidof "$pkg"); [ -n "$app_pid" ] && grep " $app_pid " "$out/logcat.txt" | grep -vE "chatty|OpenGLRenderer|EGL_emulation" | tail -150
  # Is the JavaScript thread still responsive? Open the speed panel and look for it.
  speed_xy=$(find_node "1×") && adb shell input tap $speed_xy && sleep 3 && dump
  echo "::notice title=JS responsive check::After tapping the speed button: $(screen_text)"
  echo "::notice title=Player state::isPlaying events vs native: $(adb shell dumpsys media_session | grep -m2 -oE 'state=PlaybackState \{state=[^,]*, position=[0-9]+' | paste -sd ' ' -)"
  # Thread dump of the app, to see what the JS and main threads are doing.
  adb root > /dev/null 2>&1; sleep 2
  app_pid=$(adb shell pidof "$pkg")
  if [ -n "$app_pid" ]; then
    adb shell kill -3 "$app_pid"; sleep 4
    trace=$(adb shell ls -t /data/anr 2> /dev/null | head -1)
    [ -n "$trace" ] && adb shell cat "/data/anr/$trace" > "$out/traces.txt"
    echo "--- Thread dump (main and JS threads)"
    awk '/^"(main|mqt_v_js|mqt_js|mqt_v_native|mqt_native_modules)"/{p=1;n=0} p{print; n++} n>35{p=0}' "$out/traces.txt" 2> /dev/null | head -160
  fi
  # Does the screen recover if the player is closed and opened again?
  adb shell input keyevent KEYCODE_BACK; sleep 3
  dump
  if find_node "$title" > /dev/null; then tap_text "$title"; sleep 8; dump; fi
  echo "::notice title=Reopened player::$(screen_text)"
  echo "::warning title=Player log::$(grep -iE 'ExoPlayer|trackplayer|MediaCodec|AudioTrack|PlaybackException|HttpDataSource' "$out/logcat.txt" | grep -iE 'error|exception|fail' | head -8 | tr '\n' ' ' | cut -c1-1500)"
  fail "Playback position did not advance."
fi

adb logcat -d > "$out/logcat.txt"
if [ -z "$(adb shell pidof "$pkg")" ] || grep -q "FATAL EXCEPTION" "$out/logcat.txt"; then
  fail "Shelf crashed during the check."
fi
echo "All Android checks passed."
