#!/usr/bin/env bash
set -euo pipefail

# Inside-out Hardened Runtime codesign helper for NotOver.app + embedded Sparkle.framework.
# Usage: sign-notover-app.sh <path/to/NotOver.app> <codesign-identity-or-dash> [entitlements.plist]

APP_BUNDLE="$1"
SIGN_IDENTITY="${2:--}"
ENTITLEMENTS_PLIST="${3:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/contracts/entitlements.RuntimeHost.plist}"

if [[ ! -d "$APP_BUNDLE" ]]; then
  echo "[FAIL] App bundle not found: $APP_BUNDLE" >&2
  exit 1
fi

sign_item() {
  local target="$1"
  shift
  if [[ "$SIGN_IDENTITY" == "-" ]]; then
    codesign --force --sign - --options runtime --timestamp=none "$@" "$target"
  else
    if ! codesign --force --sign "$SIGN_IDENTITY" --options runtime --timestamp "$@" "$target" 2>/dev/null; then
      echo "[WARN] Apple TSA timestamp unavailable for $(basename "$target"); signing with --timestamp=none."
      codesign --force --sign "$SIGN_IDENTITY" --options runtime --timestamp=none "$@" "$target"
    fi
  fi
}

SPARKLE_FW="$APP_BUNDLE/Contents/Frameworks/Sparkle.framework"
if [[ -d "$SPARKLE_FW" ]]; then
  # Sign Sparkle XPCs, helpers, and framework strictly inside-out before signing NotOver.app.
  for helper in \
    "$SPARKLE_FW/Versions/B/XPCServices/Downloader.xpc" \
    "$SPARKLE_FW/Versions/B/XPCServices/Installer.xpc" \
    "$SPARKLE_FW/Versions/B/Updater.app"
  do
    if [[ -d "$helper" ]]; then
      sign_item "$helper"
    fi
  done

  if [[ -f "$SPARKLE_FW/Versions/B/Autoupdate" ]]; then
    sign_item "$SPARKLE_FW/Versions/B/Autoupdate" --preserve-metadata=entitlements
  fi

  sign_item "$SPARKLE_FW"
fi

if [[ -f "$APP_BUNDLE/Contents/MacOS/notover" ]]; then
  sign_item "$APP_BUNDLE/Contents/MacOS/notover" --entitlements "$ENTITLEMENTS_PLIST"
fi

sign_item "$APP_BUNDLE" --entitlements "$ENTITLEMENTS_PLIST"

if [[ "$SIGN_IDENTITY" != "-" ]]; then
  codesign --verify --deep --strict "$APP_BUNDLE"
fi
