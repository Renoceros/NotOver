#!/usr/bin/env bash
set -euo pipefail

# NotOver Wine 11.21 winemac.so DXMT Bridge Builder
# Compiles dlls/winemac.drv/x86_64-unix/winemac.so from official Wine 11.21 source
# (LGPL-2.1-or-later) with engine-recipes/patches/wine-11.21-winemac-dxmt.patch applied
# so 3Shain/dxmt v0.80+ can resolve macdrv_functions and bind CAMetalLayer views to HWNDs.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKTREE_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

if GIT_COMMON_DIR="$(git -C "$WORKTREE_ROOT" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"; then
  SHARED_REPO_ROOT="$(cd "$GIT_COMMON_DIR/.." && pwd)"
else
  SHARED_REPO_ROOT="$WORKTREE_ROOT"
fi

if [[ -z "${DEVELOPER_DIR:-}" && -d "/Applications/Xcode.app/Contents/Developer" ]]; then
  export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
fi

TOOLCHAINS_DIR="${NOTOVER_TOOLCHAINS_DIR:-$SHARED_REPO_ROOT/.toolchains}"
CACHE_DIR="${NOTOVER_CACHE_DIR:-$HOME/Library/Caches/NotOver/Downloads}"
OUT_DIR="${NOTOVER_WINEMAC_OUT:-$CACHE_DIR/winemac-dxmt-11.21}"
PATCH_FILE="$SCRIPT_DIR/patches/wine-11.21-winemac-dxmt.patch"

WINE_SRC_ARCHIVE="wine-11.21-src.tar.gz"
WINE_SRC_URL="https://github.com/wine-mirror/wine/archive/refs/tags/wine-11.21.tar.gz"
WINE_SRC_SHA256="046cb0519b7d385be7912304910ccde9e3c0268ebdce7ef35a3c14446cfb8029"

WINE_BIN_ARCHIVE="wine-devel-11.21-osx64.tar.xz"
WINE_BIN_URL="https://github.com/Gcenx/macOS_Wine_builds/releases/download/11.21/${WINE_BIN_ARCHIVE}"
WINE_BIN_SHA256="9909b486657e10ab66c7279371ae1f990345b596b3b1b3a0cf21f28af24fa0ce"

PATCH_SHA256="$(shasum -a 256 "$PATCH_FILE" | awk '{print $1}')"
PIN_KEY="wine-11.21-${PATCH_SHA256}"

echo "========================================================================"
echo "  NotOver Wine 11.21 winemac.so DXMT Bridge Builder"
echo "  Patch File: $PATCH_FILE"
echo "  Output Dir: $OUT_DIR"
echo "========================================================================"

if [[ -f "$OUT_DIR/.notover-pin" && "$(cat "$OUT_DIR/.notover-pin")" == "$PIN_KEY" && -f "$OUT_DIR/winemac.so" ]]; then
  echo "[SKIP] Patched winemac.so already built ($PIN_KEY)."
  exit 0
fi

mkdir -p "$TOOLCHAINS_DIR" "$CACHE_DIR" "$OUT_DIR"

ensure_archive() {
  local fname="$1"
  local url="$2"
  local expected="$3"
  local path="$CACHE_DIR/$fname"
  if [[ -f "$path" ]]; then
    local actual
    actual="$(shasum -a 256 "$path" | awk '{print $1}')"
    if [[ "$actual" == "$expected" ]]; then
      return 0
    fi
    rm -f "$path"
  fi
  echo "  [INFO] Downloading $fname..."
  curl -fL --retry 3 -o "${path}.part" "$url"
  mv "${path}.part" "$path"
  local actual_dl
  actual_dl="$(shasum -a 256 "$path" | awk '{print $1}')"
  if [[ "$actual_dl" != "$expected" ]]; then
    echo "[FAIL] SHA-256 mismatch on $fname" >&2
    exit 1
  fi
}

ensure_archive "$WINE_SRC_ARCHIVE" "$WINE_SRC_URL" "$WINE_SRC_SHA256"
ensure_archive "$WINE_BIN_ARCHIVE" "$WINE_BIN_URL" "$WINE_BIN_SHA256"

SRC_DIR="$TOOLCHAINS_DIR/wine-11.21-dxmt-src"
BUILD_DIR="$TOOLCHAINS_DIR/wine-11.21-dxmt-build"

