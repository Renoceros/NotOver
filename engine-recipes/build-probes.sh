#!/usr/bin/env bash
set -euo pipefail

# NotOver Synthetic Win32 Probes Builder (TASK-012)
# Compiles copyright-free C probes into ~/Library/Application Support/NotOver/Probes/
# using the bootstrapped mstorsjo/llvm-mingw toolchain.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKTREE_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

if GIT_COMMON_DIR="$(git -C "$WORKTREE_ROOT" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"; then
  SHARED_REPO_ROOT="$(cd "$GIT_COMMON_DIR/.." && pwd)"
else
  SHARED_REPO_ROOT="$WORKTREE_ROOT"
fi

TOOLCHAINS_DIR="${NOTOVER_TOOLCHAINS_DIR:-$SHARED_REPO_ROOT/.toolchains}"
LLVM_MINGW_ROOT="$TOOLCHAINS_DIR/llvm-mingw"
PROBES_SRC_DIR="$SCRIPT_DIR/probes"
PROBES_OUT_DIR="${NOTOVER_PROBES_DIR:-$HOME/Library/Application Support/NotOver/Probes}"

if [[ ! -x "$LLVM_MINGW_ROOT/bin/x86_64-w64-mingw32-clang" ]]; then
  echo "[INFO] llvm-mingw not yet extracted; invoking bootstrap-toolchains.sh..."
  "$SCRIPT_DIR/bootstrap-toolchains.sh"
fi

mkdir -p "$PROBES_OUT_DIR"

CC_X64="$LLVM_MINGW_ROOT/bin/x86_64-w64-mingw32-clang"
CC_X86="$LLVM_MINGW_ROOT/bin/i686-w64-mingw32-clang"
STRIP_BIN="$LLVM_MINGW_ROOT/bin/llvm-strip"

COMMON_CFLAGS=(-std=c11 -O2 -Wall -Wextra -Werror)

echo "========================================================================"
echo "  NotOver Rung 0 Synthetic Probe Compilation"
echo "  Source Dir: $PROBES_SRC_DIR"
echo "  Output Dir: $PROBES_OUT_DIR"
echo "========================================================================"

echo "[BUILD 1/4] Compiling pe_exit64.exe (PE32+ x86_64)..."
"$CC_X64" "${COMMON_CFLAGS[@]}" \
  "$PROBES_SRC_DIR/pe_exit.c" \
  -o "$PROBES_OUT_DIR/pe_exit64.exe"
"$STRIP_BIN" "$PROBES_OUT_DIR/pe_exit64.exe"

echo "[BUILD 2/4] Compiling pe_exit32.exe (PE32 i686 WoW64)..."
"$CC_X86" "${COMMON_CFLAGS[@]}" \
  "$PROBES_SRC_DIR/pe_exit.c" \
  -o "$PROBES_OUT_DIR/pe_exit32.exe"
"$STRIP_BIN" "$PROBES_OUT_DIR/pe_exit32.exe"

echo "[BUILD 3/4] Compiling d3d9_smoke.exe (PE32+ x86_64 Direct3D 9)..."
"$CC_X64" "${COMMON_CFLAGS[@]}" \
  "$PROBES_SRC_DIR/d3d9_smoke.c" \
  -ld3d9 -lgdi32 -luser32 \
  -o "$PROBES_OUT_DIR/d3d9_smoke.exe"
"$STRIP_BIN" "$PROBES_OUT_DIR/d3d9_smoke.exe"

echo "[BUILD 4/4] Compiling d3d11_smoke.exe (PE32+ x86_64 Direct3D 11)..."
"$CC_X64" "${COMMON_CFLAGS[@]}" \
  "$PROBES_SRC_DIR/d3d11_smoke.c" \
  -ld3d11 -ldxgi -luuid -lgdi32 -luser32 \
  -o "$PROBES_OUT_DIR/d3d11_smoke.exe"
"$STRIP_BIN" "$PROBES_OUT_DIR/d3d11_smoke.exe"

echo "[BUILD 5/7] Compiling d3d12_smoke.exe (PE32+ x86_64 Direct3D 12)..."
"$CC_X64" "${COMMON_CFLAGS[@]}" \
  "$PROBES_SRC_DIR/d3d12_smoke.c" \
  -ld3d12 -ldxgi -luuid -lgdi32 -luser32 \
  -o "$PROBES_OUT_DIR/d3d12_smoke.exe"
"$STRIP_BIN" "$PROBES_OUT_DIR/d3d12_smoke.exe"

echo "[BUILD 6/7] Compiling d3d9_smoke32.exe (PE32 i686 WoW64 Direct3D 9)..."
"$CC_X86" "${COMMON_CFLAGS[@]}" \
  "$PROBES_SRC_DIR/d3d9_smoke.c" \
  -ld3d9 -lgdi32 -luser32 \
  -o "$PROBES_OUT_DIR/d3d9_smoke32.exe"
"$STRIP_BIN" "$PROBES_OUT_DIR/d3d9_smoke32.exe"

