#!/usr/bin/env bash
set -euo pipefail

# NotOver Rung 0 Hardware Smoke Gate (TASK-016)
# Clones an isolated temporary bottle via APFS Copy-on-Write (cp -cR),
# verifies Z:\ root quarantine, maps G:\ to the compiled Win32 Probes directory,
# executes all 4 Rung 0 probes on Apple Silicon Metal 4 hardware:
#   1. pe_exit64.exe  (64-bit PE32+ VirtualAlloc 4KB/64KB + File I/O)
#   2. pe_exit32.exe  (32-bit PE32 WoW64 VirtualAlloc 4KB/64KB + File I/O)
#   3. d3d9_smoke.exe (Direct3D 9 -> DXVK 3.2 -> winevulkan -> KosmicKrisp -> Metal 4)
#   4. d3d11_smoke.exe (Direct3D 11 -> DXMT 0.80 -> winemetal.so -> Metal 4)
# Tears down wineserver and verifies zero lingering wine/wineserver processes.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

APP_SUPPORT_DIR="${NOTOVER_APP_SUPPORT_DIR:-$HOME/Library/Application Support/NotOver}"
if [[ -n "${NOTOVER_ENGINE_ID:-}" ]]; then
  ENGINE_ID="$NOTOVER_ENGINE_ID"
elif [[ -f "$APP_SUPPORT_DIR/Engines/wine-11.23-arm64ec-fex-r1/manifest.json" ]]; then
  ENGINE_ID="wine-11.23-arm64ec-fex-r1"
else
  ENGINE_ID="wine-11.21-osx64-r1"
fi
ENGINE_DIR="$APP_SUPPORT_DIR/Engines/$ENGINE_ID"
PROBES_DIR="${NOTOVER_PROBES_DIR:-$APP_SUPPORT_DIR/Probes}"
BOTTLES_DIR="$APP_SUPPORT_DIR/Bottles"
SHADER_VAULT_DIR="$APP_SUPPORT_DIR/ShaderVault/rung0-smoke"
LOGS_DIR="$APP_SUPPORT_DIR/Logs/rung0-smoke"

WITH_D3D12=0
if [[ "${1:-}" == "--with-d3d12" ]]; then
  WITH_D3D12=1
fi

if [[ ! -f "$ENGINE_DIR/manifest.json" ]]; then
  echo "[FAIL] Engine manifest not found at $ENGINE_DIR/manifest.json" >&2
  echo "       Run ./engine-recipes/assemble-engine-bundle.sh first." >&2
  exit 1
fi

for probe in pe_exit64.exe pe_exit32.exe d3d9_smoke.exe d3d11_smoke.exe; do
  if [[ ! -f "$PROBES_DIR/$probe" ]]; then
    echo "[INFO] Probe $probe missing; building probes first..."
    "$SCRIPT_DIR/build-probes.sh"
    break
  fi
done

WINE_BIN="$ENGINE_DIR/$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["paths"]["wineBinary"])' "$ENGINE_DIR/manifest.json")"
WINESERVER_BIN="$ENGINE_DIR/$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["paths"]["wineserverBinary"])' "$ENGINE_DIR/manifest.json")"
VULKAN_ICD_JSON="$ENGINE_DIR/$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["paths"]["vulkanIcdJson"])' "$ENGINE_DIR/manifest.json")"
DXMT_DIR="$ENGINE_DIR/$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["paths"]["dxmtDllDir"])' "$ENGINE_DIR/manifest.json")"
DXVK_DIR="$ENGINE_DIR/$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["paths"]["dxvkDllDir"])' "$ENGINE_DIR/manifest.json")"
TEMPLATE_PREFIX="$ENGINE_DIR/$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["paths"]["goldenTemplatePrefixDir"])' "$ENGINE_DIR/manifest.json")"

mkdir -p "$BOTTLES_DIR" "$SHADER_VAULT_DIR/kosmickrisp" "$SHADER_VAULT_DIR/dxvk" "$SHADER_VAULT_DIR/dxmt" "$LOGS_DIR"

TEST_BOTTLE="$BOTTLES_DIR/.rung0-smoke-$$"
rm -rf "$TEST_BOTTLE"

now_ms() {
  python3 -c 'import time; print(int(time.time() * 1000))'
}

cleanup() {
  if [[ -d "$TEST_BOTTLE" ]]; then
    env -i \
      HOME="$HOME" \
      USER="${USER:-$(id -un)}" \
      TMPDIR="${TMPDIR:-/tmp}" \
      PATH="$ENGINE_DIR/wine/bin:/usr/bin:/bin:/usr/sbin:/sbin" \
      WINEPREFIX="$TEST_BOTTLE" \
      "$WINESERVER_BIN" -k >/dev/null 2>&1 || true
    rm -rf "$TEST_BOTTLE"
  fi
}
trap cleanup EXIT

