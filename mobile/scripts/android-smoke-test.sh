#!/usr/bin/env bash
# End-to-end check of the Android APK on a running emulator, used by
# .github/workflows/android.yml. It installs the APK, signs in to a real Shelf server
# (the workflow starts one on the runner, reachable from the emulator at 10.0.2.2),
# opens the Audio tab, opens the test audiobook and plays it with the native player.
#
# Usage: android-smoke-test.sh <apk> <out-dir> <server-url> <username> <password> <audiobook-title> <server-url-from-runner>
set -uo pipefail
apk=$1 out=$2 server=$3 username=$4 password=$5 title=$6 api=$7
pkg=com.shelfstream.mobile
mkdir -p "$out"
step=0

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
  grep -iE "ExoPlayer|TrackPlayer|Media3|MediaSession|HttpDataSource|CacheDataSource|PlaybackException|AudioTrack|ReactNativeJS|Shelf" "$out/logcat.txt" | grep -vE "chatty|AccessibilityNodeInfoDumper" | tail -300
  echo "::endgroup::"
}

fail() {
  dump
  shot failure
  adb logcat -d > "$out/logcat.txt"
  player_log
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
wait_for "Track 1 of 3" 45 || fail "The player did not open for \"$title\"."
sleep 3
dump
shot player
echo "::notice title=4. Player opened::$(screen_text)"
play_xy=$(find_node "Play") || fail "The player has no Play button."
adb shell input tap $play_xy
sleep 6
if ! adb shell dumpsys media_session | grep -q -E "state=PlaybackState \{state=(PLAYING|3)"; then
  fail "The audiobook is not playing (no PLAYING media session for Shelf)."
fi
echo "::notice title=5. Playing::Android reports Shelf's media session as PLAYING."

# Keep playing for a while and follow the media session: the track must not change and
# the position must keep moving forward (real books once jumped tracks and restarted).
session_state() {
  adb shell dumpsys media_session > "$out/session.txt"
  python3 - "$out/session.txt" "$(adb shell cat /proc/uptime | cut -d' ' -f1)" <<'PY'
import re, sys
text = open(sys.argv[1]).read()
uptime_ms = float(sys.argv[2]) * 1000
block = text[text.find("com.shelfstream.mobile"):]
state = re.search(r"state=PlaybackState \{state=(\w+)(?:\(\d+\))?, position=(-?\d+), buffered position=-?\d+, speed=([\d.]+), updated=(\d+)", block)
title = re.search(r"description=([^,\n]*)", block)
if not state:
    print("none 0 ?")
    sys.exit()
name, pos, speed, updated = state.group(1), int(state.group(2)), float(state.group(3)), int(state.group(4))
if name in ("PLAYING", "3"):
    pos += max(0, uptime_ms - updated) * speed
print(name, round(pos / 1000), (title.group(1).strip() if title else "?").replace(" ", "_"))
PY
}
first_title=""
last_title=""
last_pos=-1
trace=""
for i in $(seq 1 60); do
  read -r st pos ttl <<< "$(session_state)"
  trace="$trace $st:${pos}s:$ttl"
  [ -z "$first_title" ] && first_title=$ttl
  if [ -n "$last_title" ] && [ "$ttl" != "$last_title" ]; then
    # Only the natural end of the 84 s first track may change the track.
    if [ "$last_title" != "$first_title" ] || [ "$last_pos" -lt 78 ]; then
      fail "Playback jumped from \"$last_title\" to \"$ttl\" at ${last_pos}s. Trace:$trace"
    fi
  elif [ "$pos" -lt "$last_pos" ]; then
    fail "Playback went back from ${last_pos}s to ${pos}s. Trace:$trace"
  fi
  if [ "$st" != "PLAYING" ] && [ "$st" != "3" ]; then
    fail "Playback stopped (state $st) after ${last_pos}s. Trace:$trace"
  fi
  last_title=$ttl
  last_pos=$pos
  sleep 3
done
echo "::notice title=5b. Kept playing::$trace"
if [ "$last_title" = "$first_title" ]; then
  fail "After about 3 minutes it never moved on from the 84 s first track. Trace:$trace"
fi


# While it plays, the elapsed-time label should keep changing the picture on screen.
adb exec-out screencap -p > "$out/playing-a.png"
sleep 3
adb exec-out screencap -p > "$out/playing-b.png"
if cmp -s "$out/playing-a.png" "$out/playing-b.png"; then
  fail "The player screen did not change while playing."
fi
echo "::notice title=6. Screen updates::The player screen keeps changing while the audiobook plays."
sleep 4

# Pause with the on-screen button; the screen goes still, so it can be read again.
adb shell input tap $play_xy
sleep 3
wait_for "Play" 15 || fail "The Pause button did not turn back into Play."
shot paused
elapsed=$(screen_text | tr '|' '\n' | grep -m1 -E '^[0-9]+:[0-9]{2}$' | awk -F: '{print $1 * 60 + $2}')
echo "::notice title=7. Paused::Elapsed ${elapsed:-?}s. Screen: $(screen_text)"
if [ -z "$elapsed" ] || [ "$elapsed" -lt 8 ]; then
  fail "After about 13 seconds of playback the player shows ${elapsed:-no} elapsed seconds."
fi

# 5. The app saves the position to the server (every 10 s and on pause).
sleep 3
token=$(curl -s -X POST "$api/api/auth/mobile/login" -H 'Content-Type: application/json' \
  -d "{\"username\":\"$username\",\"password\":\"$password\",\"deviceName\":\"smoke test\"}" |
  python3 -c 'import json,sys; print(json.load(sys.stdin)["token"])')
saved=$(curl -s "$api/api/books" -H "Authorization: Bearer $token" | python3 -c '
import json, sys
title = sys.argv[1]
for book in json.load(sys.stdin)["books"]:
    if book["title"] == title:
        # The book list carries progress as a fraction of the whole book.
        progress = book.get("progress") or {}
        print(round((progress.get("percent") or 0) * (book.get("durationSeconds") or 0)))
        # Real books have covers; a cover once crashed the player, so the test book needs one.
        if not book.get("coverUrl"):
            print("no-cover")
        break
' "$title")
echo "::notice title=8. Saved on the server::Position the server has for \"$title\": ${saved:-none} s (screen showed ${elapsed}s)."
if echo "$saved" | grep -q "no-cover"; then
  fail "The test audiobook has no cover, so the cover path is not being tested."
fi
saved=$(echo "$saved" | head -1)
if [ -z "$saved" ] || [ "$saved" -lt 5 ]; then
  fail "The server did not receive the listening position."
fi

# 6. Back closes the player instead of leaving Shelf.
adb shell input keyevent KEYCODE_BACK
wait_for "$title" 15 || fail "Back did not return to the audiobook list."
echo "::notice title=9. Back button::$(screen_text)"

# 7. Open it again: now it has saved progress, like the books people actually listen to.
tap_text "$title"
wait_for "Track 2 of 3" 45 || fail "Reopening \"$title\" with saved progress did not show the player."
sleep 3
dump
shot reopened
echo "::notice title=10. Reopened with progress::$(screen_text)"
resumed=$(screen_text | tr '|' '\n' | grep -m1 -E '^[0-9]+:[0-9]{2}$' | awk -F: '{print $1 * 60 + $2}')
if [ -z "$resumed" ] || [ "$resumed" -lt $((elapsed - 5)) ]; then
  fail "Reopening \"$title\" started at ${resumed:-?}s instead of where it was left (${elapsed}s)."
fi
adb shell input keyevent KEYCODE_BACK
wait_for "$title" 15 || fail "Back did not return to the audiobook list after reopening."

adb logcat -d > "$out/logcat.txt"
if [ -z "$(adb shell pidof "$pkg")" ] || grep -q "FATAL EXCEPTION" "$out/logcat.txt"; then
  fail "Shelf crashed during the check."
fi
player_log
echo "All Android checks passed."
