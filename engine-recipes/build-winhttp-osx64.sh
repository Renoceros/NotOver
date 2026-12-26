#!/usr/bin/env bash
set -euo pipefail

# NotOver Wine 11.21 winhttp.dll Builder (x86_64 + i386)
# Compiles dlls/winhttp/*/winhttp.dll from official Wine 11.21 source
# (LGPL-2.1-or-later) with engine-recipes/patches/wine/0001-winhttp-Cancel-and-guard-request-queue-on-handle-close.patch
# so WinHttpCloseHandle cleanly cancels queued/in-flight async WinHttpReadData operations.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKTREE_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

if GIT_COMMON_DIR="$(git -C "$WORKTREE_ROOT" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"; then
  SHARED_REPO_ROOT="$(cd "$GIT_COMMON_DIR/.." && pwd)"
else
  SHARED_REPO_ROOT="$WORKTREE_ROOT"
fi

TOOLCHAINS_DIR="${NOTOVER_TOOLCHAINS_DIR:-$SHARED_REPO_ROOT/.toolchains}"
CACHE_DIR="${NOTOVER_CACHE_DIR:-$HOME/Library/Caches/NotOver/Downloads}"
OUT_DIR="${NOTOVER_WINHTTP_OSX64_OUT:-$CACHE_DIR/winhttp-osx64-11.21}"
PATCH_FILE="$SCRIPT_DIR/patches/wine/0001-winhttp-Cancel-and-guard-request-queue-on-handle-close.patch"

WINE_SRC_ARCHIVE="wine-11.21-src.tar.gz"
WINE_SRC_URL="https://github.com/wine-mirror/wine/archive/refs/tags/wine-11.21.tar.gz"
WINE_SRC_SHA256="046cb0519b7d385be7912304910ccde9e3c0268ebdce7ef35a3c14446cfb8029"

LLVM_MINGW_ROOT="$TOOLCHAINS_DIR/llvm-mingw"
MINGW_CLANG="$LLVM_MINGW_ROOT/bin/clang"
PATCH_SHA256="$(shasum -a 256 "$PATCH_FILE" | awk '{print $1}')"
PIN_KEY="wine-11.21-winhttp-${PATCH_SHA256}"

if [[ -f "$OUT_DIR/.notover-pin" && "$(cat "$OUT_DIR/.notover-pin")" == "$PIN_KEY" \
   && -f "$OUT_DIR/x86_64-windows/winhttp.dll" && -f "$OUT_DIR/i386-windows/winhttp.dll" ]]; then
  echo "[SKIP] Patched winhttp.dll (11.21 x86_64/i386) already built ($PIN_KEY)."
  exit 0
fi

if [[ ! -x "$MINGW_CLANG" ]]; then
  "$SCRIPT_DIR/bootstrap-toolchains.sh"
fi

mkdir -p "$TOOLCHAINS_DIR" "$CACHE_DIR" "$OUT_DIR/x86_64-windows" "$OUT_DIR/i386-windows"

src_path="$CACHE_DIR/$WINE_SRC_ARCHIVE"
if [[ -f "$src_path" ]]; then
  actual_sha="$(shasum -a 256 "$src_path" | awk '{print $1}')"
  [[ "$actual_sha" == "$WINE_SRC_SHA256" ]] || rm -f "$src_path"
fi
if [[ ! -f "$src_path" ]]; then
  echo "  [INFO] Downloading $WINE_SRC_ARCHIVE..."
  curl -fL --retry 3 -o "${src_path}.part" "$WINE_SRC_URL"
  mv "${src_path}.part" "$src_path"
  actual_dl="$(shasum -a 256 "$src_path" | awk '{print $1}')"
  if [[ "$actual_dl" != "$WINE_SRC_SHA256" ]]; then
    echo "[FAIL] SHA-256 mismatch on $WINE_SRC_ARCHIVE" >&2
    exit 1
  fi
fi

SRC_DIR="$TOOLCHAINS_DIR/wine-11.21-winhttp-src"
BUILD_DIR="$TOOLCHAINS_DIR/wine-11.21-winhttp-build"
rm -rf "$SRC_DIR" "$BUILD_DIR"
mkdir -p "$SRC_DIR" "$BUILD_DIR"

tar -xzf "$src_path" -C "$SRC_DIR" --strip-components=1
patch -d "$SRC_DIR" -p1 < "$PATCH_FILE"

BREW_PREFIX="${HOMEBREW_PREFIX:-/opt/homebrew}"
export PATH="$LLVM_MINGW_ROOT/bin:$BREW_PREFIX/opt/bison/bin:/usr/bin:/bin:$BREW_PREFIX/bin:$PATH"

cd "$BUILD_DIR"
"$SRC_DIR/configure" \
  CC=/usr/bin/clang \
  CXX=/usr/bin/clang++ \
  --enable-archs=x86_64,i386 \
  --with-mingw="$MINGW_CLANG" \
  --without-x \
  --without-freetype \
  --disable-tests \
  BISON="$BREW_PREFIX/opt/bison/bin/bison" \
  FLEX=/usr/bin/flex

JOBS="${JOBS:-$(sysctl -n hw.ncpu)}"
make -j"$JOBS" dlls/winhttp/x86_64-windows/winhttp.dll dlls/winhttp/i386-windows/winhttp.dll

cp -f "$BUILD_DIR/dlls/winhttp/x86_64-windows/winhttp.dll" "$OUT_DIR/x86_64-windows/winhttp.dll"
cp -f "$BUILD_DIR/dlls/winhttp/i386-windows/winhttp.dll" "$OUT_DIR/i386-windows/winhttp.dll"
printf '%s\n' "$PIN_KEY" > "$OUT_DIR/.notover-pin"

rm -rf "$SRC_DIR" "$BUILD_DIR"
echo "  [PASS] Built patched winhttp.dll -> $OUT_DIR"
