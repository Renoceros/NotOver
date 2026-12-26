#!/usr/bin/env bash
set -euo pipefail

# Packages NotOverApp + notover CLI into a signed native macOS .app bundle:
# Output: build/NotOver.app

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

if [[ -z "${DEVELOPER_DIR:-}" && -d "/Applications/Xcode.app/Contents/Developer" ]]; then
  export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
fi

APP_VERSION="${1:-0.3.0-m1}"
APP_BUILD="${2:-1}"
SIGN_IDENTITY="${NOTOVER_SIGN_IDENTITY:--}"
APP_NAME="NotOver"
APP_BUNDLE="$REPO_ROOT/build/${APP_NAME}.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
FRAMEWORKS_DIR="$CONTENTS_DIR/Frameworks"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

if [[ "$SIGN_IDENTITY" == "auto" ]]; then
  SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Developer ID Application:[^"]*\)".*/\1/p' | head -n 1 || true)"
  if [[ -z "$SIGN_IDENTITY" ]]; then
    SIGN_IDENTITY="-"
  fi
fi

echo "[BUNDLE] Building optimized Swift 6 release products..."
swift build --configuration release

BIN_DIR="$(swift build --configuration release --show-bin-path)"

rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$FRAMEWORKS_DIR" "$RESOURCES_DIR"

cp "$BIN_DIR/NotOverApp" "$MACOS_DIR/NotOverApp"
cp "$BIN_DIR/notover" "$MACOS_DIR/notover"

SPARKLE_FW="$(find "$REPO_ROOT/.build/artifacts" -type d -path "*/Sparkle.xcframework/macos-arm64_x86_64/Sparkle.framework" | head -n 1 || true)"
if [[ -n "$SPARKLE_FW" && -d "$SPARKLE_FW" ]]; then
  ditto "$SPARKLE_FW" "$FRAMEWORKS_DIR/Sparkle.framework"
  if ! otool -l "$MACOS_DIR/NotOverApp" | grep -q "@executable_path/../Frameworks"; then
    install_name_tool -add_rpath "@executable_path/../Frameworks" "$MACOS_DIR/NotOverApp"
  fi
else
  echo "[WARN] Sparkle.framework not found under .build/artifacts; updater framework omitted."
fi

SPARKLE_FEED_URL="${NOTOVER_SU_FEED_URL:-https://github.com/Renoceros/NotOver/releases/latest/download/appcast.xml}"
SPARKLE_PUBLIC_KEY="${NOTOVER_SPARKLE_PUBLIC_KEY:-}"
if [[ -z "$SPARKLE_PUBLIC_KEY" ]]; then
  GEN_KEYS_BIN="$(find "$REPO_ROOT/.build/artifacts" -type f -path "*/Sparkle/bin/generate_keys" | head -n 1 || true)"
  if [[ -n "$GEN_KEYS_BIN" && -x "$GEN_KEYS_BIN" ]]; then
    SPARKLE_PUBLIC_KEY="$("$GEN_KEYS_BIN" -p 2>/dev/null | tail -n 1 | tr -d '[:space:]' || true)"
  fi
fi
if [[ -z "$SPARKLE_PUBLIC_KEY" ]]; then
  # Public Ed25519 verification key for NotOver's Sparkle 2 appcast releases (safe to publish).
  SPARKLE_PUBLIC_KEY="frx4K+dGR9rbshyogAkNBuIY7nEM/9EYN3KAUUy0A58="
fi
cp "$REPO_ROOT/contracts/entitlements.RuntimeHost.plist" "$RESOURCES_DIR/entitlements.RuntimeHost.plist"
cp "$REPO_ROOT/Sources/NotOverApp/Resources/NotOverLogo.png" "$RESOURCES_DIR/NotOverLogo.png"
if [[ -f "$REPO_ROOT/Sources/NotOverApp/Resources/NotOverLogoDark.png" ]]; then
  cp "$REPO_ROOT/Sources/NotOverApp/Resources/NotOverLogoDark.png" "$RESOURCES_DIR/NotOverLogoDark.png"
fi

if [[ -x "$REPO_ROOT/engine-recipes/steam-shim/build-steam-shim.sh" ]] && \
   [[ -x "$REPO_ROOT/.toolchains/llvm-mingw/bin/x86_64-w64-mingw32-clang" || -n "$(command -v x86_64-w64-mingw32-clang 2>/dev/null || true)" ]]; then
  "$REPO_ROOT/engine-recipes/steam-shim/build-steam-shim.sh" >/dev/null || true
fi

STEAM_SHIM_SRC="${NOTOVER_HOME:-$HOME/Library/Application Support/NotOver}/SteamShim"
if [[ -f "$STEAM_SHIM_SRC/x64/steam.exe" ]]; then
  mkdir -p "$RESOURCES_DIR/SteamShim/x64"
  cp "$STEAM_SHIM_SRC/x64/steam.exe" "$RESOURCES_DIR/SteamShim/x64/steam.exe"
fi

PROBES_SRC="${NOTOVER_HOME:-$HOME/Library/Application Support/NotOver}/Probes"
if [[ -f "$PROBES_SRC/notover_test.exe" ]]; then
  mkdir -p "$RESOURCES_DIR/Probes"
  cp "$PROBES_SRC/notover_test.exe" "$RESOURCES_DIR/Probes/notover_test.exe"
fi

ICON_BUNDLE="$REPO_ROOT/Sources/NotOverApp/Resources/AppIcon.icon"
XCASSETS_DIR="$REPO_ROOT/Sources/NotOverApp/Resources/Assets.xcassets"
if [[ -d "$ICON_BUNDLE" ]] && xcrun --find actool >/dev/null 2>&1; then
  xcrun actool "$ICON_BUNDLE" \
    --compile "$RESOURCES_DIR" \
    --platform macosx \
    --minimum-deployment-target 26.0 \
    --app-icon AppIcon \
    --output-partial-info-plist "$REPO_ROOT/build/assetcatalog_generated_info.plist" >/dev/null
elif [[ -d "$XCASSETS_DIR" ]] && xcrun --find actool >/dev/null 2>&1; then
  xcrun actool "$XCASSETS_DIR" \
    --compile "$RESOURCES_DIR" \
    --platform macosx \
    --minimum-deployment-target 26.0 \
    --app-icon AppIcon \
    --output-partial-info-plist "$REPO_ROOT/build/assetcatalog_generated_info.plist" >/dev/null
fi

cat > "$CONTENTS_DIR/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleDisplayName</key>
  <string>NotOver</string>
  <key>CFBundleExecutable</key>
  <string>NotOverApp</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIconName</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>dev.notover.app</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>NotOver</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${APP_VERSION}</string>
  <key>CFBundleVersion</key>
  <string>${APP_BUILD}</string>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key>
      <string>NotOver Game Package</string>
      <key>CFBundleTypeRole</key>
      <string>Editor</string>
      <key>LSHandlerRank</key>
      <string>Owner</string>
      <key>LSItemContentTypes</key>
      <array>
        <string>dev.notover.package</string>
      </array>
    </dict>
  </array>
  <key>UTExportedTypeDeclarations</key>
  <array>
    <dict>
      <key>UTTypeIdentifier</key>
      <string>dev.notover.package</string>
      <key>UTTypeDescription</key>
      <string>NotOver Portable Game Package</string>
      <key>UTTypeConformsTo</key>
      <array>
        <string>com.pkware.zip-archive</string>
        <string>public.data</string>
      </array>
      <key>UTTypeTagSpecification</key>
      <dict>
        <key>public.filename-extension</key>
        <array>
          <string>notover</string>
        </array>
      </dict>
    </dict>
  </array>
  <key>LSApplicationCategoryType</key>
  <string>public.app-category.games</string>
  <key>LSMinimumSystemVersion</key>
  <string>26.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSPrincipalClass</key>
  <string>NSApplication</string>
  <key>SUFeedURL</key>
  <string>${SPARKLE_FEED_URL}</string>
  <key>SUPublicEDKey</key>
  <string>${SPARKLE_PUBLIC_KEY}</string>
  <key>SUEnableInstallerStatusService</key>
  <true/>
  <key>SUScheduledCheckInterval</key>
  <integer>86400</integer>
</dict>
</plist>
EOF

if [[ "$SIGN_IDENTITY" == "-" ]]; then
  echo "[BUNDLE] Applying Hardened Runtime ad-hoc code signatures..."
else
  echo "[BUNDLE] Signing with '${SIGN_IDENTITY}'..."
fi
"$REPO_ROOT/scripts/sign-notover-app.sh" "$APP_BUNDLE" "$SIGN_IDENTITY" "$REPO_ROOT/contracts/entitlements.RuntimeHost.plist"

APP_SIZE_KB="$(du -sk "$APP_BUNDLE" | awk '{print $1}')"
echo "[PASS] Packaged $APP_BUNDLE (${APP_SIZE_KB} KB)."
