#!/bin/sh
# Builds Margin.app (Release, Apple Silicon and Intel) and packs it into Margin.dmg with a SHA-256 file.
# Ad-hoc signed: Margin has no Apple Developer ID yet, so macOS warns on the first start.
#
#   Tools/build-release.sh [output folder]   # default: ./build
set -eu

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:-$ROOT/build}"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
DERIVED="${DERIVED_DATA:-$OUT/DerivedData}"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

# CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO leaves out get-task-allow, which would let other
# programs attach to Margin. STRIP_* and the prefix map keep the builder's folders out of the app.
xcodebuild -project "$ROOT/Margin.xcodeproj" -scheme Margin -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$DERIVED" ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO \
    CODE_SIGN_IDENTITY=- CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
    DEPLOYMENT_POSTPROCESSING=YES STRIP_INSTALLED_PRODUCT=YES STRIP_STYLE=all \
    OTHER_SWIFT_FLAGS="\$(inherited) -file-prefix-map $ROOT=/margin" \
    -quiet build

APP="$DERIVED/Build/Products/Release/Margin.app"
codesign --verify --deep --strict "$APP"
# Both the app and its Tor helper must run on either kind of Mac.
for BINARY in "$APP/Contents/MacOS/Margin" "$(find "$APP" -type f -name margin-tor)"; do
    case "$(lipo -archs "$BINARY")" in
        "arm64 x86_64" | "x86_64 arm64") ;;
        *) echo "Not universal: $BINARY" >&2; exit 1 ;;
    esac
done
ENTITLEMENTS="$(codesign -d --entitlements - "$APP" 2>/dev/null)"
case "$ENTITLEMENTS" in *get-task-allow*) echo "get-task-allow is still set" >&2; exit 1 ;; esac
case "$ENTITLEMENTS" in *app-sandbox*) ;; *) echo "App Sandbox is missing" >&2; exit 1 ;; esac
if grep -rqaF "$HOME/" "$APP"; then echo "The app contains your home folder's path" >&2; exit 1; fi

ditto "$APP" "$STAGE/Margin.app"
ln -s /Applications "$STAGE/Programme"
rm -f "$OUT/Margin.dmg"
hdiutil create -quiet -volname Margin -srcfolder "$STAGE" -fs HFS+ -format UDZO "$OUT/Margin.dmg"
hdiutil verify -quiet "$OUT/Margin.dmg"
(cd "$OUT" && shasum -a 256 Margin.dmg | tee Margin.dmg.sha256)
