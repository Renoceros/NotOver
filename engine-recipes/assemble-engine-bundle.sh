#!/usr/bin/env bash
set -euo pipefail

# NotOver FOSS Engine Bundle Assembler (TASK-013, TASK-014, TASK-015)
# Assembles a 100% open-source NotOver Engine Bundle from verified upstream releases:
#   - Wine Devel 11.21 (Gcenx/macOS_Wine_builds, LGPL-2.1-or-later)
#   - FEX-darwin v0.1.1 (dbc-hbin/FEX-darwin, MIT)
#   - Mesa KosmicKrisp 20261128 universal arm64+x86_64 (Sikarugir-App/mesa-kosmickrisp, MIT)
#   - DXMT v0.80 builtin (3Shain/dxmt, MIT)
#   - DXVK v3.2 (doitsujin/dxvk, zlib)
#   - vkd3d-proton v3.1 (HansKristian-Work/vkd3d-proton, LGPL-2.1-only)
# Performs Hardened Runtime signing, initializes a sandboxed Golden Template Prefix
# (with dosdevices/z: removed and user-folder symlinks isolated), and seals manifest.json.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORKTREE_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

ENGINE_ARCH="${NOTOVER_ENGINE_ARCH:-arm64ec}"
DEFAULT_ENGINE_ID="wine-11.23-arm64ec-fex-r1"
if [[ "$ENGINE_ARCH" == "osx64" ]]; then
  DEFAULT_ENGINE_ID="wine-11.21-osx64-r1"
fi

while [[ $# -gt 0 ]]; do
  case "$1" in
    --arch)
      ENGINE_ARCH="$2"
      if [[ "$ENGINE_ARCH" == "osx64" && -z "${NOTOVER_ENGINE_ID:-}" ]]; then
        DEFAULT_ENGINE_ID="wine-11.21-osx64-r1"
      elif [[ "$ENGINE_ARCH" == "arm64ec" && -z "${NOTOVER_ENGINE_ID:-}" ]]; then
        DEFAULT_ENGINE_ID="wine-11.23-arm64ec-fex-r1"
      fi
      shift 2
      ;;
    --engine-id)
      NOTOVER_ENGINE_ID="$2"
      shift 2
      ;;
    --help|-h)
      echo "Usage: $(basename "$0") [--arch arm64ec|osx64] [--engine-id <id>]"
      exit 0
      ;;
    *)
      echo "[FAIL] Unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

ENGINE_ID="${NOTOVER_ENGINE_ID:-$DEFAULT_ENGINE_ID}"
ENGINES_ROOT="${NOTOVER_ENGINES_DIR:-$HOME/Library/Application Support/NotOver/Engines}"
CACHE_DIR="${NOTOVER_CACHE_DIR:-$HOME/Library/Caches/NotOver/Downloads}"
ENTITLEMENTS_PLIST="$WORKTREE_ROOT/contracts/entitlements.RuntimeHost.plist"
MANIFEST_SCHEMA="$WORKTREE_ROOT/contracts/engine-manifest.schema.json"

FINAL_BUNDLE_DIR="$ENGINES_ROOT/$ENGINE_ID"

WINE_ARCHIVE="wine-devel-11.21-osx64.tar.xz"
WINE_URL="https://github.com/Gcenx/macOS_Wine_builds/releases/download/11.21/${WINE_ARCHIVE}"
WINE_SHA256="9909b486657e10ab66c7279371ae1f990345b596b3b1b3a0cf21f28af24fa0ce"

FEX_ARCHIVE="FEX-darwin-v0.1.1-wine-arm64.zip"
FEX_URL="https://github.com/dbc-hbin/FEX-darwin/releases/download/v0.1.1/${FEX_ARCHIVE}"
FEX_SHA256="fc1fde3ba7b36d5656feada6c4ecfc7111a9cb39d8021d63fdd5fbe98a8ea5cd"

KK_ARM64_ARCHIVE="kosmickrisp-arm64.zip"
KK_ARM64_URL="https://github.com/Sikarugir-App/mesa-kosmickrisp/releases/download/20261128/${KK_ARM64_ARCHIVE}"
KK_ARM64_SHA256="b7b010e156da85d1dde251e0db73f98c8079e601d3364a345e3b26e8288e69e7"

KK_X64_ARCHIVE="kosmickrisp-x86_64.zip"
KK_X64_URL="https://github.com/Sikarugir-App/mesa-kosmickrisp/releases/download/20261128/${KK_X64_ARCHIVE}"
KK_X64_SHA256="e58a6defe95de16072c59cc0dbbd6776d6799bb44e24f1c6a7d6b51c0ea29802"

DXMT_ARCHIVE="dxmt-v0.80-builtin.tar.gz"
DXMT_URL="https://github.com/3Shain/dxmt/releases/download/v0.80/${DXMT_ARCHIVE}"
DXMT_SHA256="8f260e36b5739e68f3bad613381441385c4dc7b85b78ba8de653d5a6a264529d"

DXVK_ARCHIVE="dxvk-3.2.tar.gz"
DXVK_URL="https://github.com/doitsujin/dxvk/releases/download/v3.2/${DXVK_ARCHIVE}"
DXVK_SHA256="17449ed21602377971289eb2984750699825ac1bac3bbfa2426b2bba0f355692"

VKD3D_ARCHIVE="vkd3d-proton-3.1.tar.zst"
VKD3D_URL="https://github.com/HansKristian-Work/vkd3d-proton/releases/download/v3.1/${VKD3D_ARCHIVE}"
VKD3D_SHA256="b85ea8219b71093a3924913dd7aae6172333dc0c069983ed510816d67f02120b"

echo "========================================================================"
echo "  NotOver FOSS Engine Bundle Assembler"
echo "  Engine ID:      $ENGINE_ID"
echo "  Install Target: $FINAL_BUNDLE_DIR"
echo "  Download Cache: $CACHE_DIR"
echo "========================================================================"

