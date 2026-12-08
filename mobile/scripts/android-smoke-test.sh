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

source "$(dirname "$0")/android-test-lib.sh"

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
wait_for "Track 1 of 2" 45 || fail "The player did not open for \"$title\"."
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
wait_for "Track 1 of 2" 45 || fail "Reopening \"$title\" with saved progress did not show the player."
sleep 3
dump
shot reopened
echo "::notice title=10. Reopened with progress::$(screen_text)"
adb shell input keyevent KEYCODE_BACK
wait_for "$title" 15 || fail "Back did not return to the audiobook list after reopening."

adb logcat -d > "$out/logcat.txt"
if [ -z "$(adb shell pidof "$pkg")" ] || grep -q "FATAL EXCEPTION" "$out/logcat.txt"; then
  fail "Shelf crashed during the check."
fi
echo "All Android checks passed."
