#!/usr/bin/env bash
set -euo pipefail
export COPYFILE_DISABLE=1

# Builds signed distributable NotOver bundles in dist/:
#   1. dist/NotOver-<version>.dmg (Developer ID Application signed, self-contained with engine)
#   2. dist/NotOver-<version>.pkg (macOS installer installing signed NotOver.app + engine)
#   3. dist/<engineId>.tar.gz + dist/engine-catalog.json (GitHub Releases engine feed)
#   4. dist/hyp.notover (optional HoYoPlay recipe+installer bundle when present locally)

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

if [[ -z "${DEVELOPER_DIR:-}" && -d "/Applications/Xcode.app/Contents/Developer" ]]; then
  export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
fi

APP_VERSION="${1:-0.3.0-m1}"
APP_BUILD="${2:-4}"
ENGINE_ID="${NOTOVER_ENGINE_ID:-wine-11.23-arm64ec-fex-r1}"
ENGINE_SRC="${HOME}/Library/Application Support/NotOver/Engines/${ENGINE_ID}"
DIST_DIR="${REPO_ROOT}/dist"
STAGE_DIR="${DIST_DIR}/staging"
DMG_PATH="${DIST_DIR}/NotOver-${APP_VERSION}.dmg"
PKG_PATH="${DIST_DIR}/NotOver-${APP_VERSION}.pkg"
ENGINE_ARCHIVE="${DIST_DIR}/${ENGINE_ID}.tar.gz"
CATALOG_JSON="${DIST_DIR}/engine-catalog.json"

APP_SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | sed -n 's/.*"\(Developer ID Application:[^"]*\)".*/\1/p' | head -n 1 || true)"
if [[ -z "$APP_SIGN_IDENTITY" ]]; then
  echo "[WARN] No 'Developer ID Application' certificate found; falling back to ad-hoc signing."
  APP_SIGN_IDENTITY="-"
else
  echo "[SIGN] Using App identity: $APP_SIGN_IDENTITY"
fi