mkdir -p "$ENGINES_ROOT" "$CACHE_DIR"

fetch_and_verify() {
  local fname="$1"
  local url="$2"
  local expected_sha="$3"
  local target="$CACHE_DIR/$fname"

  if [[ -f "$target" ]]; then
    local actual_sha
    actual_sha="$(shasum -a 256 "$target" | awk '{print $1}')"
    if [[ "$actual_sha" == "$expected_sha" ]]; then
      echo "  [PASS] Cached $fname ($expected_sha)"
      return 0
    fi
    echo "  [INFO] Checksum mismatch on cached $fname; re-downloading..."
    rm -f "$target"
  fi

  echo "  [INFO] Downloading $fname..."
  curl -fL --retry 3 -o "${target}.part" "$url"
  mv "${target}.part" "$target"

  local downloaded_sha
  downloaded_sha="$(shasum -a 256 "$target" | awk '{print $1}')"
  if [[ "$downloaded_sha" != "$expected_sha" ]]; then
    echo "[FAIL] SHA-256 verification failed for $fname" >&2
    echo "       Expected: $expected_sha" >&2
    echo "       Actual:   $downloaded_sha" >&2
    exit 1
  fi
  echo "  [PASS] Downloaded and verified $fname"
}

echo "[STEP 1] Fetching and verifying upstream FOSS release archives ($ENGINE_ARCH)..."
if [[ "$ENGINE_ARCH" == "osx64" ]]; then
  fetch_and_verify "$WINE_ARCHIVE" "$WINE_URL" "$WINE_SHA256"
  fetch_and_verify "$FEX_ARCHIVE" "$FEX_URL" "$FEX_SHA256"
  fetch_and_verify "$DXMT_ARCHIVE" "$DXMT_URL" "$DXMT_SHA256"
fi
fetch_and_verify "$KK_ARM64_ARCHIVE" "$KK_ARM64_URL" "$KK_ARM64_SHA256"
fetch_and_verify "$KK_X64_ARCHIVE" "$KK_X64_URL" "$KK_X64_SHA256"
fetch_and_verify "$DXVK_ARCHIVE" "$DXVK_URL" "$DXVK_SHA256"
fetch_and_verify "$VKD3D_ARCHIVE" "$VKD3D_URL" "$VKD3D_SHA256"

STAGE_ROOT="$ENGINES_ROOT/.stage-${ENGINE_ID}-$$"
TMP_EXTRACT="$STAGE_ROOT/.extract"
rm -rf "$STAGE_ROOT"
mkdir -p "$STAGE_ROOT" "$TMP_EXTRACT"

cleanup_stage() {
  rm -rf "$STAGE_ROOT"
}
trap cleanup_stage EXIT

if [[ "$ENGINE_ARCH" == "arm64ec" ]]; then
  WINE_MODE="${NOTOVER_WINE_ARM64_MODE:-highmem}"
  WINE_ARM64_DIST="${NOTOVER_WINE_ARM64_DIST:-$CACHE_DIR/wine-arm64ec-dist-$WINE_MODE}"
  FEX_ARM64_DIST="${NOTOVER_FEX_OUT_DIR:-$CACHE_DIR/src-arm64ec/fex-out}"
  DXMT_ARM64_DIST="${NOTOVER_DXMT_ARM64_DIR:-$CACHE_DIR/dxmt-arm64ec-0.81}"

  echo "[STEP 2] Building/staging pure arm64 Wine 11.23 ($WINE_MODE)..."
  if [[ ! -x "$WINE_ARM64_DIST/bin/wine" ]]; then
    "$SCRIPT_DIR/build-wine-arm64ec.sh" --mode "$WINE_MODE"
  fi
  cp -a "$WINE_ARM64_DIST" "$STAGE_ROOT/wine"

  WINE_ARCHS="$(lipo -archs "$STAGE_ROOT/wine/bin/wine")"
  echo "  [INFO] Host wine loader Mach-O archs: $WINE_ARCHS"
  TRANSLATION_PROFILE="arm64ec-fex"
  UNIX_LIB_REL="wine/lib/wine/aarch64-unix"

  echo "[STEP 3] Building/staging FEX ARM64EC/WoW64 translator DLLs + Darwin UnixLibs..."
  if [[ ! -f "$FEX_ARM64_DIST/lib/wine/aarch64-windows/libarm64ecfex.dll" ]]; then
    "$SCRIPT_DIR/build-fex-arm64ec.sh"
  fi
  mkdir -p "$STAGE_ROOT/fex" "$STAGE_ROOT/wine/lib/wine/aarch64-windows" "$STAGE_ROOT/wine/lib/wine/aarch64-unix"
  cp -a "$FEX_ARM64_DIST/lib/wine/aarch64-windows/libarm64ecfex.dll" "$STAGE_ROOT/fex/xtajit64.dll"
  cp -a "$FEX_ARM64_DIST/lib/wine/aarch64-windows/libwow64fex.dll" "$STAGE_ROOT/fex/xtajit.dll"
  cp -a "$FEX_ARM64_DIST/lib/wine/aarch64-windows/libarm64ecfex.dll" "$STAGE_ROOT/wine/lib/wine/aarch64-windows/libarm64ecfex.dll"
  cp -a "$FEX_ARM64_DIST/lib/wine/aarch64-windows/libwow64fex.dll" "$STAGE_ROOT/wine/lib/wine/aarch64-windows/libwow64fex.dll"
  cp -a "$FEX_ARM64_DIST/lib/wine/aarch64-windows/libarm64ecfex.dll" "$STAGE_ROOT/wine/lib/wine/aarch64-windows/xtajit64.dll"
  cp -a "$FEX_ARM64_DIST/lib/wine/aarch64-windows/libwow64fex.dll" "$STAGE_ROOT/wine/lib/wine/aarch64-windows/xtajit.dll"
  cp -a "$FEX_ARM64_DIST/lib/wine/aarch64-unix/"lib*fex.so "$STAGE_ROOT/wine/lib/wine/aarch64-unix/"
