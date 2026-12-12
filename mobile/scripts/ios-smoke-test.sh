#!/usr/bin/env bash
# End-to-end check of the iPhone app on a booted iOS simulator, used by
# .github/workflows/ios.yml. It installs the app, then with Maestro (e2e/ios/*.yaml) signs
# in to a real Shelf server running on the Mac, plays the test audiobook while this script
# follows the listening position the app saves to the server, pauses and reopens it,
# reads the test EPUB and opens the full web app.
#
# Usage: ios-smoke-test.sh <app-dir> <out-dir> <server-url> <username> <password> <audiobook-title> <ebook-title> <server-url-from-mac>
set -uo pipefail
app=$1 out=$2 server=$3 username=$4 password=$5 title=$6 ebook=$7 api=$8
bundle=com.shelf-stream.shelf
flows="$(cd "$(dirname "$0")/../e2e/ios" && pwd)"
mkdir -p "$out"
# GitHub's Mac runners are slow to start Maestro's iOS driver (the default wait is too short).
export MAESTRO_DRIVER_STARTUP_TIMEOUT=${MAESTRO_DRIVER_STARTUP_TIMEOUT:-900000}
export MAESTRO_CLI_NO_ANALYTICS=1

note() {
  echo "::notice title=$1::$2"
  echo "[$1] $2"
}

fail() {
  xcrun simctl io booted screenshot "$out/failure.png" > /dev/null 2>&1
  echo "::error title=iOS check failed::$1"
  # Artifacts can't always be fetched, so print what's on screen and the app's own log.
  echo "--- On screen ---"
  maestro hierarchy 2> /dev/null | python3 -c '
import json, sys
def walk(node):
    attrs = node.get("attributes", {})
    for key in ("text", "accessibilityText", "resource-id"):
        if attrs.get(key):
            print(key + ": " + attrs[key])
    for child in node.get("children", []):
        walk(child)
try:
    walk(json.load(sys.stdin))
except Exception as error:
    print("(no hierarchy:", error, ")")
' | awk '!seen[$0]++' | head -80
  echo "--- Shelf's log lines from the simulator ---"
  xcrun simctl spawn booted log show --last 15m --style compact \
    --predicate 'process == "ShelfStreamMobile" AND NOT category CONTAINS "xctest" AND NOT subsystem BEGINSWITH "com.apple.xpc" AND NOT subsystem BEGINSWITH "com.apple.dt"' \
    2> /dev/null > "$out/app-log.txt"
  echo "($(wc -l < "$out/app-log.txt") lines; errors and the last lines follow)"
  grep -iE "error|fault|exception|javascript|react|RNTP|ATS|App Transport|NSURL|crash" "$out/app-log.txt" | tail -60
  tail -30 "$out/app-log.txt"
  echo "--- Maestro's report ---"
  cat "$out"/*.xml 2> /dev/null | grep -iE "failure|error" | cut -c1-1500 | head -20
  find "$out" -name "maestro.log" -exec tail -40 {} \; 2> /dev/null | cut -c1-400
  echo "--- Is Shelf running? ---"
  xcrun simctl spawn booted launchctl list 2> /dev/null | grep -i shelf || echo "No Shelf process."
  echo "--- Crash reports ---"
  find ~/Library/Logs/DiagnosticReports "$HOME/Library/Developer/CoreSimulator/Devices/$(xcrun simctl list devices booted | grep -oE '[0-9A-F-]{36}' | head -1)/data/Library/Logs" \
    -iname "*ShelfStream*" 2> /dev/null | head -3 | while read -r f; do echo "== $f"; head -80 "$f"; done
  exit 1
}

run_flow() {
  maestro test --no-ansi --format junit --output "$out/$1.xml" --debug-output "$out/maestro-$1" --test-output-dir "$out/screens" \
    -e OUT="$out" -e SERVER="$server" -e USERNAME="$username" -e PASSWORD="$password" \
    -e TITLE="$title" -e EBOOK="$ebook" "$flows/$1.yaml"
}

# Listening position (seconds into the whole book) the server has saved for a title.
token=$(curl -s -X POST "$api/api/auth/mobile/login" -H 'Content-Type: application/json' \
  -d "{\"username\":\"$username\",\"password\":\"$password\",\"deviceName\":\"ios smoke test\"}" |
  python3 -c 'import json,sys; print(json.load(sys.stdin)["token"])') || fail "Could not sign in to the test server."
saved_position() {
  curl -s "$api/api/books" -H "Authorization: Bearer $token" | python3 -c '
import json, sys
for book in json.load(sys.stdin)["books"]:
    if book["title"] == sys.argv[1]:
        progress = book.get("progress") or {}
        print(round((progress.get("percent") or 0) * (book.get("durationSeconds") or 0)))
        break
else:
    print(0)
' "$1"
}

xcrun simctl install booted "$app" || fail "The app did not install on the simulator."
note "1. Installed" "$(defaults read "$app/Info" CFBundleDisplayName) $(defaults read "$app/Info" CFBundleShortVersionString) ($bundle)"

run_flow 1-sign-in-and-play || fail "Signing in and starting \"$title\" failed (see the Maestro output above)."
note "2. Signed in and playing" "Signed in to $server, opened \"$title\" and pressed Play."

# Follow the position the app reports to the server (it syncs every 10 s) for about 3
# minutes: it must keep moving forward and carry on past the 84 s first track.
trace=""
last=0
stalled=0
for i in $(seq 1 36); do
  sleep 5
  pos=$(saved_position "$title")
  trace="$trace ${pos}s"
  if [ "$pos" -lt "$last" ]; then
    fail "The saved position went back from ${last}s to ${pos}s. Positions:$trace"
  fi
  if [ "$pos" -eq "$last" ]; then stalled=$((stalled + 1)); else stalled=0; fi
  if [ $stalled -ge 6 ]; then
    fail "Playback stopped moving at ${pos}s for 30 s. Positions:$trace"
  fi
  last=$pos
done
note "3. Kept playing" "Positions saved on the server every 5 s:$trace"
if [ "$last" -lt 120 ]; then
  fail "After about 3 minutes of playback the server only has ${last}s (it should be past the 84 s first track). Positions:$trace"
fi

run_flow 2-pause-and-reopen || fail "Pausing, closing and reopening \"$title\" failed."
after=$(saved_position "$title")
note "4. Paused and reopened" "Reopened on track 2 where it was left; the server has ${after}s."

run_flow 3-read-ebook || fail "Opening the EPUB \"$ebook\" in the reader failed."
note "5. Read an e-book" "\"$ebook\" opened in the in-app reader, which laid out its pages."

run_flow 4-full-shelf || fail "Opening Full Shelf (the web app) failed."
note "6. Full Shelf" "The web app opened inside the app and lists the library."

# Is Shelf still up? Look at what is on screen: its tab bar is there only while the app is
# running and in front (a crash drops back to the home screen). Asking the simulator for its
# process list was unreliable, so that is only printed here, for diagnosis.
screen=$(maestro hierarchy 2> /dev/null | tr -d '\n')
echo "Processes: $(ps -axo pid,command | grep -i 'ShelfStreamMobile' | grep -v grep | cut -c1-200 | head -3)"
if ! { grep -q '"Home"' <<< "$screen" && grep -q '"Audio"' <<< "$screen"; }; then
  fail "Shelf's tab bar is not on screen after the last flow (it may have crashed)."
fi
if ls ~/Library/Logs/DiagnosticReports/ 2> /dev/null | grep -qi "ShelfStreamMobile"; then
  fail "Shelf wrote a crash report during the check."
fi
echo "All iOS checks passed."
