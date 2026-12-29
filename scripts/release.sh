#!/bin/bash
# Builds the file that other people download: build/release/Thumbdesk-<version>.dmg
# Usage: scripts/release.sh            Checked by Apple, ready to share.
#        scripts/release.sh --local    Without Apple's check, only to try the installer here.
#
# Log in once before the first release. The password goes into your Keychain, never into a file:
#   xcrun notarytool store-credentials thumbdesk
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/env.sh
profile=thumbdesk
local=${1:-}
out=build/release
app="$out/disk/Thumbdesk.app"
volume=/Volumes/Thumbdesk

if [[ "$local" != "--local" ]] && ! xcrun notarytool history --keychain-profile "$profile" >/dev/null 2>&1; then
  echo "Apple login is missing or does not work. Run: xcrun notarytool store-credentials $profile" >&2
  exit 1
fi
if [[ "$local" != "--local" && -n "$(git status --porcelain)" ]]; then
  echo "Commit your changes first, so this version can be built again." >&2
  exit 1
fi
[[ ! -e "$volume" ]] || { echo "Eject the Thumbdesk disk in Finder first." >&2; exit 1; }

scripts/build.sh Release
rm -rf "$out"
mkdir -p "$out/disk"
ditto build/DerivedData/Build/Products/Release/Thumbdesk.app "$app"
identity=$(codesign -dvv "$app" 2>&1 | sed -n 's/^Authority=\(Developer ID Application: .*\)$/\1/p')
[[ -n "$identity" ]] || { echo "Sharing needs a Developer ID Application certificate." >&2; exit 1; }
if codesign -d --entitlements - "$app" 2>/dev/null | grep -q get-task-allow; then
  echo "This build lets other programs attach to it, so it must not be shared." >&2
  exit 1
fi
version=$(defaults read "$PWD/$app/Contents/Info" CFBundleShortVersionString)
dmg="$out/Thumbdesk-$version.dmg"

# Sends a file to Apple and waits. On a refusal, shows Apple's reasons.
check() {
  local result id
  result=$(xcrun notarytool submit "$1" --keychain-profile "$profile" --wait --output-format json) || true
  id=$(plutil -extract id raw -o - - <<<"$result" 2>/dev/null || true)
  if [[ "$(plutil -extract status raw -o - - <<<"$result" 2>/dev/null)" != "Accepted" ]]; then
    echo "Apple did not accept $1: $result" >&2
    [[ -z "$id" ]] || xcrun notarytool log "$id" --keychain-profile "$profile" >&2
    exit 1
  fi
}

if [[ "$local" != "--local" ]]; then
  echo "Apple is checking the app. This can take a few minutes."
  ditto -c -k --keepParent "$app" "$out/app.zip"
  check "$out/app.zip"
  rm "$out/app.zip"
  # Attached to the app, the result also counts without internet.
  xcrun stapler staple -q "$app"
fi

ln -s /Applications "$out/disk/Applications"
mkdir "$out/disk/.background"
cp Design/installer.tiff "$out/disk/.background/"
hdiutil create -quiet -volname Thumbdesk -srcfolder "$out/disk" -fs HFS+ -format UDRW "$out/draft.dmg"
hdiutil attach -quiet -noautoopen "$out/draft.dmg"
trap 'hdiutil detach -quiet -force "$volume" 2>/dev/null || true' EXIT
osascript >/dev/null <<'SCRIPT'
tell application "Finder" to tell disk "Thumbdesk"
  open
  tell container window
    set current view to icon view
    set toolbar visible to false
    set statusbar visible to false
    set bounds to {300, 200, 900, 608}
  end tell
  set look to icon view options of container window
  set arrangement of look to not arranged
  set icon size of look to 112
  set text size of look to 13
  set background picture of look to file ".background:installer.tiff"
  set position of item "Thumbdesk.app" to {150, 190}
  set position of item "Applications" to {450, 190}
  update without registering applications
  delay 2
  close
end tell
SCRIPT
[[ -f "$volume/.DS_Store" ]] || { echo "Finder did not save the look of the installer." >&2; exit 1; }
sync
hdiutil detach -quiet "$volume"
trap - EXIT
hdiutil convert -quiet "$out/draft.dmg" -format UDZO -o "$dmg"
rm -rf "$out/draft.dmg" "$out/disk"
codesign --sign "$identity" --timestamp "$dmg"

if [[ "$local" != "--local" ]]; then
  echo "Apple is checking the download."
  check "$dmg"
  xcrun stapler staple -q "$dmg"
  spctl --assess --type open --context context:primary-signature "$dmg"
fi
echo "Built $dmg"