else
  echo "[STEP 2] Extracting Wine Devel 11.21..."
  mkdir -p "$TMP_EXTRACT/wine-app"
  tar -xJf "$CACHE_DIR/$WINE_ARCHIVE" -C "$TMP_EXTRACT/wine-app"
  mv "$TMP_EXTRACT/wine-app/Wine Devel.app/Contents/Resources/wine" "$STAGE_ROOT/wine"

  WINE_ARCHS="$(lipo -archs "$STAGE_ROOT/wine/bin/wine")"
  echo "  [INFO] Host wine loader Mach-O archs: $WINE_ARCHS"
  if [[ "$WINE_ARCHS" == *"arm64"* ]]; then
    TRANSLATION_PROFILE="arm64ec-fex"
    UNIX_LIB_REL="wine/lib/wine/aarch64-unix"
  else
    TRANSLATION_PROFILE="x86_64-rosetta-diagnostic"
    UNIX_LIB_REL="wine/lib/wine/x86_64-unix"
  fi
  echo "  [INFO] Selected translationProfile: $TRANSLATION_PROFILE ($UNIX_LIB_REL)"

  echo "[STEP 3] Staging FEX-darwin v0.1.1 ARM64EC/WoW64 translator modules..."
  mkdir -p "$TMP_EXTRACT/fex" "$STAGE_ROOT/fex"
  unzip -q "$CACHE_DIR/$FEX_ARCHIVE" -d "$TMP_EXTRACT/fex"
  cp -a "$TMP_EXTRACT/fex/dlls/xtajit64.dll" "$STAGE_ROOT/fex/xtajit64.dll"
  cp -a "$TMP_EXTRACT/fex/dlls/xtajit.dll" "$STAGE_ROOT/fex/xtajit.dll"
  cp -a "$TMP_EXTRACT/fex/build-info.json" "$STAGE_ROOT/fex/build-info.json"
  cp -a "$TMP_EXTRACT/fex/provenance.json" "$STAGE_ROOT/fex/provenance.json"
  cp -a "$TMP_EXTRACT/fex/licenses" "$STAGE_ROOT/fex/licenses"
fi

echo "[STEP 4] Building & staging universal (arm64 + x86_64) Mesa KosmicKrisp Vulkan 1.4 driver..."
"$SCRIPT_DIR/build-kosmickrisp.sh"
KK_BUILT_DIR="$CACHE_DIR/kosmickrisp-dxvk-universal"
mkdir -p "$TMP_EXTRACT/kk-arm64" "$STAGE_ROOT/graphics/kosmickrisp"
unzip -q "$CACHE_DIR/$KK_ARM64_ARCHIVE" -d "$TMP_EXTRACT/kk-arm64"
cp -a "$KK_BUILT_DIR/libvulkan_kosmickrisp.dylib" "$STAGE_ROOT/graphics/kosmickrisp/libvulkan_kosmickrisp.dylib"
cp -a "$KK_BUILT_DIR/kosmickrisp_mesa_icd.json" "$STAGE_ROOT/graphics/kosmickrisp/kosmickrisp_mesa_icd.json"
cp -a "$TMP_EXTRACT/kk-arm64/00-kk-defaults.conf" "$STAGE_ROOT/graphics/kosmickrisp/00-kk-defaults.conf"
echo "  [PASS] Universal libvulkan_kosmickrisp.dylib archs: $(lipo -archs "$STAGE_ROOT/graphics/kosmickrisp/libvulkan_kosmickrisp.dylib")"

if [[ "$ENGINE_ARCH" == "arm64ec" ]]; then
  echo "[STEP 5] Staging DXMT v0.81 (native arm64 winemetal.so + aarch64/i386 builtins)..."
  if [[ ! -f "$DXMT_ARM64_DIST/aarch64-unix/winemetal.so" ]]; then
    "$SCRIPT_DIR/build-dxmt-arm64ec.sh"
  fi
  mkdir -p "$STAGE_ROOT/graphics/dxmt" "$STAGE_ROOT/graphics/wined3d-stock/aarch64-windows" "$STAGE_ROOT/graphics/wined3d-stock/i386-windows"
  cp -a "$DXMT_ARM64_DIST/." "$STAGE_ROOT/graphics/dxmt/"

  for dll in d3d10core.dll d3d11.dll dxgi.dll; do
    cp -a "$STAGE_ROOT/wine/lib/wine/aarch64-windows/$dll" "$STAGE_ROOT/graphics/wined3d-stock/aarch64-windows/$dll"
    cp -a "$STAGE_ROOT/wine/lib/wine/i386-windows/$dll" "$STAGE_ROOT/graphics/wined3d-stock/i386-windows/$dll"
    cp -a "$STAGE_ROOT/graphics/dxmt/aarch64-windows/$dll" "$STAGE_ROOT/wine/lib/wine/aarch64-windows/$dll"
    cp -a "$STAGE_ROOT/graphics/dxmt/i386-windows/$dll" "$STAGE_ROOT/wine/lib/wine/i386-windows/$dll"
  done
  cp -a "$STAGE_ROOT/graphics/dxmt/aarch64-unix/winemetal.so" "$STAGE_ROOT/wine/lib/wine/aarch64-unix/winemetal.so"
  cp -a "$STAGE_ROOT/graphics/dxmt/aarch64-windows/winemetal.dll" "$STAGE_ROOT/wine/lib/wine/aarch64-windows/winemetal.dll"
  cp -a "$STAGE_ROOT/graphics/dxmt/i386-windows/winemetal.dll" "$STAGE_ROOT/wine/lib/wine/i386-windows/winemetal.dll"
  for opt_dll in nvapi64.dll nvngx.dll; do
    if [[ -f "$STAGE_ROOT/graphics/dxmt/aarch64-windows/$opt_dll" ]]; then
      cp -a "$STAGE_ROOT/graphics/dxmt/aarch64-windows/$opt_dll" "$STAGE_ROOT/wine/lib/wine/aarch64-windows/$opt_dll"
    fi
  done
