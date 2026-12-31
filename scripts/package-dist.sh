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

APP_VERSION="${1:-0.5.1}"
APP_BUILD="${2:-13}"
ENGINE_ID="${NOTOVER_ENGINE_ID:-wine-11.23-arm64ec-fex-r1}"
ENGINE_SRC="${HOME}/Library/Application Support/NotOver/Engines/${ENGINE_ID}"
DIST_DIR="${REPO_ROOT}/dist"
STAGE_DIR="${DIST_DIR}/staging"
DMG_PATH="${DIST_DIR}/NotOver-${APP_VERSION}.dmg"
PKG_PATH="${DIST_DIR}/NotOver-${APP_VERSION}.pkg"
APPCAST_PATH="${DIST_DIR}/appcast.xml"
ENGINE_ARCHIVE="${DIST_DIR}/${ENGINE_ID}.tar.gz"
CATALOG_JSON="${DIST_DIR}/engine-catalog.json"

NOTARY_AUTH_ARGS=()
if [[ "${NOTOVER_SKIP_NOTARIZATION:-0}" != "1" ]]; then
  if [[ -n "${NOTOVER_NOTARY_PROFILE:-}" ]]; then
    NOTARY_AUTH_ARGS=(--keychain-profile "$NOTOVER_NOTARY_PROFILE")
  elif xcrun notarytool history --keychain-profile "notover-notary" >/dev/null 2>&1; then
    NOTARY_AUTH_ARGS=(--keychain-profile "notover-notary")
  elif [[ -n "${NOTOVER_APPLE_API_KEY:-}" && -n "${NOTOVER_APPLE_API_KEY_ID:-}" && -n "${NOTOVER_APPLE_API_ISSUER:-}" ]]; then
    NOTARY_AUTH_ARGS=(--key "$NOTOVER_APPLE_API_KEY" --key-id "$NOTOVER_APPLE_API_KEY_ID" --issuer "$NOTOVER_APPLE_API_ISSUER")
  elif [[ -n "${NOTOVER_APPLE_ID:-}" && -n "${NOTOVER_TEAM_ID:-}" && -n "${NOTOVER_APPLE_APP_PASSWORD:-}" ]]; then
    NOTARY_AUTH_ARGS=(--apple-id "$NOTOVER_APPLE_ID" --team-id "$NOTOVER_TEAM_ID" --password "$NOTOVER_APPLE_APP_PASSWORD")
  fi
fi

