#!/bin/zsh
# Builds the Release app, signs it ad-hoc, and packs it into a dmg with an Applications link.
# Output: build/release/Pyeobugi-<version>.dmg (build/ is gitignored).
# Usage: scripts/make-dmg.sh
set -euo pipefail

ROOT=${0:A:h:h}
OUT=$ROOT/build/release
APP=$OUT/DerivedData/Build/Products/Release/PyeobugiMac.app
cd "$ROOT"

STAGE=$(mktemp -d -t pyeobugi-dmg)

# Build signed ad-hoc ("-") without a team; xcodebuild adds the sandbox, camera and network entitlements from build settings
xcodebuild -project PyeobugiMac.xcodeproj -scheme PyeobugiMac -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$OUT/DerivedData" \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= build

# Ad-hoc counts as development signing, so Xcode also adds get-task-allow.
# Re-sign with the same entitlements minus that key, keeping the hardened runtime.
codesign -d --entitlements - --xml "$APP" > "$STAGE/app.entitlements" 2>/dev/null
/usr/libexec/PlistBuddy -c 'Delete :com.apple.security.get-task-allow' "$STAGE/app.entitlements" 2>/dev/null || true
codesign --force --sign - --options runtime --timestamp=none --entitlements "$STAGE/app.entitlements" "$APP"

# Fail if the signature, the hardened runtime or the required entitlements are wrong
codesign --verify --strict --verbose=2 "$APP"
INFO=$(codesign -dv "$APP" 2>&1)
[[ $INFO == *flags=*runtime* ]] || { echo "hardened runtime is off" >&2; exit 1; }
ENT=$(codesign -d --entitlements - --xml "$APP" 2>/dev/null)
for key in com.apple.security.app-sandbox com.apple.security.device.camera; do
  [[ $ENT == *$key* ]] || { echo "missing entitlement: $key" >&2; exit 1; }
done
[[ $ENT != *get-task-allow* ]] || { echo "get-task-allow must not be in a release build" >&2; exit 1; }

VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")
DMG=$OUT/Pyeobugi-$VERSION.dmg
mkdir "$STAGE/volume"
ditto "$APP" "$STAGE/volume/PyeobugiMac.app"
ln -s /Applications "$STAGE/volume/Applications"
hdiutil create -volname "펴부기 $VERSION" -srcfolder "$STAGE/volume" -format UDZO -ov "$DMG"
echo "$DMG"
