#!/usr/bin/env zsh
#
# Builds Steel Trading Desk (macOS, Debug), refreshes `/Applications/Steel Trading Desk.app`
# with a permanent ad-hoc macOS code signature (no 7-day iOS provisioning profile
# expiry on Mac), and launches it with credentials from `.env` in this repo's root.
#
# Supports BOTH full Xcode (`xcodebuild`) and standalone Apple Command Line Tools
# (`swiftc` compiling the exact `PBXSourcesBuildPhase` list from `project.pbxproj`).
#
# Usage:
#   ./scripts/run_local.sh                # build, install to /Applications, and launch with .env
#   ./scripts/run_local.sh --install-only # build and install to /Applications without launching

set -euo pipefail

INSTALL_ONLY=0
if [[ "${1:-}" == "--install-only" ]]; then
  INSTALL_ONLY=1
fi

SCRIPT_DIR="$(cd "$(dirname "${(%):-%x}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT_DIR"

if [[ -f .env ]]; then
  set -a
  source .env
  set +a
  echo "Loaded .env"
elif [[ "$INSTALL_ONLY" -eq 0 ]]; then
  echo "No .env found (copy .env.example to .env and fill it in first)." >&2
fi

DERIVED_DATA_PATH="/tmp/steel_build"
STAGE_APP="$DERIVED_DATA_PATH/Build/Products/Debug/Steel_Trading_Desk.app"
DEST_APP="/Applications/Steel Trading Desk.app"

mkdir -p "$DERIVED_DATA_PATH/Build/Products/Debug"

if xcode-select -p 2>/dev/null | grep -q "Xcode.app"; then
  echo "Building via xcodebuild..."
  xcodebuild \
    -project Steel_Trading_Desk.xcodeproj \
    -scheme Steel_Trading_Desk \
    -configuration Debug \
    -destination 'platform=macOS' \
    -derivedDataPath "$DERIVED_DATA_PATH" \
    CODE_SIGNING_ALLOWED=NO \
    build
else
  echo "Full Xcode.app not active; building native macOS app via CommandLineTools swiftc..."
  SOURCES_LIST="$DERIVED_DATA_PATH/swift_sources.txt"
  python3 - "$ROOT_DIR" "$SOURCES_LIST" <<'PY'
import os, re, sys
root, out_file = sys.argv[1], sys.argv[2]
pbx = open(os.path.join(root, "Steel_Trading_Desk.xcodeproj/project.pbxproj")).read()
m = re.search(r"/\* Begin PBXSourcesBuildPhase section \*/(.*?)/\* End PBXSourcesBuildPhase section \*/", pbx, re.S)
names = re.findall(r"/\* ([^*]+\.swift) in Sources \*/", m.group(1))
by_name = {}
for dp, _, files in os.walk(os.path.join(root, "Steel_Trading_Desk")):
    for f in files:
        if f.endswith(".swift"):
            by_name[f] = os.path.join(dp, f)
paths = [by_name[n] for n in names]
open(out_file, "w").write("\n".join(paths) + "\n")
PY

  rm -rf "$STAGE_APP"
  mkdir -p "$STAGE_APP/Contents/MacOS" "$STAGE_APP/Contents/Resources/Fonts"

  SDK_PATH="$(xcrun --sdk macosx --show-sdk-path)"
  swiftc \
    -D DEBUG \
    -O \
    -target arm64-apple-macosx14.0 \
    -sdk "$SDK_PATH" \
    -o "$STAGE_APP/Contents/MacOS/Steel_Trading_Desk" \
    @"$SOURCES_LIST"

  printf "APPL????" > "$STAGE_APP/Contents/PkgInfo"

  # Preserve compiled Assets.car / AppIcon.icns from prior /Applications bundle if present,
  # otherwise build AppIcon.icns from AppIcon.appiconset via sips/iconutil.
  if [[ -f "$DEST_APP/Contents/Resources/Assets.car" ]]; then
    cp "$DEST_APP/Contents/Resources/Assets.car" "$STAGE_APP/Contents/Resources/Assets.car"
  fi
  if [[ -f "$DEST_APP/Contents/Resources/AppIcon.icns" ]]; then
    cp "$DEST_APP/Contents/Resources/AppIcon.icns" "$STAGE_APP/Contents/Resources/AppIcon.icns"
  else
    ICONSET_DIR="$DERIVED_DATA_PATH/AppIcon.iconset"
    rm -rf "$ICONSET_DIR"
    mkdir -p "$ICONSET_DIR"
    SRC_ICON="$ROOT_DIR/Steel_Trading_Desk/Assets.xcassets/AppIcon.appiconset/icon-1024.png"
    if [[ -f "$SRC_ICON" ]]; then
      for sz in 16 32 128 256 512; do
        sips -z $sz $sz "$SRC_ICON" --out "$ICONSET_DIR/icon_${sz}x${sz}.png" >/dev/null
        sz2=$((sz * 2))
        sips -z $sz2 $sz2 "$SRC_ICON" --out "$ICONSET_DIR/icon_${sz}x${sz}@2x.png" >/dev/null
      done
      iconutil -c icns "$ICONSET_DIR" -o "$STAGE_APP/Contents/Resources/AppIcon.icns" || true
    fi
  fi

  cp "$ROOT_DIR"/Steel_Trading_Desk/Resources/Fonts/*.ttf "$STAGE_APP/Contents/Resources/"
  cp "$ROOT_DIR"/Steel_Trading_Desk/Resources/Fonts/*.ttf "$STAGE_APP/Contents/Resources/Fonts/"
  cp "$ROOT_DIR/Steel_Trading_Desk/PrivacyInfo.xcprivacy" "$STAGE_APP/Contents/Resources/"

  cat > "$STAGE_APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>ATSApplicationFontsPath</key>
	<string>.</string>
	<key>CFBundleDevelopmentRegion</key>
	<string>en</string>
	<key>CFBundleDisplayName</key>
	<string>Steel Desk</string>
	<key>CFBundleExecutable</key>
	<string>Steel_Trading_Desk</string>
	<key>CFBundleIconFile</key>
	<string>AppIcon</string>
	<key>CFBundleIconName</key>
	<string>AppIcon</string>
	<key>CFBundleIdentifier</key>
	<string>app.mdrn.steel</string>
	<key>CFBundleInfoDictionaryVersion</key>
	<string>6.0</string>
	<key>CFBundleName</key>
	<string>Steel_Trading_Desk</string>
	<key>CFBundlePackageType</key>
	<string>APPL</string>
	<key>CFBundleShortVersionString</key>
	<string>1.1</string>
	<key>CFBundleSupportedPlatforms</key>
	<array>
		<string>MacOSX</string>
	</array>
	<key>CFBundleURLTypes</key>
	<array>
		<dict>
			<key>CFBundleURLName</key>
			<string>app.mdrn.steel</string>
			<key>CFBundleURLSchemes</key>
			<array>
				<string>steeltradingdesk</string>
			</array>
		</dict>
	</array>
	<key>CFBundleVersion</key>
	<string>2</string>
	<key>LSApplicationCategoryType</key>
	<string>public.app-category.finance</string>
	<key>LSMinimumSystemVersion</key>
	<string>14.0</string>
	<key>NSHighResolutionCapable</key>
	<true/>
	<key>NSNotificationsUsageDescription</key>
	<string>Steel Trading Desk uses notifications only for alerts you enable inside the app.</string>
	<key>NSUserNotificationAlertStyle</key>
	<string>alert</string>
	<key>UIAppFonts</key>
	<array>
		<string>Fonts/IBMPlexSans-Regular.ttf</string>
		<string>Fonts/IBMPlexSans-SemiBold.ttf</string>
		<string>Fonts/IBMPlexSans_Condensed-Bold.ttf</string>
		<string>Fonts/IBMPlexMono-Regular.ttf</string>
		<string>Fonts/IBMPlexMono-SemiBold.ttf</string>
	</array>
</dict>
</plist>
PLIST
fi

# Strip any iOS/provisioning-gated `embedded.provisionprofile` so macOS never
# enforces a 7-day free-developer signature expiration on this Mac.
rm -f "$STAGE_APP/Contents/embedded.provisionprofile"
codesign --force --deep --sign - "$STAGE_APP"

if [[ -w "/Applications" ]]; then
  pkill -f "Steel_Trading_Desk" 2>/dev/null || true
  pkill -f "Steel Desk Debug" 2>/dev/null || true
  rm -rf "$HOME/Applications/Steel Desk Debug.app"
  rm -rf "$DEST_APP"
  cp -R "$STAGE_APP" "$DEST_APP"
  xattr -cr "$DEST_APP" 2>/dev/null || true
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$DEST_APP" 2>/dev/null || true
  echo "Installed permanent zero-expiry Mac build -> $DEST_APP"
  BINARY_PATH="$DEST_APP/Contents/MacOS/Steel_Trading_Desk"
else
  BINARY_PATH="$STAGE_APP/Contents/MacOS/Steel_Trading_Desk"
fi

if [[ "$INSTALL_ONLY" -eq 1 ]]; then
  codesign --verify --deep --strict "$DEST_APP"
  echo "Verified code signature on $DEST_APP (no 7-day provisioning limit)."
  exit 0
fi

pkill -f "$BINARY_PATH" 2>/dev/null || true
sleep 1

echo "Launching with SCHWAB_APP_KEY=${SCHWAB_APP_KEY:+set} SCHWAB_APP_SECRET=${SCHWAB_APP_SECRET:+set}"
exec "$BINARY_PATH"