notarize_and_staple() {
  local artifact="$1"
  local kind="$2"
  if [[ "$APP_SIGN_IDENTITY" == "-" ]]; then
    return 0
  fi
  if [[ ${#NOTARY_AUTH_ARGS[@]} -eq 0 ]]; then
    return 0
  fi
  echo "[NOTARY] Submitting $(basename "$artifact") to Apple Notary Service..."
  xcrun notarytool submit "$artifact" "${NOTARY_AUTH_ARGS[@]}" --wait
  if [[ "$kind" != "zip" ]]; then
    echo "[NOTARY] Stapling ticket to $(basename "$artifact")..."
    xcrun stapler staple "$artifact"
    xcrun stapler validate "$artifact"
  fi
}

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

echo "[1/6] Building release NotOver.app (${APP_VERSION} (${APP_BUILD}))..."
NOTOVER_SIGN_IDENTITY="$APP_SIGN_IDENTITY" "$REPO_ROOT/scripts/bundle-app.sh" "$APP_VERSION" "$APP_BUILD"

echo "[2/6] Packaging portable FOSS engine archive (${ENGINE_ID})..."
ENGINE_WORK="${STAGE_DIR}/engine-work"
mkdir -p "$ENGINE_WORK"
# Copy engine excluding machine-specific template-prefix (recreated cleanly per-user at runtime)
rsync -a --delete \
  --exclude 'template-prefix' \
  --exclude '.DS_Store' \
  "$ENGINE_SRC/" "$ENGINE_WORK/${ENGINE_ID}/"
xattr -cr "$ENGINE_WORK/${ENGINE_ID}" || true

if [[ "$APP_SIGN_IDENTITY" != "-" ]]; then
  echo "[SIGN] Signing engine Mach-O binaries with '${APP_SIGN_IDENTITY}'..."
  while IFS= read -r -d '' bin_file; do
    if file -b "$bin_file" 2>/dev/null | grep -q "Mach-O"; then
      if codesign -d --entitlements :- "$bin_file" 2>/dev/null | grep -q "<key>"; then
        codesign --force --sign "$APP_SIGN_IDENTITY" --options runtime --timestamp --preserve-metadata=entitlements "$bin_file" 2>/dev/null \
          || codesign --force --sign "$APP_SIGN_IDENTITY" --options runtime --timestamp=none --preserve-metadata=entitlements "$bin_file"
      else
        codesign --force --sign "$APP_SIGN_IDENTITY" --options runtime --timestamp "$bin_file" 2>/dev/null \
          || codesign --force --sign "$APP_SIGN_IDENTITY" --options runtime --timestamp=none "$bin_file"
      fi
    fi
  done < <(find "$ENGINE_WORK/${ENGINE_ID}" -path '*.app/*' -prune -o -type f -print0)

  while IFS= read -r -d '' inner_app; do
    if codesign -d --entitlements :- "$inner_app" 2>/dev/null | grep -q "<key>"; then
      codesign --force --sign "$APP_SIGN_IDENTITY" --options runtime --timestamp --preserve-metadata=entitlements "$inner_app" 2>/dev/null \
        || codesign --force --sign "$APP_SIGN_IDENTITY" --options runtime --timestamp=none --preserve-metadata=entitlements "$inner_app"
    else
      codesign --force --sign "$APP_SIGN_IDENTITY" --options runtime --timestamp "$inner_app" 2>/dev/null \
        || codesign --force --sign "$APP_SIGN_IDENTITY" --options runtime --timestamp=none "$inner_app"
    fi
  done < <(find "$ENGINE_WORK/${ENGINE_ID}" -type d -name '*.app' -print0)
fi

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

echo "[3/6] Preparing self-contained NotOver.app, notarizing, and building DMG..."
DIST_APP="${STAGE_DIR}/NotOver.app"
cp -R "$REPO_ROOT/build/NotOver.app" "$DIST_APP"
mkdir -p "$DIST_APP/Contents/Resources/Engines"
cp "$ENGINE_ARCHIVE" "$DIST_APP/Contents/Resources/Engines/${ENGINE_ID}.tar.gz"
cp "$ENGINE_SRC/manifest.json" "$DIST_APP/Contents/Resources/Engines/${ENGINE_ID}.manifest.json"
find "$DIST_APP" -name '._*' -delete
xattr -cr "$DIST_APP" || true

"$REPO_ROOT/scripts/sign-notover-app.sh" "$DIST_APP" "$APP_SIGN_IDENTITY" "$REPO_ROOT/contracts/entitlements.RuntimeHost.plist"

if [[ "$APP_SIGN_IDENTITY" != "-" && ${#NOTARY_AUTH_ARGS[@]} -gt 0 ]]; then
  NOTARY_APP_ZIP="${STAGE_DIR}/NotOver-app-notary.zip"
  ditto -c -k --keepParent "$DIST_APP" "$NOTARY_APP_ZIP"
  notarize_and_staple "$NOTARY_APP_ZIP" "zip"
  rm -f "$NOTARY_APP_ZIP"
  xcrun stapler staple "$DIST_APP"
  xcrun stapler validate "$DIST_APP"
  spctl --assess -vvv --type exec "$DIST_APP" 2>&1 || true
elif [[ "$APP_SIGN_IDENTITY" != "-" && "${NOTOVER_SKIP_NOTARIZATION:-0}" != "1" ]]; then
  echo "[WARN] No Apple Notary credentials configured (set NOTOVER_NOTARY_PROFILE=notover-notary"
  echo "       via 'xcrun notarytool store-credentials notover-notary ...' or App Store Connect API key env vars)."
  echo "       Skipping live Apple notarization submission for this local build."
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
2. Open NotOver from Applications (Developer ID signed; if built locally without Apple notarization, click Open Anyway in System Settings -> Privacy & Security).
3. On first launch, NotOver automatically extracts its bundled Wine engine
   (${ENGINE_ID}) into ~/Library/Application Support/NotOver/Engines/.
4. Add a Windows .exe, queue multi-setup installers (Base + DLC), or import a .notover bundle.
5. Check NotOver -> Check for Updates... (Sparkle 2) or open Settings (Cmd+,) -> Advanced Mode for Bottle, Engine, DXMT, and test.exe diagnostics.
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
  notarize_and_staple "$DMG_PATH" "dmg"
fi

echo "[4/6] Building macOS installer package (.pkg)..."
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
  notarize_and_staple "$PKG_PATH" "pkg"
else
  echo "[WARN] No 'Developer ID Installer' certificate in keychain; building .pkg without installer wrapper signature."
  echo "       (NotOver.app inside is still signed with '${APP_SIGN_IDENTITY}'; DMG is recommended until a Developer ID Installer cert is created.)"
  productbuild \
    --package "$PKG_COMP_OUT" \
    "$PKG_PATH" >/dev/null
fi

echo "[5/6] Signing DMG for Sparkle 2 and generating dist/appcast.xml..."
SIGN_UPDATE_BIN="$(find "$REPO_ROOT/.build/artifacts" -type f -path "*/Sparkle/bin/sign_update" | head -n 1 || true)"
if [[ -z "${NOTOVER_SPARKLE_KEY_FILE:-}" && -f "${HOME}/.config/notover/sparkle.key" ]]; then
  NOTOVER_SPARKLE_KEY_FILE="${HOME}/.config/notover/sparkle.key"
fi
DMG_LEN_BYTES="$(stat -f%z "$DMG_PATH")"
ED_SIG=""
if [[ -n "$SIGN_UPDATE_BIN" && -x "$SIGN_UPDATE_BIN" ]]; then
  if [[ -n "${NOTOVER_SPARKLE_KEY_FILE:-}" && -f "${NOTOVER_SPARKLE_KEY_FILE}" ]]; then
    ED_SIG="$("$SIGN_UPDATE_BIN" --ed-key-file "$NOTOVER_SPARKLE_KEY_FILE" -p "$DMG_PATH" 2>/dev/null || true)"
  elif [[ -n "${NOTOVER_SPARKLE_PRIVATE_KEY:-}" ]]; then
    ED_SIG="$(printf '%s\n' "$NOTOVER_SPARKLE_PRIVATE_KEY" | "$SIGN_UPDATE_BIN" --ed-key-file - -p "$DMG_PATH" 2>/dev/null || true)"
  else
    # Guard Keychain reads so headless/CI shells do not block indefinitely on an ACL prompt.
    ED_SIG="$(perl -e 'alarm 5; exec @ARGV' "$SIGN_UPDATE_BIN" -p "$DMG_PATH" 2>/dev/null || true)"
  fi
fi

if [[ -n "$ED_SIG" ]]; then
  PUB_RFC822="$(LC_ALL=C date -Ru)"
  DMG_URL="https://github.com/Renoceros/NotOver/releases/download/v${APP_VERSION}/NotOver-${APP_VERSION}.dmg"
  cat > "$APPCAST_PATH" <<XML
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" xmlns:dc="http://purl.org/dc/elements/1.1/">
  <channel>
    <title>NotOver Updates</title>
    <link>https://github.com/Renoceros/NotOver/releases</link>
    <description>Signed updates for NotOver on Apple Silicon.</description>
    <language>en</language>
    <item>
      <title>NotOver ${APP_VERSION}</title>
      <pubDate>${PUB_RFC822}</pubDate>
      <sparkle:version>${APP_BUILD}</sparkle:version>
      <sparkle:shortVersionString>${APP_VERSION}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>26.0</sparkle:minimumSystemVersion>
      <enclosure url="${DMG_URL}" length="${DMG_LEN_BYTES}" type="application/octet-stream" sparkle:edSignature="${ED_SIG}" />
    </item>
  </channel>
</rss>
XML
  echo "[SPARKLE] Generated $APPCAST_PATH (edSignature=${ED_SIG:0:16}..., length=${DMG_LEN_BYTES})"
else
  echo "[WARN] Sparkle EdDSA signing timed out or key unavailable (grant Keychain access to sign_update once interactively, or set NOTOVER_SPARKLE_KEY_FILE)."
fi

echo "[6/6] Exporting hyp.notover if HoyoPlay profile and installer exist..."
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