echo "========================================================================"
echo "  NotOver Rung 0 Hardware Smoke Gate (Apple Silicon Metal 4)"
echo "  Engine Bundle: $ENGINE_DIR"
echo "  Probes Dir:    $PROBES_DIR"
echo "========================================================================"

echo "[STEP 1] Verifying Golden Template Prefix Z:\\ quarantine..."
if [[ -e "$TEMPLATE_PREFIX/dosdevices/z:" || -L "$TEMPLATE_PREFIX/dosdevices/z:" ]]; then
  echo "[FAIL] Security invariant violated: $TEMPLATE_PREFIX/dosdevices/z: exists!" >&2
  exit 1
fi
echo "  [PASS] template-prefix/dosdevices/z: is absent."

echo "[STEP 2] Cloning temporary bottle via APFS Copy-on-Write (cp -cR)..."
t0="$(now_ms)"
cp -cR "$TEMPLATE_PREFIX" "$TEST_BOTTLE"
t1="$(now_ms)"
CLONE_MS=$((t1 - t0))
echo "  [PASS] APFS CoW bottle cloned in ${CLONE_MS} ms -> $TEST_BOTTLE"

ln -s "$PROBES_DIR" "$TEST_BOTTLE/dosdevices/g:"
if [[ -e "$TEST_BOTTLE/dosdevices/z:" || -L "$TEST_BOTTLE/dosdevices/z:" ]]; then
  echo "[FAIL] dosdevices/z: unexpectedly present in cloned bottle!" >&2
  exit 1
fi
echo "  [PASS] Scoped G:\\ mapped to $PROBES_DIR (only C:\\ and G:\\ exposed)."

# Stage DXVK D3D9/D3D8 native PE DLLs via APFS CoW clonefile (cp -c) into bottle system32/syswow64
cp -cf "$DXVK_DIR/x64/d3d9.dll" "$TEST_BOTTLE/drive_c/windows/system32/d3d9.dll"
cp -cf "$DXVK_DIR/x64/d3d8.dll" "$TEST_BOTTLE/drive_c/windows/system32/d3d8.dll"
if [[ -d "$TEST_BOTTLE/drive_c/windows/syswow64" ]]; then
  cp -cf "$DXVK_DIR/x32/d3d9.dll" "$TEST_BOTTLE/drive_c/windows/syswow64/d3d9.dll"
  cp -cf "$DXVK_DIR/x32/d3d8.dll" "$TEST_BOTTLE/drive_c/windows/syswow64/d3d8.dll"
fi
for dll in d3d12.dll d3d12core.dll; do
  if [[ -f "$ENGINE_DIR/graphics/vkd3d-proton/x64/$dll" ]]; then
    cp -c "$ENGINE_DIR/graphics/vkd3d-proton/x64/$dll" "$TEST_BOTTLE/drive_c/windows/system32/$dll"
  fi
done
echo "  [PASS] Staged DXVK 3.2 + vkd3d-proton 3.1 DLLs into bottle system32 & syswow64 via cp -c."

run_probe() {
  local label="$1"
  local exe_win_path="$2"
  local expected_marker="$3"
  local log_file="$4"
  shift 4

  echo "[PROBE] Running $label ($exe_win_path)..."
  local start_ms end_ms elapsed_ms rc
  start_ms="$(now_ms)"
  set +e
  perl -e 'alarm 45; exec @ARGV' env -i \
    HOME="$HOME" \
    USER="${USER:-$(id -un)}" \
    TMPDIR="${TMPDIR:-/tmp}" \
    PATH="$ENGINE_DIR/wine/bin:/usr/bin:/bin:/usr/sbin:/sbin" \
    WINEPREFIX="$TEST_BOTTLE" \
    WINEMSYNC="1" \
    WINEDEBUG="-all" \
    "$@" \
    "$WINE_BIN" "$exe_win_path" >"$log_file" 2>&1
  rc=$?
  set -e
  end_ms="$(now_ms)"
  elapsed_ms=$((end_ms - start_ms))

  if [[ "$rc" -ne 0 ]]; then
    echo "  [FAIL] $label exited with non-zero code $rc (${elapsed_ms} ms). Log ($log_file):" >&2
    cat "$log_file" >&2
    exit 1
  fi

  if ! grep -Fq "$expected_marker" "$log_file"; then
    echo "  [FAIL] $label missing expected marker '$expected_marker'. Log ($log_file):" >&2
    cat "$log_file" >&2
    exit 1
  fi

  grep -E "^\[INFO\]|^\[PASS\]|info:  Game:|info:  DXVK:|info:  Adapter|D3D11CreateDevice|Metal" "$log_file" | sed 's/^/         /' || true
  echo "  [PASS] $label succeeded in ${elapsed_ms} ms (exit 0)."
  LAST_PROBE_MS="$elapsed_ms"
}

