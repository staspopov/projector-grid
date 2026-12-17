#!/bin/bash
set -euo pipefail

verify_app() {
  local app="$1"
  info="$app/Contents/Info.plist"
  plist=/usr/libexec/PlistBuddy
  executable="$("$plist" -c 'Print :CFBundleExecutable' "$info")"
  test "$executable" = "Projector Control Beta"
  test "$(lipo -archs "$app/Contents/MacOS/$executable")" = arm64
  test "$(lipo -archs "$app/Contents/Frameworks/App.framework/App")" = arm64
  version="$("$plist" -c 'Print :CFBundleShortVersionString' "$info")"
  build="$("$plist" -c 'Print :CFBundleVersion' "$info")"
  test "$version-beta.$build" = "$PROJECTOR_GRID_BETA"
  test "$("$plist" -c 'Print :CFBundleIdentifier' "$info")" = io.github.staspopov.projectorcontrol.beta
  test "$("$plist" -c 'Print :CFBundleName' "$info")" = "Projector Control Beta"
  test "$("$plist" -c 'Print :CFBundleDisplayName' "$info")" = "Projector Control Beta"
  icon="$("$plist" -c 'Print :CFBundleIconFile' "$info")"
  test "${icon%.icns}" = AppIconBeta
  test -s "$app/Contents/Resources/AppIconBeta.icns"
  description="$("$plist" -c 'Print :NSLocalNetworkUsageDescription' "$info")"
  test -n "$description"
  codesign --verify --deep --strict --verbose=2 "$app"
  codesign --display --entitlements - --xml "$app" > "$RUNNER_TEMP/signed.plist"
  plutil -lint "$RUNNER_TEMP/signed.plist"
  for key in app-sandbox network.client network.server files.user-selected.read-write files.bookmarks.app-scope; do
    test "$("$plist" -c "Print :com.apple.security.$key" "$RUNNER_TEMP/signed.plist")" = true
  done
}

app="build/macos/Build/Products/Release/Projector Control Beta.app"
verify_app "$app"
mkdir staging dist
ditto "$app" "staging/$(basename "$app")"
ln -s /Applications staging/Applications
if [[ $1 == internal ]]; then
  dmg="ProjectorControl-test-macOS-arm64-$PROJECTOR_GRID_BETA-$BUILD_ID.dmg"
else
  test "$1" = release
  dmg="ProjectorControl_${PROJECTOR_GRID_BETA}_macos-arm64.dmg"
fi
hdiutil create -volname "Projector Control Beta" -srcfolder staging -fs HFS+ -format UDZO "dist/$dmg"
cd dist
hdiutil verify "$dmg"
mount="$(mktemp -d "$RUNNER_TEMP/beta.XXXXXX")"
hdiutil attach -readonly -nobrowse -mountpoint "$mount" "$dmg"
trap 'hdiutil detach "$mount"' EXIT
test "$(readlink "$mount/Applications")" = /Applications
verify_app "$mount/Projector Control Beta.app"
shasum -a 256 "$dmg" > SHA256SUMS.txt
shasum -a 256 -c SHA256SUMS.txt
stat -f '%N (%z bytes)' "$dmg" | tee -a "$GITHUB_STEP_SUMMARY"
cat SHA256SUMS.txt | tee -a "$GITHUB_STEP_SUMMARY"