rm -rf "$SRC_DIR" "$BUILD_DIR"
mkdir -p "$SRC_DIR" "$BUILD_DIR"

echo "[STEP 1] Extracting Wine 11.21 source and applying DXMT macdrv_functions patch..."
tar -xzf "$CACHE_DIR/$WINE_SRC_ARCHIVE" -C "$SRC_DIR" --strip-components=1
patch -d "$SRC_DIR" -p1 < "$PATCH_FILE"
echo "  [PASS] Applied wine-11.21-winemac-dxmt.patch"

echo "[STEP 2] Configuring Wine 11.21 (x86_64-apple-darwin Unix library target)..."
SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
export SDKROOT
export PATH="/opt/homebrew/opt/bison/bin:$TOOLCHAINS_DIR/llvm-mingw/bin:/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin"

(
  cd "$BUILD_DIR"
  arch -x86_64 "$SRC_DIR/configure" \
    --enable-archs=i386,x86_64 \
    --enable-win64 \
    --without-x \
    --without-freetype \
    --without-gnutls \
    --without-gstreamer \
    --without-sdl \
    --with-vulkan \
    --without-opencl \
    --without-oss \
    --without-alsa \
    --without-pulse \
    --without-usb \
    --without-krb5 \
    --without-gssapi \
    --without-netapi \
    --without-cups \
    --without-pcsclite \
    --disable-tests \
    ac_cv_header_vulkan_vulkan_h=yes \
    ac_cv_lib_soname_vulkan="libvulkan.1.dylib" \
    CC="/usr/bin/clang -arch x86_64" \
    CXX="/usr/bin/clang++ -arch x86_64" \
    OBJC="/usr/bin/clang -arch x86_64"
)

NCPU="$(sysctl -n hw.ncpu)"
echo "[STEP 3] Building Wine build tools and dlls/winemac.drv/winemac.so (-j$NCPU)..."
make -C "$BUILD_DIR" -j"$NCPU" tools/makedep tools/winebuild/winebuild tools/winegcc/winegcc

# Stage exact ntdll.so and win32u.so from Gcenx Wine 11.21 bundle so winemac.so links against identical binary symbols
mkdir -p "$BUILD_DIR/dlls/ntdll" "$BUILD_DIR/dlls/win32u"
tar -xJf "$CACHE_DIR/$WINE_BIN_ARCHIVE" -O "Wine Devel.app/Contents/Resources/wine/lib/wine/x86_64-unix/ntdll.so" > "$BUILD_DIR/dlls/ntdll/ntdll.so"
tar -xJf "$CACHE_DIR/$WINE_BIN_ARCHIVE" -O "Wine Devel.app/Contents/Resources/wine/lib/wine/x86_64-unix/win32u.so" > "$BUILD_DIR/dlls/win32u/win32u.so"
touch -t 209901010000 "$BUILD_DIR/dlls/ntdll/ntdll.so" "$BUILD_DIR/dlls/win32u/win32u.so"

make -C "$BUILD_DIR" -j"$NCPU" dlls/winemac.drv/winemac.so

BUILT_SO="$BUILD_DIR/dlls/winemac.drv/winemac.so"
if ! xcrun dyld_info -exports "$BUILT_SO" | grep -q " _macdrv_functions$"; then
  echo "[FAIL] Built winemac.so does not export _macdrv_functions!" >&2
  xcrun dyld_info -exports "$BUILT_SO" >&2
  exit 1
fi

install_name_tool -add_rpath "@loader_path/" "$BUILT_SO" 2>/dev/null || true
install_name_tool -add_rpath "@loader_path/../../" "$BUILT_SO" 2>/dev/null || true
codesign --force --sign - --timestamp=none "$BUILT_SO"

cp -a "$BUILT_SO" "$OUT_DIR/winemac.so"
echo "$PIN_KEY" > "$OUT_DIR/.notover-pin"
rm -rf "$SRC_DIR" "$BUILD_DIR"

echo "========================================================================"
echo "  [PASS] Built DXMT-enabled Wine 11.21 winemac.so"
echo "         Exports:"
nm -gU "$OUT_DIR/winemac.so" | sed 's/^/           /'
echo "========================================================================"