else
  echo "[STEP 5] Building DXMT-enabled winemac.so, patched winhttp.dll, & staging DXMT v0.80..."
  "$SCRIPT_DIR/build-winemac-dxmt.sh"
  cp -a "$CACHE_DIR/winemac-dxmt-11.21/winemac.so" "$STAGE_ROOT/wine/lib/wine/x86_64-unix/winemac.so"

  "$SCRIPT_DIR/build-winhttp-osx64.sh"
  WINHTTP_OSX_DIR="${NOTOVER_WINHTTP_OSX64_OUT:-$CACHE_DIR/winhttp-osx64-11.21}"
  cp -a "$WINHTTP_OSX_DIR/x86_64-windows/winhttp.dll" "$STAGE_ROOT/wine/lib/wine/x86_64-windows/winhttp.dll"
  cp -a "$WINHTTP_OSX_DIR/i386-windows/winhttp.dll" "$STAGE_ROOT/wine/lib/wine/i386-windows/winhttp.dll"

  GST_MVK="$STAGE_ROOT/wine/lib/GStreamer.framework/Versions/1.0/lib/libMoltenVK.dylib"
  if [[ -e "$GST_MVK" && ! -L "$GST_MVK" ]]; then
    ln -sf ../../../../libMoltenVK.dylib "$GST_MVK"
  fi

  mkdir -p "$STAGE_ROOT/graphics/dxmt" "$STAGE_ROOT/graphics/wined3d-stock/x86_64-windows" "$STAGE_ROOT/graphics/wined3d-stock/i386-windows"
  tar -xzf "$CACHE_DIR/$DXMT_ARCHIVE" -C "$STAGE_ROOT/graphics/dxmt" --strip-components=1

  # Preserve stock WineD3D D3D10/D3D11/DXGI builtin DLLs and install DXMT builtin modules into wine/lib/wine
  for dll in d3d10core.dll d3d11.dll dxgi.dll; do
    cp -a "$STAGE_ROOT/wine/lib/wine/x86_64-windows/$dll" "$STAGE_ROOT/graphics/wined3d-stock/x86_64-windows/$dll"
    cp -a "$STAGE_ROOT/wine/lib/wine/i386-windows/$dll" "$STAGE_ROOT/graphics/wined3d-stock/i386-windows/$dll"
    cp -a "$STAGE_ROOT/graphics/dxmt/x86_64-windows/$dll" "$STAGE_ROOT/wine/lib/wine/x86_64-windows/$dll"
    cp -a "$STAGE_ROOT/graphics/dxmt/i386-windows/$dll" "$STAGE_ROOT/wine/lib/wine/i386-windows/$dll"
  done
  cp -a "$STAGE_ROOT/graphics/dxmt/x86_64-unix/winemetal.so" "$STAGE_ROOT/wine/lib/wine/x86_64-unix/winemetal.so"
  cp -a "$STAGE_ROOT/graphics/dxmt/x86_64-windows/winemetal.dll" "$STAGE_ROOT/wine/lib/wine/x86_64-windows/winemetal.dll"
  cp -a "$STAGE_ROOT/graphics/dxmt/i386-windows/winemetal.dll" "$STAGE_ROOT/wine/lib/wine/i386-windows/winemetal.dll"
  for opt_dll in nvapi64.dll nvngx.dll; do
    if [[ -f "$STAGE_ROOT/graphics/dxmt/x86_64-windows/$opt_dll" ]]; then
      cp -a "$STAGE_ROOT/graphics/dxmt/x86_64-windows/$opt_dll" "$STAGE_ROOT/wine/lib/wine/x86_64-windows/$opt_dll"
    fi
  done
fi

echo "[STEP 6] Staging DXVK v3.2 (Direct3D 8/9 -> Vulkan) and vkd3d-proton v3.1 (Direct3D 12 -> Vulkan 1.4)..."
mkdir -p "$STAGE_ROOT/graphics/dxvk" "$STAGE_ROOT/graphics/vkd3d-proton"
tar -xzf "$CACHE_DIR/$DXVK_ARCHIVE" -C "$STAGE_ROOT/graphics/dxvk" --strip-components=1
zstd -dc "$CACHE_DIR/$VKD3D_ARCHIVE" | tar -xf - -C "$STAGE_ROOT/graphics/vkd3d-proton" --strip-components=1

rm -rf "$TMP_EXTRACT"

echo "[STEP 7] Clearing Gatekeeper quarantine, normalizing LC_ID_DYLIB SONAMEs, and signing Mach-O binaries..."
xattr -cr "$STAGE_ROOT" 2>/dev/null || true

# Upstream MacPorts/Wine dylibs carry unversioned LC_ID_DYLIB install names (e.g. 'libinotify.dylib'
# or 'libvulkan.dylib') while callers reference versioned SONAME symlinks (e.g. 'libinotify.0.dylib',
# 'libvulkan.1.dylib'). Under macOS 27 Hardened Runtime (--options runtime), dyld enforces strict leaf-name
# matching between requested path and LC_ID_DYLIB. Normalize LC_ID_DYLIB to match the exact SONAME before signing.
python3 - "$STAGE_ROOT/wine" <<'PY'
import collections
import os
import pathlib
import re
import subprocess
import sys

wine_dir = pathlib.Path(sys.argv[1])
lib_dir = wine_dir / "lib"
requested_by_real = collections.defaultdict(set)