# Pre-warm wineserver & prefix once before timing Rung 0 probes.
perl -e 'alarm 45; exec @ARGV' env -i \
  HOME="$HOME" \
  USER="${USER:-$(id -un)}" \
  TMPDIR="${TMPDIR:-/tmp}" \
  PATH="$ENGINE_DIR/wine/bin:/usr/bin:/bin:/usr/sbin:/sbin" \
  WINEPREFIX="$TEST_BOTTLE" \
  WINEDLLOVERRIDES="mscoree,mshtml=" \
  WINEDEBUG="-all" \
  "$ENGINE_DIR/wine/bin/wineboot" -u >/dev/null 2>&1 || true

SUPPORTS_WOW64_32=1
LOADER_BUNDLE="$ENGINE_DIR/wine/lib/wine/aarch64-unix/wine.app"
if [[ -d "$LOADER_BUNDLE" ]]; then
  if ! codesign -d --entitlements - --xml "$LOADER_BUNDLE" 2>/dev/null | grep -q "cross-architecture-support"; then
    SUPPORTS_WOW64_32=0
    echo "  [INFO] Loader runs in highmem 16 KB mode (no cross-architecture-support profile); skipping 32-bit WoW64 probes."
  fi
fi

LAST_PROBE_MS=0

run_probe "1/8 pe_exit64.exe (PE32+ x86_64)" \
  "G:\\pe_exit64.exe" \
  "[PASS] pe_exit" \
  "$LOGS_DIR/pe_exit64.log" \
  WINEDLLOVERRIDES="mscoree,mshtml="
PE64_MS="$LAST_PROBE_MS"

KUSER_MS="skipped"
if [[ -f "$PROBES_DIR/kuser_shared_data_smoke.exe" ]]; then
  run_probe "1b/8 kuser_shared_data_smoke.exe (x86_64 KUSER_SHARED_DATA 0x7ffe0000)" \
    "G:\\kuser_shared_data_smoke.exe" \
    "[PASS] kuser_shared_data" \
    "$LOGS_DIR/kuser_shared_data_smoke.log" \
    WINEDLLOVERRIDES="mscoree,mshtml="
  KUSER_MS="$LAST_PROBE_MS"
fi

SUSPEND_SPIN_MS="skipped"
if [[ -f "$PROBES_DIR/suspend_spinloop_smoke.exe" ]]; then
  run_probe "1c/8 suspend_spinloop_smoke.exe (x86_64 CondJump SuspendThread+GetThreadContext)" \
    "G:\\suspend_spinloop_smoke.exe" \
    "[PASS] suspend_spinloop" \
    "$LOGS_DIR/suspend_spinloop_smoke.log" \
    WINEDLLOVERRIDES="mscoree,mshtml="
  SUSPEND_SPIN_MS="$LAST_PROBE_MS"
fi

WINHTTP_CANCEL_MS="skipped"
if [[ -f "$PROBES_DIR/winhttp_cancel_smoke.exe" ]]; then
  run_probe "1d/9 winhttp_cancel_smoke.exe (x86_64 Async WinHttpReadData+WinHttpCloseHandle)" \
    "G:\\winhttp_cancel_smoke.exe" \
    "[PASS] winhttp_cancel_smoke" \
    "$LOGS_DIR/winhttp_cancel_smoke.log" \
    WINEDLLOVERRIDES="mscoree,mshtml="
  WINHTTP_CANCEL_MS="$LAST_PROBE_MS"
fi

PE32_MS="skipped"
WOW64_SEH_MS="skipped"
if [[ "$SUPPORTS_WOW64_32" -eq 1 ]]; then
  run_probe "2/8 pe_exit32.exe (PE32 i686 WoW64)" \
    "G:\\pe_exit32.exe" \
    "[PASS] pe_exit" \
    "$LOGS_DIR/pe_exit32.log" \
    WINEDLLOVERRIDES="mscoree,mshtml="
  PE32_MS="$LAST_PROBE_MS"

  if [[ -f "$PROBES_DIR/wow64_seh_smoke32.exe" ]]; then
    run_probe "2b/8 wow64_seh_smoke32.exe (WoW64 i386 VEH + PAGE_GUARD)" \
      "G:\\wow64_seh_smoke32.exe" \
      "[PASS] wow64_seh_smoke32" \
      "$LOGS_DIR/wow64_seh_smoke32.log" \
      WINEDLLOVERRIDES="mscoree,mshtml="
    WOW64_SEH_MS="$LAST_PROBE_MS"
  fi
