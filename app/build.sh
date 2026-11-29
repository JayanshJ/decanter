#!/bin/bash
# Builds the app in release mode and assembles build/<APP_NAME>.app.
#
#   ./build.sh                  app only; Wine is found at runtime (see Settings)
#   ./build.sh --link-runtime   put a symbolic link to ../runtime/wine inside the app (fast, for this Mac)
#   ./build.sh --copy-runtime   copy ../runtime/wine into the app (self-contained, ~850 MB)
#   ./build.sh --runtime <dir>  use another Wine folder with --link-runtime / --copy-runtime
#   ./build.sh --skip-tests     do not run the unit tests first
set -euo pipefail

# The name lives here and in Sources/DecanterCore/AppInfo.swift.
APP_NAME="Decanter"
BUNDLE_ID="app.decanter.Decanter"
VERSION="1.0.0"
MIN_MACOS="14.0"

HERE="$(cd "$(dirname "$0")" && pwd)"
cd "$HERE"

RUNTIME_MODE="none"
RUNTIME_SRC="$HERE/../runtime/wine"
RUN_TESTS=1
while [[ $# -gt 0 ]]; do
    case "$1" in
        --link-runtime) RUNTIME_MODE="link" ;;
        --copy-runtime) RUNTIME_MODE="copy" ;;
        --runtime) shift; RUNTIME_SRC="$1" ;;
        --skip-tests) RUN_TESTS=0 ;;
        -h|--help) sed -n '2,9p' "$0"; exit 0 ;;
        *) echo "Unknown option: $1" >&2; exit 64 ;;
    esac
    shift
done

if [[ $RUN_TESTS == 1 ]]; then
    echo "==> Running unit tests"
    swift test 2>&1 | { grep -E "Executed [0-9]+ tests|error:" || true; } | tail -n 3
fi

echo "==> swift build -c release"
swift build -c release
BIN="$(swift build -c release --show-bin-path)/$APP_NAME"

APP="$HERE/build/$APP_NAME.app"
echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/$APP_NAME"

# Icon: drawn by the app itself, then packed with iconutil.
ICON_TMP="$(mktemp -d)"
"$BIN" --render-icon "$ICON_TMP" >/dev/null
iconutil -c icns "$ICON_TMP/AppIcon.iconset" -o "$APP/Contents/Resources/AppIcon.icns"
rm -rf "$ICON_TMP"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleExecutable</key><string>$APP_NAME</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>$APP_NAME</string>
    <key>CFBundleDisplayName</key><string>$APP_NAME</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>LSMinimumSystemVersion</key><string>$MIN_MACOS</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSSupportsAutomaticGraphicsSwitching</key><true/>
    <key>NSHumanReadableCopyright</key><string>Made with $APP_NAME.</string>
</dict>
</plist>
PLIST
printf 'APPL????' > "$APP/Contents/PkgInfo"

case "$RUNTIME_MODE" in
    link|copy)
        if [[ ! -x "$RUNTIME_SRC/bin/wine" ]]; then
            echo "No Wine runtime at $RUNTIME_SRC (expected bin/wine)" >&2
            exit 1
        fi
        RUNTIME_ABS="$(cd "$RUNTIME_SRC" && pwd)"
        if [[ $RUNTIME_MODE == link ]]; then
            echo "==> Linking Wine runtime: $RUNTIME_ABS"
            ln -s "$RUNTIME_ABS" "$APP/Contents/Resources/wine"
        else
            echo "==> Copying Wine runtime (this takes a while): $RUNTIME_ABS"
            # ditto keeps symbolic links (bin/wineboot -> wine, library versions) as links.
            ditto "$RUNTIME_ABS" "$APP/Contents/Resources/wine"
        fi
        ;;
esac

echo "==> Signing (ad-hoc)"
if [[ $RUNTIME_MODE == link ]]; then
    # A link that leaves the bundle can't be sealed; sign the executable and bundle shallowly.
    codesign --force --sign - --identifier "$BUNDLE_ID" "$APP/Contents/MacOS/$APP_NAME"
    codesign --force --sign - --identifier "$BUNDLE_ID" "$APP" 2>/dev/null \
        || echo "    (bundle seal skipped because of the linked runtime; the executable is signed)"
    codesign --verify --verbose=1 "$APP/Contents/MacOS/$APP_NAME"
else
    codesign --force --sign - --identifier "$BUNDLE_ID" "$APP"
    codesign --verify --verbose=1 "$APP"
fi

echo "==> Checking the built app"
env -u DECANTER_WINE_ROOT "$APP/Contents/MacOS/$APP_NAME" --check || true
echo "==> Done: $APP"