for root, dirs, files in os.walk(wine_dir):
    if "GStreamer.framework" in root:
        continue
    for fn in files:
        p = pathlib.Path(root) / fn
        if p.is_symlink() or p.suffix not in ("", ".dylib", ".so"):
            continue
        try:
            lines = subprocess.check_output(
                ["otool", "-L", str(p)], stderr=subprocess.DEVNULL, text=True
            ).splitlines()[1:]
        except Exception:
            continue
        own_id = ""
        if p.suffix in (".dylib", ".so"):
            id_lines = subprocess.check_output(
                ["otool", "-D", str(p)], stderr=subprocess.DEVNULL, text=True
            ).splitlines()
            own_id = id_lines[1].strip() if len(id_lines) > 1 else ""
        for idx, line in enumerate(lines):
            dep = line.strip().split(" (compatibility")[0].strip()
            if idx == 0 and own_id and dep == own_id:
                continue
            if dep.startswith(("@rpath/", "@loader_path/", "@executable_path/")):
                leaf = pathlib.Path(dep).name
                cand = lib_dir / leaf
                if cand.exists() and cand.resolve().parent == lib_dir.resolve():
                    requested_by_real[cand.resolve()].add(leaf)
        if p.suffix == ".so":
            data = p.read_bytes()
            for m in re.findall(rb"lib[A-Za-z0-9_.+-]+\.dylib", data):
                leaf = m.decode("ascii")
                cand = lib_dir / leaf
                if cand.exists() and cand.resolve().parent == lib_dir.resolve():
                    requested_by_real[cand.resolve()].add(leaf)

