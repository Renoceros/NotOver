#!/usr/bin/env bash
set -euo pipefail

# NotOver Mesa KosmicKrisp Vulkan 1.4 Driver Builder (TASK-013)
# Compiles Mesa KosmicKrisp (with DXVK feature/WSI/16KB-page enablement from
# Gcenx/kosmickrisp-dxvk, MIT license) for BOTH arm64 and x86_64 on Apple Silicon,
# merges them into a universal Mach-O dylib via lipo, and emits a relocatable ICD JSON.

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
OUT_DIR="${NOTOVER_KOSMICKRISP_OUT:-$CACHE_DIR/kosmickrisp-dxvk-universal}"

KK_REPO_URL="https://github.com/Gcenx/kosmickrisp-dxvk.git"
KK_COMMIT="f703efcde5c38db31aa5da2a9700adc8138f7201"

VENV_DIR="$TOOLCHAINS_DIR/.venv-mesa"
SRC_DIR="$TOOLCHAINS_DIR/kosmickrisp-dxvk"
BUILD_ROOT="$TOOLCHAINS_DIR/kosmickrisp-build"

TARGET_OS_MIN="${NOTOVER_MACOS_DEPLOYMENT_TARGET:-26.0}"
export MACOSX_DEPLOYMENT_TARGET="$TARGET_OS_MIN"
if [[ -z "${SDKROOT:-}" && "$TARGET_OS_MIN" == 26.* && -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" ]]; then
  export SDKROOT="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
fi

echo "========================================================================"
echo "  NotOver Mesa KosmicKrisp Builder (DXVK + 16KB Page Enablement)"
echo "  Source Tree: $SRC_DIR ($KK_COMMIT)"
echo "  Output Dir:  $OUT_DIR"
echo "  macOS Min:   $TARGET_OS_MIN"
echo "========================================================================"

PIN_STAMP="${KK_COMMIT}-macos-${TARGET_OS_MIN}"
if [[ -f "$OUT_DIR/.notover-commit-pin" && "$(cat "$OUT_DIR/.notover-commit-pin")" == "$PIN_STAMP" && -f "$OUT_DIR/libvulkan_kosmickrisp.dylib" ]]; then
  echo "[SKIP] Universal KosmicKrisp dylib already built for commit $KK_COMMIT (macOS $TARGET_OS_MIN+)."
  echo "       Archs: $(lipo -archs "$OUT_DIR/libvulkan_kosmickrisp.dylib")"
  exit 0
fi

mkdir -p "$TOOLCHAINS_DIR" "$CACHE_DIR" "$BUILD_ROOT" "$OUT_DIR"

echo "[STEP 1] Preparing isolated Python Meson/Ninja build environment..."
if [[ ! -x "$VENV_DIR/bin/meson" || ! -x "$VENV_DIR/bin/ninja" ]]; then
  python3 -m venv "$VENV_DIR"
  "$VENV_DIR/bin/pip" install --upgrade pip meson ninja mako packaging pyyaml
fi
export PATH="$VENV_DIR/bin:/opt/homebrew/bin:/opt/homebrew/opt/llvm/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export PKG_CONFIG_PATH="/opt/homebrew/share/pkgconfig:/opt/homebrew/lib/pkgconfig:/opt/homebrew/opt/llvm/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
export CMAKE_PREFIX_PATH="/opt/homebrew/opt/llvm:/opt/homebrew:${CMAKE_PREFIX_PATH:-}"

echo "[STEP 2] Ensuring pinned Gcenx/kosmickrisp-dxvk source checkout..."
if [[ ! -d "$SRC_DIR/.git" ]]; then
  git clone --depth 1 "$KK_REPO_URL" "$SRC_DIR"
fi
CURRENT_HEAD="$(git -C "$SRC_DIR" rev-parse HEAD)"
if [[ "$CURRENT_HEAD" != "$KK_COMMIT" ]]; then
  git -C "$SRC_DIR" fetch --depth 1 origin "$KK_COMMIT"
  git -C "$SRC_DIR" checkout --detach "$KK_COMMIT"
fi
echo "  [PASS] Source verified at $KK_COMMIT"

NCPU="$(sysctl -n hw.ncpu)"
MIN_FLAG="-mmacosx-version-min=${TARGET_OS_MIN}"
MESON_MACOS_ARGS=(
  "-Dc_args=$MIN_FLAG"
  "-Dcpp_args=$MIN_FLAG"
  "-Dc_link_args=$MIN_FLAG"
  "-Dcpp_link_args=$MIN_FLAG"
)

if [[ -f "$OUT_DIR/.notover-commit-pin" && "$(cat "$OUT_DIR/.notover-commit-pin")" != "$PIN_STAMP" ]]; then
  rm -rf "$BUILD_ROOT/arm64" "$BUILD_ROOT/x86_64"
fi

echo "[STEP 3] Compiling arm64 slice & host CLC tools (-j$NCPU, macOS $TARGET_OS_MIN+)..."
if [[ ! -f "$BUILD_ROOT/arm64/build.ninja" ]]; then
  LLVM_CONFIG="/opt/homebrew/opt/llvm/bin/llvm-config" \
  meson setup "$BUILD_ROOT/arm64" "$SRC_DIR" \
    --buildtype=release \
    "${MESON_MACOS_ARGS[@]}" \
    -Dinstall-mesa-clc=true \
    -Dinstall-precomp-compiler=true \
    -Dplatforms=macos \
    -Dvulkan-drivers=kosmickrisp \
    -Dgallium-drivers= \
    -Dopengl=false \
    -Dzstd=disabled
fi
ninja -C "$BUILD_ROOT/arm64" -j"$NCPU" \
  src/compiler/clc/mesa_clc \
  src/compiler/spirv/vtn_bindgen2 \
  src/kosmickrisp/clc/kk_clc \
  src/kosmickrisp/vulkan/libvulkan_kosmickrisp.dylib

echo "[STEP 4] Compiling x86_64 slice using native arm64 CLC tools (-j$NCPU, macOS $TARGET_OS_MIN+)..."
HOST_CLC_PATH="$BUILD_ROOT/arm64/src/compiler/clc:$BUILD_ROOT/arm64/src/compiler/spirv:$BUILD_ROOT/arm64/src/kosmickrisp/clc"
if [[ ! -f "$BUILD_ROOT/x86_64/build.ninja" ]]; then
  PATH="$HOST_CLC_PATH:$PATH" \
  meson setup "$BUILD_ROOT/x86_64" "$SRC_DIR" \
    --cross-file "$SRC_DIR/x86_64-macos-cross.txt" \
    --buildtype=release \
    "${MESON_MACOS_ARGS[@]}" \
    --prefer-static \
    -Dmesa-clc=system \
    -Dprecomp-compiler=system \
    -Dspirv-tools=disabled \
    -Dllvm=disabled \
    -Dplatforms=macos \
    -Dvulkan-drivers=kosmickrisp \
    -Dgallium-drivers= \
    -Dopengl=false \
    -Dzstd=disabled
fi
PATH="$HOST_CLC_PATH:$PATH" \
  ninja -C "$BUILD_ROOT/x86_64" -j"$NCPU" src/kosmickrisp/vulkan/libvulkan_kosmickrisp.dylib

echo "[STEP 5] Creating universal (arm64 + x86_64) libvulkan_kosmickrisp.dylib..."
lipo -create \
  "$BUILD_ROOT/arm64/src/kosmickrisp/vulkan/libvulkan_kosmickrisp.dylib" \
  "$BUILD_ROOT/x86_64/src/kosmickrisp/vulkan/libvulkan_kosmickrisp.dylib" \
  -output "$OUT_DIR/libvulkan_kosmickrisp.dylib"

install_name_tool -id "@rpath/libvulkan_kosmickrisp.dylib" "$OUT_DIR/libvulkan_kosmickrisp.dylib"
codesign --force --sign - --timestamp=none "$OUT_DIR/libvulkan_kosmickrisp.dylib"

cat > "$OUT_DIR/kosmickrisp_mesa_icd.json" <<'JSON'
{
  "file_format_version": "1.0.1",
  "ICD": {
    "library_path": "./libvulkan_kosmickrisp.dylib",
    "api_version": "1.4.346"
  }
}
JSON

echo "$PIN_STAMP" > "$OUT_DIR/.notover-commit-pin"

echo "========================================================================"
echo "  [PASS] Built universal KosmicKrisp driver: $OUT_DIR/libvulkan_kosmickrisp.dylib"
echo "         Archs: $(lipo -archs "$OUT_DIR/libvulkan_kosmickrisp.dylib")"
echo "========================================================================"