fi

run_probe "3/8 d3d9_smoke.exe (DXVK 3.2 + KosmicKrisp Vulkan 1.4 -> Metal 4)" \
  "G:\\d3d9_smoke.exe" \
  "[PASS] d3d9_smoke presented 30 frames" \
  "$LOGS_DIR/d3d9_smoke.log" \
  WINEDLLOVERRIDES="mscoree,mshtml=;d3d9=n,b" \
  VK_ICD_FILENAMES="$VULKAN_ICD_JSON" \
  DXVK_LOG_LEVEL="info" \
  DXVK_STATE_CACHE_PATH="$SHADER_VAULT_DIR/dxvk" \
  MESA_SHADER_CACHE_DIR="$SHADER_VAULT_DIR/kosmickrisp"
D3D9_MS="$LAST_PROBE_MS"

D3D9_32_MS="skipped"
if [[ "$SUPPORTS_WOW64_32" -eq 1 ]]; then
  run_probe "4/8 d3d9_smoke32.exe (WoW64 i386 DXVK 3.2 + KosmicKrisp -> Metal 4)" \
    "G:\\d3d9_smoke32.exe" \
    "[PASS] d3d9_smoke presented 30 frames" \
    "$LOGS_DIR/d3d9_smoke32.log" \
    WINEDLLOVERRIDES="mscoree,mshtml=;d3d9=n,b" \
    VK_ICD_FILENAMES="$VULKAN_ICD_JSON" \
    DXVK_LOG_LEVEL="info" \
    DXVK_STATE_CACHE_PATH="$SHADER_VAULT_DIR/dxvk" \
    MESA_SHADER_CACHE_DIR="$SHADER_VAULT_DIR/kosmickrisp"
  D3D9_32_MS="$LAST_PROBE_MS"
fi

run_probe "5/8 opengl_smoke.exe (x86_64 OpenGL WGL)" \
  "G:\\opengl_smoke.exe" \
  "[PASS] opengl_smoke presented 30 frames" \
  "$LOGS_DIR/opengl_smoke.log" \
  WINEDLLOVERRIDES="mscoree,mshtml="
OPENGL_MS="$LAST_PROBE_MS"

run_probe "6/8 d3d11_smoke.exe (DXMT 1-Hop -> Metal 4)" \
  "G:\\d3d11_smoke.exe" \
  "[PASS] d3d11_smoke presented 30 frames" \
  "$LOGS_DIR/d3d11_smoke.log" \
  WINEDLLOVERRIDES="mscoree,mshtml=;d3d11,d3d10core,dxgi,winemetal=b,n" \
  DXMT_LOG_LEVEL="info"
D3D11_MS="$LAST_PROBE_MS"

GST_FRAMEWORK="$ENGINE_DIR/wine/lib/GStreamer.framework/Versions/1.0"
run_probe "7/8 mfplat_gc_smoke.exe (MFPlat + XInput + Boehm GC)" \
  "G:\\mfplat_gc_smoke.exe" \
  "NOTOVER_MFPLAT_GC_SMOKE_PASS" \
  "$LOGS_DIR/mfplat_gc_smoke.log" \
  WINEDLLOVERRIDES="mscoree,mshtml=" \
  GST_PLUGIN_SYSTEM_PATH="$GST_FRAMEWORK/lib/gstreamer-1.0" \
  GST_PLUGIN_SCANNER="$GST_FRAMEWORK/libexec/gstreamer-1.0/gst-plugin-scanner" \
  GST_REGISTRY_1_0="$APP_SUPPORT_DIR/Caches/GStreamer/$ENGINE_ID-registry.bin"
MFPLAT_GC_MS="$LAST_PROBE_MS"

run_probe "8/8 notover_test.exe (DXMT + Window + Scoped Drive + Steam Signal Harness)" \
  "G:\\notover_test.exe" \
  "[PASS] notover_test" \
  "$LOGS_DIR/notover_test.log" \
  WINEDLLOVERRIDES="mscoree,mshtml=;d3d11,d3d10core,dxgi,winemetal=b,n" \
  SteamOS="1" SteamDeck="1" SteamGameId="0" SteamAppId="0" \
  NOTOVER_REQUIRE_Z_QUARANTINE="1"
TEST_HARNESS_MS="$LAST_PROBE_MS"