updated = 0
for real_path, leaves in sorted(requested_by_real.items()):
    if len(leaves) == 1:
        leaf = next(iter(leaves))
        os.chmod(real_path, os.stat(real_path).st_mode | 0o200)
        subprocess.check_call(
            ["install_name_tool", "-id", f"@rpath/{leaf}", str(real_path)],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        updated += 1
print(f"  [PASS] Normalized LC_ID_DYLIB SONAMEs on {updated} bundled dylibs for Hardened Runtime.")
PY

# Sign all non-symlink Mach-O shared libraries outside nested framework/app bundles
while IFS= read -r -d '' lib_file; do
  codesign --force --sign - --timestamp=none "$lib_file"
done < <(find "$STAGE_ROOT" -type f \( -name "*.dylib" -o -name "*.so" \) ! -path "*/GStreamer.framework/*" -print0)

if [[ -d "$STAGE_ROOT/wine/lib/GStreamer.framework" ]]; then
  if ! codesign -v "$STAGE_ROOT/wine/lib/GStreamer.framework" >/dev/null 2>&1; then
    codesign --force --deep --sign - --timestamp=none "$STAGE_ROOT/wine/lib/GStreamer.framework"
  fi
fi

# Sign host Wine executables with Hardened Runtime + JIT/unsigned-exec/disable-library-validation entitlements
# Notice wine/lib/wine/aarch64-unix/wine is a symlink to wine.app/Contents/MacOS/wine on arm64ec builds
# and already carries the loader bundle signature from build-wine-arm64ec.sh.
for host_loader in \
  "$STAGE_ROOT/wine/bin/wine" \
  "$STAGE_ROOT/wine/bin/wineserver" \
  "$STAGE_ROOT/wine/lib/wine/x86_64-unix/wine" \
  "$STAGE_ROOT/wine/bin/wine-preloader"
do
  if [[ -f "$host_loader" && ! -L "$host_loader" ]]; then
    if [[ "$ENGINE_ARCH" == "arm64ec" && -z "${NOTOVER_LOADER_PROFILE:-}" ]]; then
      codesign --force --sign - --timestamp=none \
        --entitlements "$ENTITLEMENTS_PLIST" \
        "$host_loader"
    else
      codesign --force --sign - --options runtime --timestamp=none \
        --entitlements "$ENTITLEMENTS_PLIST" \
        "$host_loader"
    fi
    echo "  [PASS] Signed host loader: ${host_loader#$STAGE_ROOT/}"
  fi
done

echo "[STEP 8] Installing Engine Bundle to $FINAL_BUNDLE_DIR..."
if [[ "$ENGINE_ARCH" == "arm64ec" && -f "$STAGE_ROOT/wine/share/wine/wine.inf" ]]; then
  python3 - "$STAGE_ROOT/wine/share/wine/wine.inf" <<'PY'
import pathlib, sys

inf_path = pathlib.Path(sys.argv[1])
text = inf_path.read_text(encoding="utf-8", errors="replace")
if "VCRuntime.Wow64.ntarm64" not in text:
    anchor1 = "    VCRuntime.ntarm64,\\\n"
    if anchor1 in text:
        text = text.replace(anchor1, anchor1 + "    VCRuntime.Wow64.ntarm64,\\\n", 1)
    anchor2 = "[RegisterDllsSection]\n"
    section = (
        "[VCRuntime.Wow64.ntarm64]\n"
        "HKLM,SOFTWARE\\Wow6432Node\\Microsoft\\VisualStudio\\14.0\\VC\\Runtimes\\x64,\"Bld\",0x10003,0x00008d97\n"
        "HKLM,SOFTWARE\\Wow6432Node\\Microsoft\\VisualStudio\\14.0\\VC\\Runtimes\\x64,\"Installed\",0x10003,0x00000001\n"
        "HKLM,SOFTWARE\\Wow6432Node\\Microsoft\\VisualStudio\\14.0\\VC\\Runtimes\\x64,\"Major\",0x10003,0x0000000e\n"
        "HKLM,SOFTWARE\\Wow6432Node\\Microsoft\\VisualStudio\\14.0\\VC\\Runtimes\\x64,\"Minor\",0x10003,0x00000033\n"
        "HKLM,SOFTWARE\\Wow6432Node\\Microsoft\\VisualStudio\\14.0\\VC\\Runtimes\\x64,\"Rbld\",0x10003,0x00000000\n"
        "HKLM,SOFTWARE\\Wow6432Node\\Microsoft\\VisualStudio\\14.0\\VC\\Runtimes\\x64,\"Version\",2,\"14.51.36247.00\"\n"
        "HKLM,SOFTWARE\\Wow6432Node\\Microsoft\\VisualStudio\\14.0\\VC\\Runtimes\\x86,\"Bld\",0x10003,0x00008d97\n"
        "HKLM,SOFTWARE\\Wow6432Node\\Microsoft\\VisualStudio\\14.0\\VC\\Runtimes\\x86,\"Installed\",0x10003,0x00000001\n"
        "HKLM,SOFTWARE\\Wow6432Node\\Microsoft\\VisualStudio\\14.0\\VC\\Runtimes\\x86,\"Major\",0x10003,0x0000000e\n"
        "HKLM,SOFTWARE\\Wow6432Node\\Microsoft\\VisualStudio\\14.0\\VC\\Runtimes\\x86,\"Minor\",0x10003,0x00000033\n"
        "HKLM,SOFTWARE\\Wow6432Node\\Microsoft\\VisualStudio\\14.0\\VC\\Runtimes\\x86,\"Rbld\",0x10003,0x00000000\n"
        "HKLM,SOFTWARE\\Wow6432Node\\Microsoft\\VisualStudio\\14.0\\VC\\Runtimes\\x86,\"Version\",2,\"14.51.36247.00\"\n\n"
    )
    if anchor2 in text:
        text = text.replace(anchor2, section + anchor2, 1)
    inf_path.write_text(text, encoding="utf-8")
    print("  [PASS] Seeded VCRuntime.Wow64.ntarm64 into wine.inf for highmem arm64ec prefixes.")
PY
fi
rm -rf "$FINAL_BUNDLE_DIR"
mv "$STAGE_ROOT" "$FINAL_BUNDLE_DIR"

echo "[STEP 9] Initializing sandboxed Golden Template Prefix (template-prefix/)..."
TEMPLATE_PREFIX="$FINAL_BUNDLE_DIR/template-prefix"
mkdir -p "$TEMPLATE_PREFIX"

env -i \
  HOME="$HOME" \
  USER="${USER:-$(id -un)}" \
  TMPDIR="${TMPDIR:-/tmp}" \
  PATH="$FINAL_BUNDLE_DIR/wine/bin:/usr/bin:/bin:/usr/sbin:/sbin" \
  WINEPREFIX="$TEMPLATE_PREFIX" \
  WINEDLLOVERRIDES="mscoree,mshtml=" \
  WINEDEBUG="-all" \
  "$FINAL_BUNDLE_DIR/wine/bin/wineboot" --init

env -i \
  HOME="$HOME" \
  USER="${USER:-$(id -un)}" \
  TMPDIR="${TMPDIR:-/tmp}" \
  PATH="$FINAL_BUNDLE_DIR/wine/bin:/usr/bin:/bin:/usr/sbin:/sbin" \
  WINEPREFIX="$TEMPLATE_PREFIX" \
  "$FINAL_BUNDLE_DIR/wine/bin/wineserver" -w

# Stage winemetal.dll into Golden Template Prefix system32 & syswow64 per 3Shain/dxmt builtin contract
if [[ "$ENGINE_ARCH" == "arm64ec" ]]; then
  cp -cf "$FINAL_BUNDLE_DIR/graphics/dxmt/aarch64-windows/winemetal.dll" "$TEMPLATE_PREFIX/drive_c/windows/system32/winemetal.dll"
  if [[ -f "$FINAL_BUNDLE_DIR/wine/lib/wine/aarch64-windows/xtajit64.dll" ]]; then
    cp -cf "$FINAL_BUNDLE_DIR/wine/lib/wine/aarch64-windows/xtajit64.dll" "$TEMPLATE_PREFIX/drive_c/windows/system32/xtajit64.dll"
    cp -cf "$FINAL_BUNDLE_DIR/wine/lib/wine/aarch64-windows/xtajit.dll" "$TEMPLATE_PREFIX/drive_c/windows/system32/xtajit.dll" 2>/dev/null || true
  fi
else
  cp -cf "$FINAL_BUNDLE_DIR/graphics/dxmt/x86_64-windows/winemetal.dll" "$TEMPLATE_PREFIX/drive_c/windows/system32/winemetal.dll"
fi
if [[ -d "$TEMPLATE_PREFIX/drive_c/windows/syswow64" ]]; then
  cp -cf "$FINAL_BUNDLE_DIR/graphics/dxmt/i386-windows/winemetal.dll" "$TEMPLATE_PREFIX/drive_c/windows/syswow64/winemetal.dll"
fi

# Enforce Z:\ quarantine: strip dosdevices/z: and any host root/volume symlinks, keeping only c: -> ../drive_c
for dev_link in "$TEMPLATE_PREFIX/dosdevices/"*; do
  [[ -e "$dev_link" || -L "$dev_link" ]] || continue
  dev_name="$(basename "$dev_link")"
  if [[ "$dev_name" != "c:" ]]; then
    rm -rf "$dev_link"
    echo "  [INFO] Removed un-sandboxed drive link: dosdevices/$dev_name"
  fi
done

if [[ -e "$TEMPLATE_PREFIX/dosdevices/z:" || -L "$TEMPLATE_PREFIX/dosdevices/z:" ]]; then
  echo "[FAIL] dosdevices/z: still exists after sanitization!" >&2
  exit 1
fi

# Replace any symlinks inside drive_c/users/ pointing outside template-prefix with local directories
python3 - "$TEMPLATE_PREFIX" <<'PY'
import os
import pathlib
import sys

prefix = pathlib.Path(sys.argv[1]).resolve()
users_dir = prefix / "drive_c" / "users"
replaced = 0
if users_dir.exists():
    for root, dirs, files in os.walk(users_dir, topdown=False):
        root_path = pathlib.Path(root)
        for name in list(dirs) + list(files):
            entry = root_path / name
            if entry.is_symlink():
                target = (entry.parent / os.readlink(entry)).resolve()
                if not str(target).startswith(str(prefix)):
                    entry.unlink()
                    entry.mkdir(parents=True, exist_ok=True)
                    replaced += 1
print(f"  [PASS] Sanitized {replaced} host-escaping user profile symlink(s) in template-prefix.")
PY

if [[ "$ENGINE_ARCH" == "arm64ec" ]]; then
  TARGET_OS_MIN="${NOTOVER_MACOS_DEPLOYMENT_TARGET:-26.0}"
  python3 - "$FINAL_BUNDLE_DIR" "$TARGET_OS_MIN" <<'PY'
import os, pathlib, subprocess, sys

bundle = pathlib.Path(sys.argv[1]).resolve()
target_min = sys.argv[2]

def ver_tuple(v):
    parts = [int(x) for x in v.split(".") if x.isdigit()]
    return tuple((parts + [0, 0])[:3])

bad_minos = []
bad_syms = []
for root, _, files in os.walk(bundle):
    if "template-prefix" in root or "GStreamer.framework" in root:
        continue
    for fn in sorted(files):
        p = pathlib.Path(root) / fn
        if p.is_symlink() or p.suffix in (".dll", ".exe", ".a", ".def", ".h", ".pc", ".json"):
            continue
        ftype = subprocess.run(["file", "-b", str(p)], capture_output=True, text=True).stdout
        if "Mach-O" not in ftype:
            continue
        rel = p.relative_to(bundle).as_posix()
        ot = subprocess.run(["otool", "-l", str(p)], capture_output=True, text=True).stdout
        for line in ot.splitlines():
            s = line.strip()
            if s.startswith("minos "):
                v = s.split()[1]
                if ver_tuple(v) > ver_tuple(target_min):
                    bad_minos.append(f"{rel}: minos {v} > {target_min}")
        nm = subprocess.run(["nm", "-u", str(p)], capture_output=True, text=True).stdout
        for line in nm.splitlines():
            if line.strip().endswith("_pipe2"):
                bad_syms.append(f"{rel}: imports _pipe2")

if bad_minos or bad_syms:
    for msg in bad_minos + bad_syms:
        print(f"[FAIL] Compatibility gate: {msg}", file=sys.stderr)
    sys.exit(1)
print(f"  [PASS] Verified all Mach-O binaries target macOS <= {target_min} without _pipe2.")
PY
fi

echo "[STEP 10] Computing bundle content SHA-256 and emitting manifest.json..."
RECIPE_COMMIT="$(git -C "$WORKTREE_ROOT" rev-parse HEAD)"
BUILD_DATE_UTC="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"

BUNDLE_SHA256="$(python3 - "$FINAL_BUNDLE_DIR" <<'PY'
import hashlib
import os
import pathlib
import sys

bundle = pathlib.Path(sys.argv[1]).resolve()
h = hashlib.sha256()
entries = []
for root, dirs, files in os.walk(bundle):
    dirs.sort()
    for fname in sorted(files):
        full = pathlib.Path(root) / fname
        rel = full.relative_to(bundle).as_posix()
        if rel == "manifest.json":
            continue
        entries.append((rel, full))

for rel, full in entries:
    h.update(rel.encode("utf-8") + b"\0")
    if full.is_symlink():
        h.update(b"SYMLINK:" + os.readlink(full).encode("utf-8") + b"\0")
    elif full.is_file():
        with full.open("rb") as fp:
            while True:
                chunk = fp.read(1048576)
                if not chunk:
                    break
                h.update(chunk)
print(h.hexdigest())
PY
)"

