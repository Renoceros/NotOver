#!/usr/bin/env bash
set -euo pipefail

# Builds NotOverSteamShim (steam_api64.dll and steam_api.dll) using llvm-mingw.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
TOOLCHAINS_DIR="${NOTOVER_TOOLCHAINS_DIR:-$REPO_ROOT/.toolchains}"
LLVM_MINGW_ROOT="$TOOLCHAINS_DIR/llvm-mingw"
OUT_DIR="${NOTOVER_STEAM_SHIM_OUT:-$HOME/Library/Application Support/NotOver/SteamShim}"

if [[ ! -x "$LLVM_MINGW_ROOT/bin/x86_64-w64-mingw32-clang" ]]; then
  echo "[FAIL] llvm-mingw not found at $LLVM_MINGW_ROOT; run engine-recipes/bootstrap-toolchains.sh first." >&2
  exit 1
fi

mkdir -p "$OUT_DIR/x64" "$OUT_DIR/x32"

"$LLVM_MINGW_ROOT/bin/x86_64-w64-mingw32-clang" \
  -std=c11 -O2 -Wall -Wextra -Werror -shared \
  "$SCRIPT_DIR/notover_steam_shim.c" \
  -o "$OUT_DIR/x64/steam_api64.dll"
"$LLVM_MINGW_ROOT/bin/llvm-strip" "$OUT_DIR/x64/steam_api64.dll"

"$LLVM_MINGW_ROOT/bin/i686-w64-mingw32-clang" \
  -std=c11 -O2 -Wall -Wextra -Werror -shared \
  "$SCRIPT_DIR/notover_steam_shim.c" \
  -o "$OUT_DIR/x32/steam_api.dll"
"$LLVM_MINGW_ROOT/bin/llvm-strip" "$OUT_DIR/x32/steam_api.dll"

"$LLVM_MINGW_ROOT/bin/x86_64-w64-mingw32-clang" \
  -std=c11 -O2 -Wall -Wextra -Werror -municode -mwindows \
  "$SCRIPT_DIR/notover_steam_launcher.c" \
  -ladvapi32 -luser32 -lshell32 \
  -o "$OUT_DIR/x64/steam.exe"
"$LLVM_MINGW_ROOT/bin/llvm-strip" "$OUT_DIR/x64/steam.exe"

echo "[PASS] Built NotOverSteamShim DLLs and Proton steam.exe launcher helper in $OUT_DIR"
