#!/usr/bin/env bash
# Installs the APK on a running emulator, opens Shelf and checks that it starts
# without crashing. Used by .github/workflows/android.yml. Usage: android-smoke-test.sh <apk> <out-dir>
set -uo pipefail
apk=$1
out=$2
pkg=com.shelfstream.mobile
mkdir -p "$out"

adb install -r "$apk" || { echo "::error::The APK did not install."; exit 1; }
adb logcat -c
adb shell am start -W -n "$pkg/.MainActivity"
sleep 30

adb exec-out screencap -p > "$out/screen.png"
adb shell uiautomator dump /sdcard/ui.xml > /dev/null && adb pull /sdcard/ui.xml "$out/ui.xml" > /dev/null
adb logcat -d > "$out/logcat.txt"
adb logcat -d -b crash > "$out/crash.txt"

text=$(grep -o 'text="[^"]\+"' "$out/ui.xml" 2>/dev/null | sed 's/^text="//;s/"$//' | paste -sd '|' -)
echo "::notice title=Text on screen after launch::${text:-none}"

status=0
if [ -z "$(adb shell pidof "$pkg")" ]; then
  echo "::error::Shelf is not running 30 seconds after launch."
  status=1
fi
if grep -q -E "FATAL EXCEPTION|AndroidRuntime: Process: $pkg" "$out/crash.txt" "$out/logcat.txt"; then
  echo "::error::Shelf crashed: $(grep -m1 -A3 'FATAL EXCEPTION' "$out/crash.txt" "$out/logcat.txt" | tr '\n' ' ' | cut -c1-900)"
  status=1
fi
if grep -q -E "ReactNativeJS.*(Error|Invariant)|Unhandled JS Exception" "$out/logcat.txt"; then
  echo "::warning::JavaScript errors: $(grep -m3 -E 'ReactNativeJS.*(Error|Invariant)|Unhandled JS Exception' "$out/logcat.txt" | tr '\n' ' ' | cut -c1-900)"
fi
exit $status