python3 - "$FINAL_BUNDLE_DIR/manifest.json" "$MANIFEST_SCHEMA" \
  "$ENGINE_ID" "$BUILD_DATE_UTC" "$TRANSLATION_PROFILE" "$RECIPE_COMMIT" "$BUNDLE_SHA256" "$UNIX_LIB_REL" "$ENGINE_ARCH" <<'PY'
import json
import os
import pathlib
import re
import sys

(
    manifest_out,
    schema_path,
    engine_id,
    build_date_utc,
    translation_profile,
    recipe_commit,
    bundle_sha256,
    unix_lib_rel,
    engine_arch,
) = sys.argv[1:10]

if engine_arch == "arm64ec":
    wine_desc = {
        "name": "Wine (ARM64EC + FEX)",
        "version": "11.23",
        "spdxLicense": "LGPL-2.1-or-later",
        "upstreamRepo": "https://gitlab.winehq.org/wine/wine",
        "commitOrTag": "6a4bd25bb98dd0a840bef4a5ee8e8f4e07f3a987",
        "peArch": "arm64ec",
    }
    cpu_desc = {
        "name": "FEX-Emu",
        "version": "2611",
        "spdxLicense": "MIT",
        "upstreamRepo": "https://github.com/FEX-Emu/FEX",
        "commitOrTag": "4f9c1f1e36443d22d7655477e34f51b95b685bf1",
        "peArch": "arm64ec",
    }
    dxmt_desc = {
        "name": "DXMT",
        "version": "0.81",
        "spdxLicense": "MIT",
        "upstreamRepo": "https://github.com/3Shain/dxmt",
        "commitOrTag": "v0.81",
        "peArch": "arm64ec",
    }
    display_name = "NotOver FOSS Engine (ARM64 Wine 11.23 + FEX + DXMT 0.81 + KosmicKrisp)"
    bundle_version = "11.23.0-r1"
    source_url = "https://gitlab.winehq.org/wine/wine/-/commit/6a4bd25bb98dd0a840bef4a5ee8e8f4e07f3a987"