INSTALLER_SIGN_IDENTITY="$(security find-identity -v 2>/dev/null | sed -n 's/.*"\(Developer ID Installer:[^"]*\)".*/\1/p' | head -n 1 || true)"

if [[ ! -d "$ENGINE_SRC" ]]; then
  echo "[FAIL] Engine directory not found: $ENGINE_SRC" >&2
  exit 1
fi

rm -rf "$DIST_DIR"
mkdir -p "$DIST_DIR" "$STAGE_DIR"

echo "[1/5] Building release NotOver.app (${APP_VERSION} (${APP_BUILD}))..."
NOTOVER_SIGN_IDENTITY="$APP_SIGN_IDENTITY" "$REPO_ROOT/scripts/bundle-app.sh" "$APP_VERSION" "$APP_BUILD"

echo "[2/5] Packaging portable FOSS engine archive (${ENGINE_ID})..."
ENGINE_WORK="${STAGE_DIR}/engine-work"
mkdir -p "$ENGINE_WORK"
# Copy engine excluding machine-specific template-prefix (recreated cleanly per-user at runtime)
rsync -a --delete \
  --exclude 'template-prefix' \
  --exclude '.DS_Store' \
  "$ENGINE_SRC/" "$ENGINE_WORK/${ENGINE_ID}/"
xattr -cr "$ENGINE_WORK/${ENGINE_ID}" || true
COPYFILE_DISABLE=1 tar -czf "$ENGINE_ARCHIVE" -C "$ENGINE_WORK" "$ENGINE_ID"

ENGINE_SHA256="$(shasum -a 256 "$ENGINE_ARCHIVE" | awk '{print $1}')"
ENGINE_SIZE_BYTES="$(stat -f%z "$ENGINE_ARCHIVE")"
echo "[ENGINE] ${ENGINE_ARCHIVE} (${ENGINE_SIZE_BYTES} bytes, sha256=${ENGINE_SHA256})"

python3 - "$ENGINE_SRC/manifest.json" "$CATALOG_JSON" "$APP_VERSION" "$ENGINE_SHA256" "$ENGINE_SIZE_BYTES" <<'PY'
import json, sys

manifest_path, out_path, version, sha256, size_bytes = sys.argv[1:6]
with open(manifest_path, "r", encoding="utf-8") as f:
    m = json.load(f)

catalog = {
    "schemaVersion": "1.0.0",
    "entries": [
        {
            "engineId": m["engineId"],
            "displayName": m["displayName"],
            "version": m["version"],
            "translationProfile": m["translationProfile"],
            "downloadURL": f"https://github.com/Renoceros/NotOver/releases/download/v{version}/{m['engineId']}.tar.gz",
            "sha256": sha256,
            "sizeBytes": int(size_bytes),
            "releaseNotes": f"{m['displayName']} ({m['translationProfile']}, Wine {m['components']['wine']['version']}, DXMT {m['components']['graphicsTranslators']['dxmt']['version']})"
        }
    ]
}
with open(out_path, "w", encoding="utf-8") as f:
    json.dump(catalog, f, indent=2)
    f.write("\n")
PY

echo "[3/5] Preparing self-contained NotOver.app and signed DMG..."
DIST_APP="${STAGE_DIR}/NotOver.app"
cp -R "$REPO_ROOT/build/NotOver.app" "$DIST_APP"
mkdir -p "$DIST_APP/Contents/Resources/Engines"
cp "$ENGINE_ARCHIVE" "$DIST_APP/Contents/Resources/Engines/${ENGINE_ID}.tar.gz"
find "$DIST_APP" -name '._*' -delete
xattr -cr "$DIST_APP" || true

if [[ "$APP_SIGN_IDENTITY" == "-" ]]; then
  codesign --force --sign - --options runtime --timestamp=none \
    --entitlements "$REPO_ROOT/contracts/entitlements.RuntimeHost.plist" \
    "$DIST_APP/Contents/MacOS/notover"
  codesign --force --sign - --options runtime --timestamp=none \
    --entitlements "$REPO_ROOT/contracts/entitlements.RuntimeHost.plist" \
    "$DIST_APP"
else
  for target in "$DIST_APP/Contents/MacOS/notover" "$DIST_APP"; do
    if ! codesign --force --sign "$APP_SIGN_IDENTITY" --options runtime --timestamp \
        --entitlements "$REPO_ROOT/contracts/entitlements.RuntimeHost.plist" \
        "$target" 2>/dev/null; then
      echo "[WARN] Apple TSA timestamp unavailable for $(basename "$target"); signing with --timestamp=none."
      codesign --force --sign "$APP_SIGN_IDENTITY" --options runtime --timestamp=none \
        --entitlements "$REPO_ROOT/contracts/entitlements.RuntimeHost.plist" \
        "$target"
    fi
  done
  codesign --verify --deep --strict "$DIST_APP"
fi

DMG_STAGE="${STAGE_DIR}/dmg-root"
mkdir -p "$DMG_STAGE"
cp -R "$DIST_APP" "$DMG_STAGE/NotOver.app"
ln -s /Applications "$DMG_STAGE/Applications"

cat > "$DMG_STAGE/README-TESTER.txt" <<EOF
NotOver ${APP_VERSION} (${APP_BUILD}) Tester Quickstart
===================================================

Requirements:
- Apple Silicon Mac (M1-M5) on macOS 26.0+ (APFS volume)
- Bundled Engine (${ENGINE_ID}) requires zero Linux VMs

Install & Run:
1. Drag NotOver.app into Applications.
2. Open NotOver from Applications. On first launch, macOS may ask to confirm opening
   an app not yet notarized by Apple (System Settings -> Privacy & Security -> Open Anyway).
3. On first launch, NotOver automatically extracts its bundled Wine engine
   (${ENGINE_ID}) into ~/Library/Application Support/NotOver/Engines/.
4. Add a Windows .exe, queue multi-setup installers (Base + DLC), or import a .notover bundle.
5. Open Settings (Cmd+,) -> Advanced Mode if you need Bottle, Engine, DXMT, or test.exe diagnostics.
EOF

hdiutil create \
  -volname "NotOver ${APP_VERSION}" \
  -srcfolder "$DMG_STAGE" \
  -ov \
  -format UDZO \
  "$DMG_PATH" >/dev/null

if [[ "$APP_SIGN_IDENTITY" != "-" ]]; then
  if ! codesign --force --sign "$APP_SIGN_IDENTITY" --timestamp "$DMG_PATH" 2>/dev/null; then
    codesign --force --sign "$APP_SIGN_IDENTITY" --timestamp=none "$DMG_PATH"
  fi
  codesign --verify --verbose=2 "$DMG_PATH" 2>&1 || true
fi

echo "[4/5] Building macOS installer package (.pkg)..."
PKG_PAYLOAD="${STAGE_DIR}/pkg-root"
PKG_SCRIPTS="${STAGE_DIR}/pkg-scripts"
PKG_COMP_OUT="${STAGE_DIR}/NotOverComponent.pkg"
mkdir -p "${PKG_PAYLOAD}/Applications" "${PKG_SCRIPTS}"
cp -R "$REPO_ROOT/build/NotOver.app" "${PKG_PAYLOAD}/Applications/NotOver.app"
mkdir -p "${PKG_PAYLOAD}/Library/Application Support/NotOver/Engines/.staged"
cp "$ENGINE_ARCHIVE" "${PKG_PAYLOAD}/Library/Application Support/NotOver/Engines/.staged/${ENGINE_ID}.tar.gz"
find "$PKG_PAYLOAD" -name '._*' -delete
xattr -cr "${PKG_PAYLOAD}" || true

cat > "${PKG_SCRIPTS}/postinstall" <<POSTINSTALL
#!/usr/bin/env bash
set -euo pipefail
export COPYFILE_DISABLE=1

ENGINE_ID="${ENGINE_ID}"
STAGED_TGZ="/Library/Application Support/NotOver/Engines/.staged/\${ENGINE_ID}.tar.gz"
CONSOLE_USER="\$(stat -f '%Su' /dev/console || true)"

if [[ -n "\$CONSOLE_USER" && "\$CONSOLE_USER" != "root" && -f "\$STAGED_TGZ" ]]; then
  USER_HOME="\$(dscl . -read "/Users/\${CONSOLE_USER}" NFSHomeDirectory 2>/dev/null | awk '{print \$2}' || true)"
  if [[ -n "\$USER_HOME" && -d "\$USER_HOME" ]]; then
    TARGET_ENGINES_DIR="\$USER_HOME/Library/Application Support/NotOver/Engines"
    mkdir -p "\$TARGET_ENGINES_DIR"
    rm -rf "\$TARGET_ENGINES_DIR/\${ENGINE_ID}"
    /usr/bin/tar -xf "\$STAGED_TGZ" -C "\$TARGET_ENGINES_DIR"
    xattr -cr "\$TARGET_ENGINES_DIR/\${ENGINE_ID}" 2>/dev/null || true
    chown -R "\${CONSOLE_USER}:staff" "\$USER_HOME/Library/Application Support/NotOver"
  fi
fi

rm -rf "/Library/Application Support/NotOver/Engines/.staged"
xattr -cr "/Applications/NotOver.app" 2>/dev/null || true
exit 0
POSTINSTALL
chmod +x "${PKG_SCRIPTS}/postinstall"

pkgbuild \
  --root "$PKG_PAYLOAD" \
  --scripts "$PKG_SCRIPTS" \
  --identifier "dev.notover.pkg" \
  --version "$APP_VERSION" \
  --install-location "/" \
  "$PKG_COMP_OUT" >/dev/null

if [[ -n "$INSTALLER_SIGN_IDENTITY" ]]; then
  echo "[SIGN] Signing .pkg with '${INSTALLER_SIGN_IDENTITY}'..."
  productbuild \
    --package "$PKG_COMP_OUT" \
    --sign "$INSTALLER_SIGN_IDENTITY" \
    "$PKG_PATH" >/dev/null
else
  echo "[WARN] No 'Developer ID Installer' certificate in keychain; building .pkg without installer wrapper signature."
  echo "       (NotOver.app inside is still signed with '${APP_SIGN_IDENTITY}'; DMG is recommended until a Developer ID Installer cert is created.)"
  productbuild \
    --package "$PKG_COMP_OUT" \
    "$PKG_PATH" >/dev/null
fi

echo "[5/5] Exporting hyp.notover if HoyoPlay profile and installer exist..."
HYP_OUT="${DIST_DIR}/hyp.notover"
CLI_BIN="$REPO_ROOT/build/NotOver.app/Contents/MacOS/notover"
HOYO_INSTALLER="${HOME}/Downloads/HoYoPlay_install_ua_20cdf88659a8.exe"
if [[ -f "$HOYO_INSTALLER" ]] && "$CLI_BIN" game list | grep -qi "HoyoPlay"; then
  "$CLI_BIN" export-recipe "HoyoPlay" \
    --out "$HYP_OUT" \
    --include-installer \
    --installer "$HOYO_INSTALLER" \
    --child-hints "HYP.exe,HYSafeMode.exe" \
    --notes "HoYoPlay launcher preconfigured for Apple Silicon (DXMT D3D11 + 192 DPI Retina + HYP.exe/HYSafeMode.exe child supervision)"
fi

rm -rf "$STAGE_DIR"

echo "========================================================================"
echo "  [PASS] Distribution artifacts ready in $DIST_DIR:"
ls -lh "$DIST_DIR"
echo "========================================================================"
