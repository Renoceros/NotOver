#!/usr/bin/env bash
set -euo pipefail

# Stage or rebuild DXMT v0.81 for pure ARM64 Wine (arm64 winemetal.so + aarch64/arm64ec/i386 builtins).
# Defaults to fetching and verifying the upstream 3Shain/dxmt v0.81 release archive.
# Pass --from-source to compile DXMT locally with Meson + llvm-mingw + static LLVM 15.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
CACHE_DIR="${NOTOVER_CACHE_DIR:-$HOME/Library/Caches/NotOver/Downloads}"
OUT_DIR="${NOTOVER_DXMT_ARM64_DIR:-$CACHE_DIR/dxmt-arm64ec-0.81}"

DXMT_VERSION="0.81"
DXMT_ARCHIVE="dxmt-v${DXMT_VERSION}.tar.gz"
DXMT_URL="https://github.com/3Shain/dxmt/releases/download/v${DXMT_VERSION}/${DXMT_ARCHIVE}"
DXMT_SHA256="476e59eccd974c3dc74510ea8a9d8d923684414ff1a67c3c76d919cc05eccbe3"

FROM_SOURCE=0
for arg in "$@"; do
  case "$arg" in
    --from-source) FROM_SOURCE=1 ;;
    --help|-h)
      echo "Usage: $(basename "$0") [--from-source]"
      exit 0
      ;;
    *)
      echo "[FAIL] Unknown option: $arg" >&2
      exit 2
      ;;
  esac
done

mkdir -p "$CACHE_DIR"

if [[ "$FROM_SOURCE" -eq 1 ]]; then
  MINGW_BIN="${NOTOVER_LLVM_MINGW_BIN:-$REPO_ROOT/.toolchains/llvm-mingw/bin}"
  LLVM15_DIR="${NOTOVER_LLVM15_DIR:-$CACHE_DIR/toolchains/llvm15}"
  WINE_BUILD_DIR="${NOTOVER_WINE_BUILD_DIR:-$CACHE_DIR/src-arm64ec/wine-build-highmem}"
  DXMT_SRC_DIR="${NOTOVER_DXMT_SRC_DIR:-$CACHE_DIR/src-arm64ec/dxmt}"

  if [[ ! -x "$MINGW_BIN/arm64ec-w64-mingw32-clang" ]]; then
    echo "[FAIL] Missing llvm-mingw toolchain at $MINGW_BIN" >&2
    exit 1
  fi
  if [[ ! -f "$LLVM15_DIR/lib/libLLVMCore.a" ]]; then
    echo "[FAIL] Missing static LLVM 15 at $LLVM15_DIR (required for --from-source)" >&2
    exit 1
  fi
  if [[ ! -f "$WINE_BUILD_DIR/Makefile" ]]; then
    echo "[FAIL] Missing Wine build tree at $WINE_BUILD_DIR" >&2
    exit 1
  fi

  if [[ ! -d "$DXMT_SRC_DIR/.git" ]]; then
    git clone --recursive --depth 1 --branch "v${DXMT_VERSION}" \
      https://github.com/3Shain/dxmt.git "$DXMT_SRC_DIR"
  fi

  export PATH="$MINGW_BIN:$PATH"
  rm -rf "$OUT_DIR"
  mkdir -p "$OUT_DIR"

  for target_pair in "arm64ec:$DXMT_SRC_DIR/build-arm64ec.txt" "i386:$DXMT_SRC_DIR/build-win32.txt"; do
    arch="${target_pair%%:*}"
    cross_file="${target_pair#*:}"
    build_dir="$CACHE_DIR/src-arm64ec/dxmt-build-$arch"
    meson setup "$build_dir" "$DXMT_SRC_DIR" \
      --cross-file "$cross_file" \
      --buildtype release \
      --prefix "$OUT_DIR" \
      -Dnative_llvm_path="$LLVM15_DIR" \
      -Dwine_build_path="$WINE_BUILD_DIR" \
      --wipe 2>/dev/null || meson setup "$build_dir" "$DXMT_SRC_DIR" \
      --cross-file "$cross_file" \
      --buildtype release \
      --prefix "$OUT_DIR" \
      -Dnative_llvm_path="$LLVM15_DIR" \
      -Dwine_build_path="$WINE_BUILD_DIR"
    meson compile -C "$build_dir"
    meson install -C "$build_dir" --no-rebuild
  done
else
  archive_path="$CACHE_DIR/$DXMT_ARCHIVE"
  if [[ -f "$archive_path" ]]; then
    actual_sha="$(shasum -a 256 "$archive_path" | awk '{print $1}')"
    if [[ "$actual_sha" != "$DXMT_SHA256" ]]; then
      rm -f "$archive_path"
    fi
  fi
  if [[ ! -f "$archive_path" ]]; then
    curl -fL --retry 3 -o "${archive_path}.part" "$DXMT_URL"
    mv "${archive_path}.part" "$archive_path"
    actual_sha="$(shasum -a 256 "$archive_path" | awk '{print $1}')"
    if [[ "$actual_sha" != "$DXMT_SHA256" ]]; then
      echo "[FAIL] SHA-256 mismatch for $DXMT_ARCHIVE ($actual_sha != $DXMT_SHA256)" >&2
      exit 1
    fi
  fi

  rm -rf "$OUT_DIR"
  mkdir -p "$OUT_DIR"
  tar -xzf "$archive_path" --strip-components=1 -C "$OUT_DIR"
fi

WINEMETAL_SO="$OUT_DIR/aarch64-unix/winemetal.so"
if [[ ! -f "$WINEMETAL_SO" ]]; then
  echo "[FAIL] Missing native arm64 winemetal.so at $WINEMETAL_SO" >&2
  exit 1
fi

ARCHS="$(lipo -archs "$WINEMETAL_SO")"
if [[ "$ARCHS" != "arm64" ]]; then
  echo "[FAIL] Expected pure arm64 Mach-O for winemetal.so, got: $ARCHS" >&2
  exit 1
fi

for dll in d3d10core.dll d3d11.dll dxgi.dll winemetal.dll; do
  if [[ ! -f "$OUT_DIR/aarch64-windows/$dll" ]]; then
    echo "[FAIL] Missing ARM64X builtin DLL: $OUT_DIR/aarch64-windows/$dll" >&2
    exit 1
  fi
done

echo "  [PASS] Staged DXMT v${DXMT_VERSION} into $OUT_DIR"
echo "         winemetal.so archs: $ARCHS"