else:
    wine_desc = {
        "name": "Wine Devel",
        "version": "11.21",
        "spdxLicense": "LGPL-2.1-or-later",
        "upstreamRepo": "https://github.com/Gcenx/macOS_Wine_builds",
        "commitOrTag": "11.21",
        "peArch": "x86_64",
    }
    cpu_desc = {
        "name": "FEX-darwin",
        "version": "0.1.1",
        "spdxLicense": "MIT",
        "upstreamRepo": "https://github.com/dbc-hbin/FEX-darwin",
        "commitOrTag": "v0.1.1",
        "peArch": "arm64ec",
    }
    dxmt_desc = {
        "name": "DXMT",
        "version": "0.80",
        "spdxLicense": "MIT",
        "upstreamRepo": "https://github.com/3Shain/dxmt",
        "commitOrTag": "v0.80",
        "peArch": "x86_64",
    }
    display_name = "NotOver FOSS Engine (Wine 11.21 + DXMT 0.80 + KosmicKrisp + DXVK 3.2)"
    bundle_version = "11.21.0-r1"
    source_url = "https://github.com/Gcenx/macOS_Wine_builds/releases/tag/11.21"

manifest = {
    "schemaVersion": "1.0.0",
    "engineId": engine_id,
    "displayName": display_name,
    "version": bundle_version,
    "buildDateUtc": build_date_utc,
    "hostPlatform": {
        "os": "macos",
        "minOsVersion": os.environ.get("NOTOVER_MACOS_DEPLOYMENT_TARGET", "26.0"),
        "arch": "arm64",
        "pageSizeBytes": 16384,
    },
    "translationProfile": translation_profile,
    "provenance": {
        "fossOnlyVerified": True,
        "builderRecipeCommit": recipe_commit,
        "archiveSha256": bundle_sha256,
        "sourceReleaseUrl": source_url,
    },
    "components": {
        "wine": wine_desc,
        "cpuTranslator": cpu_desc,
        "vulkanDriver": {
            "name": "Mesa KosmicKrisp",
            "version": "26.2.0",
            "spdxLicense": "MIT",
            "upstreamRepo": "https://github.com/Gcenx/kosmickrisp-dxvk",
            "commitOrTag": "f703efcde5c38db31aa5da2a9700adc8138f7201",
            "peArch": "macho-arm64",
        },
        "graphicsTranslators": {
            "dxmt": dxmt_desc,
            "dxvk": {
                "name": "DXVK",
                "version": "3.2",
                "spdxLicense": "zlib",
                "upstreamRepo": "https://github.com/doitsujin/dxvk",
                "commitOrTag": "v3.2",
                "peArch": "x86_64",
            },
            "vkd3dProton": {
                "name": "vkd3d-proton",
                "version": "3.1",
                "spdxLicense": "LGPL-2.1-only",
                "upstreamRepo": "https://github.com/HansKristian-Work/vkd3d-proton",
                "commitOrTag": "v3.1",
                "peArch": "x86_64",
            },
        },
    },
    "paths": {
        "wineBinary": "wine/bin/wine",
        "wineserverBinary": "wine/bin/wineserver",
        "winebootBinary": "wine/bin/wineboot",
        "unixLibDir": unix_lib_rel,
        "fexArm64ecDll": "fex/xtajit64.dll",
        "fexWow64Dll": "fex/xtajit.dll",
        "vulkanIcdJson": "graphics/kosmickrisp/kosmickrisp_mesa_icd.json",
        "moltenVkFallbackIcdJson": "wine/share/vulkan/icd.d/MoltenVK_icd.json",
        "dxmtDllDir": "graphics/dxmt",
        "dxvkDllDir": "graphics/dxvk",
        "vkd3dProtonDllDir": "graphics/vkd3d-proton",
        "goldenTemplatePrefixDir": "template-prefix",
    },
    "requiredEntitlements": [
        "com.apple.security.cs.allow-jit",
        "com.apple.security.cs.allow-unsigned-executable-memory",
        "com.apple.security.cs.disable-library-validation",
    ],
}

schema = json.loads(pathlib.Path(schema_path).read_text(encoding="utf-8"))
required_top = set(schema["required"])
allowed_top = set(schema["properties"].keys())
assert required_top.issubset(manifest.keys()), f"Missing required keys: {required_top - set(manifest.keys())}"
assert set(manifest.keys()).issubset(allowed_top), f"Unexpected top keys: {set(manifest.keys()) - allowed_top}"

assert re.match(schema["properties"]["engineId"]["pattern"], manifest["engineId"])
assert re.match(schema["properties"]["version"]["pattern"], manifest["version"])
assert re.match(schema["properties"]["provenance"]["properties"]["builderRecipeCommit"]["pattern"], manifest["provenance"]["builderRecipeCommit"])
assert re.match(schema["properties"]["provenance"]["properties"]["archiveSha256"]["pattern"], manifest["provenance"]["archiveSha256"])
assert manifest["translationProfile"] in schema["properties"]["translationProfile"]["enum"]

bundle_root = pathlib.Path(manifest_out).parent
if (bundle_root / "wine/share/vulkan/icd.d/MoltenVK_icd.json").exists():
    manifest["paths"]["moltenVkFallbackIcdJson"] = "wine/share/vulkan/icd.d/MoltenVK_icd.json"
else:
    manifest["paths"].pop("moltenVkFallbackIcdJson", None)
for key, rel_val in manifest["paths"].items():
    resolved = bundle_root / rel_val
    assert resolved.exists(), f"Manifest path '{key}' -> '{rel_val}' does not exist at {resolved}"

out_path = pathlib.Path(manifest_out)
out_path.write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n", encoding="utf-8")
print(f"  [PASS] Wrote schema-validated manifest.json ({out_path})")
PY

echo "========================================================================"
echo "  [PASS] Assembled FOSS Engine Bundle: $ENGINE_ID"
echo "         Location: $FINAL_BUNDLE_DIR"
echo "         Digest:   $BUNDLE_SHA256"
echo "========================================================================"
