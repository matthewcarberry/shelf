#!/usr/bin/env bash
# End-to-end check of in-app updates, run after android-smoke-test.sh on the same emulator
# (so Shelf is already signed in). It installs a copy of this build that reports an old
# version (0.0.1), so the app offers the latest GitHub release. The check then does what a
# person would: More > Check, Update, allow "Install unknown apps", confirm Android's
# update prompt, and finally checks that Android now has the release's version installed
# and that Shelf still opens signed in.
#
# Usage: android-update-test.sh <old-version-apk> <out-dir> <latest-release-version>
set -uo pipefail
apk=$1 out=$2 latest=$3
pkg=com.shelfstream.mobile
mkdir -p "$out"
step=100

source "$(dirname "$0")/android-test-lib.sh"

installed_version() {
  adb shell dumpsys package "$pkg" | grep -m1 -o 'versionName=[^ ]*' | cut -d= -f2 | tr -d '\r'
}

focused() {
  adb shell dumpsys window | grep -m1 -E 'mCurrentFocus|mFocusedApp' | tr -d '\r'
}

# Prints the centre of the first node labelled $1 that belongs to Android's package
# installer (Shelf's own banner has buttons with the same words).
find_installer_node() {
  python3 - "$out/ui.xml" "$1" <<'PY'
import re, sys
import xml.etree.ElementTree as ET
try:
    nodes = list(ET.parse(sys.argv[1]).iter("node"))
except Exception:
    sys.exit(1)
for n in nodes:
    if "packageinstaller" in (n.get("package") or "") and (n.get("text") or "").strip().lower() == sys.argv[2].lower():
        x1, y1, x2, y2 = map(int, re.findall(r"\d+", n.get("bounds")))
        print((x1 + x2) // 2, (y1 + y2) // 2)
        sys.exit(0)
sys.exit(1)
PY
}

# 1. Install the copy that says it is 0.0.1, keeping the signed-in data.
adb install -r "$apk" > /dev/null || { echo "::error::The old-version APK did not install."; exit 1; }
[ "$(installed_version)" = "0.0.1" ] || fail "The test copy reports version $(installed_version), not 0.0.1."
adb logcat -c
adb shell am start -W -n "$pkg/.MainActivity" > /dev/null
wait_for "More" 60 || fail "Shelf did not open on its home screen."
note "U1. Old version installed" "Android reports Shelf $(installed_version); the latest release is $latest."

# 2. More > Check finds the latest release.
tap_text "More"
sleep 2
dump
if ! find_node "Shelf $latest is available" > /dev/null; then
  wait_for "Check" 20 || fail "The More tab has no app update row."
  shot more-update-row
  tap_text "Check"
fi
wait_for "Shelf $latest is available" 60 || fail "Checking did not offer Shelf $latest."
shot update-offered
note "U2. Update offered" "$(screen_text)"

# 3. Update downloads the APK, then Android asks to allow installs from Shelf.
tap_text "Update"
deadline=$((SECONDS + 300))
permission=""
while [ $SECONDS -lt $deadline ]; do
  dump
  if find_node "Allow from this source" > /dev/null; then permission=yes; break; fi
  if find_installer_node "Update" > /dev/null || find_installer_node "Install" > /dev/null; then break; fi
  if find_node "Update failed" > /dev/null; then fail "The update failed in the app."; fi
  sleep 3
done
[ $SECONDS -lt $deadline ] || fail "After 5 minutes the download had not finished (no permission page or installer)."
if [ -n "$permission" ]; then
  shot install-permission
  note "U3. Permission page" "$(screen_text)"
  tap_text "Allow from this source"
  sleep 2
  adb shell input keyevent KEYCODE_BACK
  sleep 4
  # Android may restart Shelf after the permission changes; open it again if it is gone.
  if ! focused | grep -q -E "$pkg|packageinstaller"; then
    adb shell am start -n "$pkg/.MainActivity" > /dev/null
  fi
fi

# 4. Android's own prompt: confirm the update.
deadline=$((SECONDS + 90))
xy=""
while [ $SECONDS -lt $deadline ]; do
  dump
  xy=$(find_installer_node "Update" || find_installer_node "Install") && break
  xy=""
  find_node "Update failed" > /dev/null && fail "The app could not start the install."
  sleep 3
done
[ -n "$xy" ] || fail "Android's update prompt did not appear. Focus: $(focused)"
shot installer-prompt
note "U4. Android installer" "$(screen_text)"
adb shell input tap $xy

# 5. Android installs the release over the test copy.
deadline=$((SECONDS + 120))
while [ $SECONDS -lt $deadline ]; do
  [ "$(installed_version)" = "$latest" ] && break
  sleep 3
done
shot after-install
[ "$(installed_version)" = "$latest" ] || fail "After confirming, Android still reports Shelf $(installed_version), not $latest."
note "U5. Updated" "Android now reports Shelf $(installed_version), installed from the GitHub release."

# 6. The updated app opens and is still signed in.
adb shell am force-stop "$pkg"
adb shell am start -W -n "$pkg/.MainActivity" > /dev/null
wait_for "Audio" 60 || fail "The updated Shelf did not open signed in."
shot updated-app
note "U6. Still signed in" "$(screen_text)"
echo "In-app update check passed."