D3D12_MS="skipped"
if [[ "$WITH_D3D12" -eq 1 ]]; then
  run_probe "5/5 d3d12_smoke.exe (vkd3d-proton 3.1 + KosmicKrisp Vulkan 1.4 -> Metal 4)" \
    "G:\\d3d12_smoke.exe" \
    "[PASS] d3d12_smoke presented 30 frames" \
    "$LOGS_DIR/d3d12_smoke.log" \
    WINEDLLOVERRIDES="mscoree,mshtml=;d3d12,d3d12core=n,b" \
    VK_ICD_FILENAMES="$VULKAN_ICD_JSON" \
    VKD3D_DEBUG="warn" \
    VKD3D_SHADER_CACHE_PATH="$SHADER_VAULT_DIR/vkd3d-proton" \
    MESA_SHADER_CACHE_DIR="$SHADER_VAULT_DIR/kosmickrisp"
  D3D12_MS="$LAST_PROBE_MS"
fi

echo "[STEP 3] Reaping wineserver and verifying zero orphan Wine processes..."
reap_start="$(now_ms)"
env -i \
  HOME="$HOME" \
  USER="${USER:-$(id -un)}" \
  TMPDIR="${TMPDIR:-/tmp}" \
  PATH="$ENGINE_DIR/wine/bin:/usr/bin:/bin:/usr/sbin:/sbin" \
  WINEPREFIX="$TEST_BOTTLE" \
  "$WINESERVER_BIN" -k || true

env -i \
  HOME="$HOME" \
  USER="${USER:-$(id -un)}" \
  TMPDIR="${TMPDIR:-/tmp}" \
  PATH="$ENGINE_DIR/wine/bin:/usr/bin:/bin:/usr/sbin:/sbin" \
  WINEPREFIX="$TEST_BOTTLE" \
  "$WINESERVER_BIN" -w || true
reap_end="$(now_ms)"
REAP_MS=$((reap_end - reap_start))

rm -rf "$TEST_BOTTLE"

# Check for any lingering wine or wineserver processes owned by current user
LINGERING="$(ps -axo pid=,comm=,args= | grep -E '(^|[ /])(wine|wine64|wineserver|wine-preloader)([[:space:]]|$)' | grep -v grep || true)"
if [[ -n "$LINGERING" ]]; then
  echo "[FAIL] Lingering Wine processes detected after teardown:" >&2
  echo "$LINGERING" >&2
  exit 1
fi
echo "  [PASS] Zero lingering wine/wineserver processes (${REAP_MS} ms teardown)."

echo "========================================================================"
echo "  [PASS] RUNG 0 HARDWARE SMOKE GATE PASSED ON APPLE M5"
echo "------------------------------------------------------------------------"
printf "  %-42s %8s ms\n" "APFS CoW Bottle Clone (cp -cR):" "$CLONE_MS"
printf "  %-42s %8s ms\n" "1. pe_exit64.exe (cold wineserver boot):" "$PE64_MS"
printf "  %-42s %8s ms\n" "1b. kuser_shared_data_smoke.exe:" "$KUSER_MS"
printf "  %-42s %8s ms\n" "1c. suspend_spinloop_smoke.exe:" "$SUSPEND_SPIN_MS"
printf "  %-42s %8s ms\n" "1d. winhttp_cancel_smoke.exe:" "$WINHTTP_CANCEL_MS"
printf "  %-42s %8s ms\n" "2. pe_exit32.exe (WoW64 warm prefix):" "$PE32_MS"
printf "  %-42s %8s ms\n" "3. d3d9_smoke.exe (DXVK + KosmicKrisp):" "$D3D9_MS"
printf "  %-42s %8s ms\n" "4. d3d9_smoke32.exe (WoW64 i386 DXVK):" "$D3D9_32_MS"
printf "  %-42s %8s ms\n" "5. opengl_smoke.exe (x86_64 OpenGL WGL):" "$OPENGL_MS"
printf "  %-42s %8s ms\n" "6. d3d11_smoke.exe (DXMT 1-Hop Metal 4):" "$D3D11_MS"
printf "  %-42s %8s ms\n" "7. mfplat_gc_smoke.exe (MFPlat/XInput/GC):" "$MFPLAT_GC_MS"
printf "  %-42s %8s ms\n" "8. notover_test.exe (<32KB DXMT Harness):" "$TEST_HARNESS_MS"
printf "  %-42s %8s ms\n" "5. d3d12_smoke.exe (vkd3d + KosmicKrisp):" "$D3D12_MS"
printf "  %-42s %8s ms\n" "wineserver -k/-w Clean Teardown:" "$REAP_MS"
echo "========================================================================"