echo "[BUILD 7/8] Compiling opengl_smoke.exe (PE32+ x86_64 OpenGL)..."
"$CC_X64" "${COMMON_CFLAGS[@]}" \
  "$PROBES_SRC_DIR/opengl_smoke.c" \
  -lopengl32 -lgdi32 -luser32 \
  -o "$PROBES_OUT_DIR/opengl_smoke.exe"
"$STRIP_BIN" "$PROBES_OUT_DIR/opengl_smoke.exe"

echo "[BUILD 8/9] Compiling mfplat_gc_smoke.exe (PE32+ x86_64 MFPlat + XInput + Boehm GC)..."
"$CC_X64" "${COMMON_CFLAGS[@]}" \
  "$PROBES_SRC_DIR/mfplat_gc_smoke.c" \
  -lmfplat -lmfuuid -lole32 -lxinput1_4 -luuid \
  -o "$PROBES_OUT_DIR/mfplat_gc_smoke.exe"
"$STRIP_BIN" "$PROBES_OUT_DIR/mfplat_gc_smoke.exe"

echo "[BUILD 9/10] Compiling wow64_seh_smoke32.exe (PE32 i686 WoW64 VEH + PAGE_GUARD)..."
"$CC_X86" "${COMMON_CFLAGS[@]}" \
  "$PROBES_SRC_DIR/wow64_seh_smoke32.c" \
  -o "$PROBES_OUT_DIR/wow64_seh_smoke32.exe"
"$STRIP_BIN" "$PROBES_OUT_DIR/wow64_seh_smoke32.exe"

echo "[BUILD 10/11] Compiling notover_test.exe (PE32+ x86_64 <32 KB Verification Harness)..."
"$CC_X64" -Os -Wall -Wextra -Werror -fno-ident -Wl,--gc-sections \
  "$PROBES_SRC_DIR/notover_test.c" \
  -ld3d11 -ldxgi -luuid -lgdi32 -luser32 \
  -o "$PROBES_OUT_DIR/notover_test.exe"
"$STRIP_BIN" "$PROBES_OUT_DIR/notover_test.exe"
TEST_EXE_BYTES="$(wc -c < "$PROBES_OUT_DIR/notover_test.exe" | tr -d '[:space:]')"
if [[ "$TEST_EXE_BYTES" -ge 32768 ]]; then
  echo "[FAIL] notover_test.exe exceeds 32 KB ceiling (${TEST_EXE_BYTES} bytes)" >&2
  exit 1
fi
echo "  [PASS] notover_test.exe size verified: ${TEST_EXE_BYTES} bytes (< 32768)"

echo "[BUILD 11/12] Compiling kuser_shared_data_smoke.exe (PE32+ x86_64 0x7ffe0000 read probe)..."
"$CC_X64" "${COMMON_CFLAGS[@]}" \
  "$PROBES_SRC_DIR/kuser_shared_data_smoke.c" \
  -o "$PROBES_OUT_DIR/kuser_shared_data_smoke.exe"
"$STRIP_BIN" "$PROBES_OUT_DIR/kuser_shared_data_smoke.exe"

echo "[BUILD 12/13] Compiling suspend_spinloop_smoke.exe (PE32+ x86_64 backward CondJump suspend probe)..."
"$CC_X64" "${COMMON_CFLAGS[@]}" \
  "$PROBES_SRC_DIR/suspend_spinloop_smoke.c" \
  -o "$PROBES_OUT_DIR/suspend_spinloop_smoke.exe"
"$STRIP_BIN" "$PROBES_OUT_DIR/suspend_spinloop_smoke.exe"

echo "[BUILD 13/13] Compiling winhttp_cancel_smoke.exe (PE32+ x86_64 async WinHttpReadData+CloseHandle probe)..."
"$CC_X64" "${COMMON_CFLAGS[@]}" \
  "$PROBES_SRC_DIR/winhttp_cancel_smoke.c" \
  -lwinhttp -lws2_32 \
  -o "$PROBES_OUT_DIR/winhttp_cancel_smoke.exe"
"$STRIP_BIN" "$PROBES_OUT_DIR/winhttp_cancel_smoke.exe"

echo "[VERIFY] Inspecting compiled PE probe headers and SHA-256 digests..."
for exe in pe_exit64.exe pe_exit32.exe d3d9_smoke.exe d3d9_smoke32.exe opengl_smoke.exe d3d11_smoke.exe d3d12_smoke.exe mfplat_gc_smoke.exe wow64_seh_smoke32.exe notover_test.exe kuser_shared_data_smoke.exe suspend_spinloop_smoke.exe winhttp_cancel_smoke.exe; do
  full="$PROBES_OUT_DIR/$exe"
  if [[ ! -f "$full" ]]; then
    echo "[FAIL] Missing output binary: $full" >&2
    exit 1
  fi
  sha="$(shasum -a 256 "$full" | awk '{print $1}')"
  ftype="$(file -b "$full")"
  echo "  [PASS] $exe ($sha)"
  echo "         $ftype"
done

echo "========================================================================"
echo "  [PASS] All 4 synthetic Win32 probes built in: $PROBES_OUT_DIR"
echo "========================================================================"
