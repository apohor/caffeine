#!/bin/bash
# Checks a built Caffeine.app for what App Store validation rejects (adapted from Rivolt's check, which caught
# its first rejected uploads): the app icon (CFBundleIconName and a compiled 120x120 icon), iPhone-only
# UIDeviceFamily, and the privacy manifest (no tracking, the UserDefaults reason CA92.1).
# Used by ios-testflight.yml on the signed archive, before the upload.
#
# usage: check-app-store-basics.sh <path/to/Caffeine.app>
set -uo pipefail
app=$1
plist="$app/Info.plist"
pb() { /usr/libexec/PlistBuddy -c "Print :$1" "$plist" 2>/dev/null; }

fail=0
[ "$(pb CFBundleIcons:CFBundlePrimaryIcon:CFBundleIconName)" = AppIcon ] \
  || { echo "FAIL: CFBundleIcons.CFBundlePrimaryIcon.CFBundleIconName is not AppIcon"; fail=1; }
{ [ "$(pb UIDeviceFamily:0)" = 1 ] && ! pb UIDeviceFamily:1 >/dev/null; } \
  || { echo "FAIL: UIDeviceFamily is not iPhone-only"; fail=1; }
ls "$app"/AppIcon60x60@2x.png >/dev/null 2>&1 || { echo "FAIL: no compiled 120x120 icon (AppIcon60x60@2x.png)"; fail=1; }

m="$app/PrivacyInfo.xcprivacy"
if [ ! -f "$m" ]; then
  echo "FAIL: the app has no PrivacyInfo.xcprivacy"; fail=1
else
  plutil -lint "$m" >/dev/null || { echo "FAIL: PrivacyInfo.xcprivacy is not a valid plist"; fail=1; }
  [ "$(/usr/libexec/PlistBuddy -c "Print :NSPrivacyTracking" "$m" 2>/dev/null)" = false ] \
    || { echo "FAIL: PrivacyInfo.xcprivacy does not say NSPrivacyTracking false"; fail=1; }
  plutil -p "$m" | grep -q '"CA92.1"' || { echo "FAIL: the manifest lacks the UserDefaults reason CA92.1"; fail=1; }
fi

# What the build will ask for at first launch: printed so the log answers it.
for key in NSLocalNetworkUsageDescription NSBluetoothAlwaysUsageDescription CaffeineCoachURL CaffeinePrivacyURL; do
  echo "$key: $(pb "$key" || echo '(missing)')"
done

if [ "$fail" = 0 ]; then
  echo "App Store basics OK: icon name AppIcon, iPhone only, 120x120 icon present, privacy manifest"
  exit 0
fi
echo "--- $plist"
plutil -p "$plist" || true
echo "--- app bundle"
ls -la "$app" || true
exit 1
