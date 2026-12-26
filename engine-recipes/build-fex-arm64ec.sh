#!/usr/bin/env bash
set -euo pipefail

# Build FEX ARM64EC + WoW64 emulator DLLs (libarm64ecfex.dll, libwow64fex.dll) and
# Darwin native arm64 UnixLib helpers (libarm64ecfex.so, libwow64fex.so).

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
CACHE_DIR="${NOTOVER_CACHE_DIR:-$HOME/Library/Caches/NotOver/Downloads}"
SRC_CACHE="$CACHE_DIR/src-arm64ec"
FEX_SRC="${NOTOVER_FEX_SRC_DIR:-$SRC_CACHE/fex}"
FEX_OUT="${NOTOVER_FEX_OUT_DIR:-$SRC_CACHE/fex-out}"
FEX_COMMIT="4f9c1f1e36443d22d7655477e34f51b95b685bf1"
PATCH_SOURCE="${NOTOVER_HADRON_DIR:-$SRC_CACHE/hadron-patches}"
MINGW_BIN="${NOTOVER_LLVM_MINGW_BIN:-$REPO_ROOT/.toolchains/llvm-mingw/bin}"

if [[ "${1:-}" == "--help" || "${1:-}" == "-h" ]]; then
  echo "Usage: $(basename "$0")"
  exit 0
fi

if [[ ! -x "$MINGW_BIN/arm64ec-w64-mingw32-clang" || ! -x "$MINGW_BIN/aarch64-w64-mingw32-clang" ]]; then
  echo "[FAIL] Missing llvm-mingw cross compilers in $MINGW_BIN (run bootstrap-toolchains.sh)" >&2
  exit 1
fi

mkdir -p "$SRC_CACHE"

if [[ ! -d "$FEX_SRC/.git" ]]; then
  git init "$FEX_SRC"
  git -C "$FEX_SRC" remote add origin https://github.com/FEX-Emu/FEX.git
  git -C "$FEX_SRC" fetch --depth 1 origin "$FEX_COMMIT"
  git -C "$FEX_SRC" checkout FETCH_HEAD
  git -C "$FEX_SRC" submodule update --init --depth 1 \
    External/fmt External/range-v3 External/rpmalloc External/unordered_dense External/xxhash Source/Common/cpp-optparse
fi

if [[ ! -d "$PATCH_SOURCE/patches/fex" ]]; then
  git clone --depth 1 --filter=blob:none --sparse https://github.com/Broyojo/hadron.git "$PATCH_SOURCE"
  git -C "$PATCH_SOURCE" sparse-checkout set patches packaging scripts
fi

git -C "$FEX_SRC" reset --hard -q "$FEX_COMMIT"
git -C "$FEX_SRC" clean -fdx -e External -e Source/Common/cpp-optparse -q
for p in "$PATCH_SOURCE/patches/fex/"*.patch; do
  git -C "$FEX_SRC" apply "$p"
done
if compgen -G "$SCRIPT_DIR/patches/fex/"*.patch >/dev/null; then
  for p in "$SCRIPT_DIR/patches/fex/"*.patch; do
    echo "[PATCH] Applying local FEX patch $(basename "$p")..."
    git -C "$FEX_SRC" apply "$p"
  done
fi

export PATH="$MINGW_BIN:/opt/homebrew/bin:$PATH"
JOBS="${JOBS:-$(sysctl -n hw.ncpu)}"

rm -rf "$FEX_OUT"
mkdir -p "$FEX_OUT"

for target in wow64 arm64ec; do
  triple="aarch64-w64-mingw32"
  [[ "$target" == "arm64ec" ]] && triple="arm64ec-w64-mingw32"
  cmake -S "$FEX_SRC" -B "$SRC_CACHE/fex-build-$target" -G Ninja \
    -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_TOOLCHAIN_FILE="$FEX_SRC/Data/CMake/toolchain_mingw.cmake" \
    -DMINGW_TRIPLE="$triple" \
    -DCMAKE_INSTALL_PREFIX="$FEX_OUT" \
    -DCMAKE_INSTALL_LIBDIR=lib/wine/aarch64-windows \
    -DENABLE_LTO=False \
    -DENABLE_ASSERTIONS=False \
    -DENABLE_JEMALLOC_GLIBC_ALLOC=False \
    -DBUILD_TESTING=False \
    -DTUNE_ARCH=generic \
    -DTUNE_CPU=none \
    -DRANGES_NATIVE=OFF
  cmake --build "$SRC_CACHE/fex-build-$target" -j"$JOBS"
  cmake --install "$SRC_CACHE/fex-build-$target" --prefix "$FEX_OUT"
done

TARGET_OS_MIN="${NOTOVER_MACOS_DEPLOYMENT_TARGET:-26.0}"
export MACOSX_DEPLOYMENT_TARGET="$TARGET_OS_MIN"
CMAKE_OSX_ARGS=("-DCMAKE_OSX_DEPLOYMENT_TARGET=$TARGET_OS_MIN")
if [[ -z "${SDKROOT:-}" && "$TARGET_OS_MIN" == 26.* && -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" ]]; then
  export SDKROOT="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
fi
if [[ -n "${SDKROOT:-}" ]]; then
  CMAKE_OSX_ARGS+=("-DCMAKE_OSX_SYSROOT=$SDKROOT")
fi

cmake -S "$FEX_SRC/Source/Windows/UnixLib" -B "$SRC_CACHE/fex-build-unix" -G Ninja \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_C_COMPILER=/usr/bin/clang \
  -DCMAKE_CXX_COMPILER=/usr/bin/clang++ \
  "${CMAKE_OSX_ARGS[@]}" \
  -DCMAKE_INSTALL_PREFIX="$FEX_OUT" \
  -DCMAKE_INSTALL_LIBDIR=lib/wine/aarch64-unix
cmake --build "$SRC_CACHE/fex-build-unix" -j"$JOBS"
cmake --install "$SRC_CACHE/fex-build-unix" --prefix "$FEX_OUT"

chmod +x "$FEX_OUT/lib/wine/aarch64-windows/"*.dll "$FEX_OUT/lib/wine/aarch64-unix/"*.so
echo "  [PASS] Built FEX DLLs and UnixLib helpers into $FEX_OUT"
