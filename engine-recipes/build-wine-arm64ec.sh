#!/usr/bin/env bash
set -euo pipefail

# Build pure arm64 Mach-O Wine 11.23+ (arm64ec,aarch64,i386) natively for Apple Silicon.
# Supports two loader memory modes:
#   highmem (default when NOTOVER_LOADER_PROFILE is unset): builds with WINE_HIGH_USER_SHARED_DATA
#           (16 KB host pages + unrestricted com.apple.security.custom-x18-abi-toggle) so
#           64-bit x86_64/arm64 Windows apps run on stock macOS with SIP + AMFI enabled.
#   4k      (auto-enabled with --profile <file.provisionprofile> or --mode 4k): builds 4 KB
#           low-4GB Wine with full i386 WoW64 support using com.apple.developer.cross-architecture-support.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
CACHE_DIR="${NOTOVER_CACHE_DIR:-$HOME/Library/Caches/NotOver/Downloads}"
SRC_CACHE="$CACHE_DIR/src-arm64ec"

WINE_COMMIT="6a4bd25bb98dd0a840bef4a5ee8e8f4e07f3a987"
WINE_ARCHIVE="wine-11.23-6a4bd25.tar.gz"
WINE_URL="https://gitlab.winehq.org/wine/wine/-/archive/${WINE_COMMIT}/wine-${WINE_COMMIT}.tar.gz"
WINE_SHA256="96445184defe20f58b88c69a00a5a20b4b811158c3fd2b78f46a1002aea37362"
PATCH_REPO_DIR="${NOTOVER_HADRON_DIR:-$SRC_CACHE/hadron-patches}"
MINGW_CLANG="${NOTOVER_MINGW_CLANG:-$REPO_ROOT/.toolchains/llvm-mingw/bin/clang}"
BREW_PREFIX="${HOMEBREW_PREFIX:-/opt/homebrew}"

MODE="${NOTOVER_WINE_ARM64_MODE:-highmem}"
LOADER_PROFILE="${NOTOVER_LOADER_PROFILE:-}"
SIGN_IDENTITY="${NOTOVER_CODESIGN_IDENTITY:-}"
RECONFIGURE=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode)
      MODE="$2"
      shift 2
      ;;
    --profile)
      LOADER_PROFILE="$2"
      MODE="4k"
      shift 2
      ;;
    --reconfigure)
      RECONFIGURE=1
      shift
      ;;
    --help|-h)
      echo "Usage: $(basename "$0") [--mode highmem|4k] [--profile <loader.provisionprofile>] [--reconfigure]"
      exit 0
      ;;
    *)
      echo "[FAIL] Unknown argument: $1" >&2
      exit 2
      ;;
  esac
done

if [[ "$MODE" != "highmem" && "$MODE" != "4k" ]]; then
  echo "[FAIL] Unsupported mode '$MODE' (expected highmem or 4k)" >&2
  exit 2
fi

if [[ -n "${DEVELOPER_DIR:-}" ]]; then
  export DEVELOPER_DIR
elif [[ -d "/Applications/Xcode.app/Contents/Developer" ]]; then
  export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
fi

TARGET_OS_MIN="${NOTOVER_MACOS_DEPLOYMENT_TARGET:-26.0}"
export MACOSX_DEPLOYMENT_TARGET="$TARGET_OS_MIN"
if [[ -z "${SDKROOT:-}" && "$TARGET_OS_MIN" == 26.* && -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk" ]]; then
  export SDKROOT="/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk"
fi
SDK_FLAGS=""
if [[ -n "${SDKROOT:-}" ]]; then
  SDK_FLAGS="-isysroot $SDKROOT"
fi

if [[ ! -x "$MINGW_CLANG" ]]; then
  echo "[FAIL] Missing llvm-mingw compiler at $MINGW_CLANG (run bootstrap-toolchains.sh)" >&2
  exit 1
fi

WINE_SRC="$SRC_CACHE/wine"
WINE_BUILD="$SRC_CACHE/wine-build-$MODE"
WINE_DIST="${NOTOVER_WINE_ARM64_DIST:-$CACHE_DIR/wine-arm64ec-dist-$MODE}"

mkdir -p "$CACHE_DIR" "$SRC_CACHE"

archive_path="$CACHE_DIR/$WINE_ARCHIVE"
if [[ -f "$archive_path" ]]; then
  actual_sha="$(shasum -a 256 "$archive_path" | awk '{print $1}')"
  [[ "$actual_sha" == "$WINE_SHA256" ]] || rm -f "$archive_path"
fi
if [[ ! -f "$archive_path" ]]; then
  echo "[STEP 1] Fetching Wine 11.23 source archive..."
  curl -fL --retry 3 -o "${archive_path}.part" "$WINE_URL"
  mv "${archive_path}.part" "$archive_path"
  actual_sha="$(shasum -a 256 "$archive_path" | awk '{print $1}')"
  if [[ "$actual_sha" != "$WINE_SHA256" ]]; then
    echo "[FAIL] SHA-256 mismatch on $WINE_ARCHIVE" >&2
    exit 1
  fi
fi

if [[ ! -d "$PATCH_REPO_DIR/patches/wine" ]]; then
  git clone --depth 1 --filter=blob:none --sparse https://github.com/Broyojo/hadron.git "$PATCH_REPO_DIR"
  git -C "$PATCH_REPO_DIR" sparse-checkout set patches packaging scripts
fi

if [[ ! -f "$WINE_SRC/.notover-patched" ]]; then
  echo "[STEP 2] Extracting and patching Wine 11.23 for macOS ARM64EC/FEX/DXMT..."
  rm -rf "$WINE_SRC"
  mkdir -p "$WINE_SRC"
  tar -xzf "$archive_path" --strip-components=1 -C "$WINE_SRC"
  git -C "$WINE_SRC" init -q
  git -C "$WINE_SRC" config user.email "build@notover.local"
  git -C "$WINE_SRC" config user.name "NotOver"
  git -C "$WINE_SRC" add -A
  git -C "$WINE_SRC" commit -q -m "upstream wine 11.23"
  for p in "$PATCH_REPO_DIR/patches/wine/"*.patch; do
    git -C "$WINE_SRC" apply "$p"
  done
  if [[ -f "$SCRIPT_DIR/patches/wine-11.23-highmem-no-4k.patch" ]]; then
    git -C "$WINE_SRC" apply "$SCRIPT_DIR/patches/wine-11.23-highmem-no-4k.patch"
  fi
  for p in "$SCRIPT_DIR/patches/wine/"*.patch; do
    if [[ -f "$p" ]]; then
      git -C "$WINE_SRC" apply "$p"
    fi
  done
  touch "$WINE_SRC/.notover-patched"
fi

DEFS=""
if [[ "$MODE" == "highmem" ]]; then
  DEFS="-DWINE_HIGH_USER_SHARED_DATA"
fi

mkdir -p "$WINE_BUILD"
cd "$WINE_BUILD"

MINGW_DIR="$(cd "$(dirname "$MINGW_CLANG")" && pwd)"
export PATH="$MINGW_DIR:$BREW_PREFIX/opt/bison/bin:/usr/bin:/bin:$BREW_PREFIX/bin:$PATH"

PKG_PATHS=(
  "$BREW_PREFIX/opt/freetype/lib/pkgconfig"
  "$BREW_PREFIX/opt/gnutls/lib/pkgconfig"
  "$BREW_PREFIX/opt/sdl2-compat/lib/pkgconfig"
  "$BREW_PREFIX/opt/ffmpeg/lib/pkgconfig"
  "$BREW_PREFIX/opt/vulkan-loader/lib/pkgconfig"
  "$BREW_PREFIX/lib/pkgconfig"
)
PKG_CONFIG_PATH_VAL="$(IFS=:; echo "${PKG_PATHS[*]}")"

if [[ ! -f Makefile || "$RECONFIGURE" -eq 1 || "$WINE_SRC/configure" -nt config.status ]] || grep -q '^#define HAVE_PIPE2 1' include/config.h 2>/dev/null; then
  echo "[STEP 3] Configuring Wine ($MODE) for arm64ec,aarch64,i386 (macOS $TARGET_OS_MIN+)..."
  rm -f config.cache
  PKG_CONFIG_PATH="$PKG_CONFIG_PATH_VAL" \
  CFLAGS="-g -O2 -mmacosx-version-min=$TARGET_OS_MIN $SDK_FLAGS" \
  CXXFLAGS="-g -O2 -mmacosx-version-min=$TARGET_OS_MIN $SDK_FLAGS" \
  OBJCFLAGS="-g -O2 -mmacosx-version-min=$TARGET_OS_MIN $SDK_FLAGS" \
  CPPFLAGS="-I$BREW_PREFIX/include -DTARGET_OS_BRIDGE=0 -mmacosx-version-min=$TARGET_OS_MIN $SDK_FLAGS $DEFS" \
  LDFLAGS="-L$BREW_PREFIX/lib -Wl,-headerpad_max_install_names -mmacosx-version-min=$TARGET_OS_MIN $SDK_FLAGS" \
  CROSSCFLAGS="-g -O2 $DEFS" \
  ac_cv_func_pipe2=no \
  "$WINE_SRC/configure" \
    CC=/usr/bin/clang \
    CXX=/usr/bin/clang++ \
    --prefix="$WINE_DIST" \
    --enable-archs=arm64ec,aarch64,i386 \
    --with-mingw="$MINGW_CLANG" \
    --with-vulkan \
    --with-freetype \
    --with-gnutls \
    --without-x \
    --disable-tests \
    BISON="$BREW_PREFIX/opt/bison/bin/bison" \
    FLEX=/usr/bin/flex
fi

JOBS="${JOBS:-$(sysctl -n hw.ncpu)}"
echo "[STEP 4] Building Wine ($MODE) with $JOBS parallel jobs..."
make -j"$JOBS"

rm -rf "$WINE_DIST"
make install >/dev/null

echo "[STEP 5] Relocating Homebrew shared libraries & signing wine.app ($MODE)..."
UNIX_LIB_DIR="$WINE_DIST/lib/wine/aarch64-unix"
ln -sfn wine.app/Contents/MacOS/wine "$UNIX_LIB_DIR/wine"

python3 - "$WINE_DIST" "$BREW_PREFIX" <<'PY'
import os
import pathlib
import re
import shutil
import subprocess
import sys

dist = pathlib.Path(sys.argv[1]).resolve()
brew = pathlib.Path(sys.argv[2]).resolve()
lib_dir = dist / "lib"
unix_dir = lib_dir / "wine" / "aarch64-unix"
lib_dir.mkdir(parents=True, exist_ok=True)

# Copy runtime dylibs referenced directly or via SONAME_* in Wine config.h.
config_h = pathlib.Path("include/config.h")
sonames = set()
if config_h.exists():
    for line in config_h.read_text(encoding="utf-8", errors="ignore").splitlines():
        m = re.match(r'^#define\s+SONAME_[A-Z0-9_]+\s+"([^"]+)"', line)
        if m:
            sonames.add(m.group(1))

search_dirs = [
    brew / "lib",
    brew / "opt" / "freetype" / "lib",
    brew / "opt" / "gnutls" / "lib",
    brew / "opt" / "vulkan-loader" / "lib",
    brew / "opt" / "sdl2-compat" / "lib",
    brew / "opt" / "libpng" / "lib",
    brew / "opt" / "brotli" / "lib",
    brew / "opt" / "nettle" / "lib",
    brew / "opt" / "gmp" / "lib",
    brew / "opt" / "p11-kit" / "lib",
    brew / "opt" / "libtasn1" / "lib",
    brew / "opt" / "libidn2" / "lib",
    brew / "opt" / "libunistring" / "lib",
    brew / "opt" / "ffmpeg" / "lib",
]

copied = {}

def resolve_homebrew_dep(dep, caller_real=None):
    if dep.startswith("/usr/lib/") or dep.startswith("/System/Library/"):
        return None
    if dep.startswith(("/opt/homebrew/", "/usr/local/")) and os.path.exists(dep):
        return pathlib.Path(dep)
    if dep.startswith(("@rpath/", "@loader_path/", "@executable_path/")):
        leaf = pathlib.Path(dep).name
        candidates = []
        if caller_real is not None:
            candidates.extend([caller_real.parent, caller_real.parent.parent / "lib"])
        candidates.extend(search_dirs)
        for d in candidates:
            cand = d / leaf
            if cand.exists():
                return cand
        for cell in brew.glob("opt/*/lib"):
            cand = cell / leaf
            if cand.exists():
                return cand
    elif os.path.exists(dep):
        return pathlib.Path(dep)
    return None

def stage_dylib(src_path: pathlib.Path, leaf_name: str):
    real_src = src_path.resolve()
    dst = lib_dir / leaf_name
    if not dst.exists():
        shutil.copy2(real_src, dst)
        os.chmod(dst, os.stat(dst).st_mode | 0o200)
        subprocess.run(
            ["install_name_tool", "-id", f"@rpath/{leaf_name}", str(dst)],
            check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL
        )
    copied[leaf_name] = real_src

for s in sorted(sonames):
    cand = resolve_homebrew_dep(f"@rpath/{s}")
    if cand is not None:
        stage_dylib(cand, s)
        sym = unix_dir / s
        if not sym.exists() and not sym.is_symlink():
            os.symlink(f"../../{s}", sym)

# Scan all Mach-O binaries in dist/ and recursively relocate Homebrew/Cellar refs to @rpath.
targets = []
for root, _, files in os.walk(dist):
    for fn in files:
        p = pathlib.Path(root) / fn
        if p.is_symlink() or p.suffix in (".dll", ".exe", ".a", ".def", ".h", ".pc"):
            continue
        targets.append(p)

seen = set()
while targets:
    p = targets.pop(0)
    if p in seen or not p.exists():
        continue
    seen.add(p)
    try:
        out = subprocess.check_output(["otool", "-L", str(p)], stderr=subprocess.DEVNULL, text=True)
    except Exception:
        continue
    caller_real = copied.get(p.name)
    lines = out.splitlines()[1:]
    changes = []
    for idx, line in enumerate(lines):
        dep = line.strip().split(" (compatibility")[0].strip()
        if idx == 0 and p.suffix in (".dylib", ".so"):
            continue
        resolved = resolve_homebrew_dep(dep, caller_real)
        if resolved is None:
            continue
        leaf = pathlib.Path(dep).name
        stage_dylib(resolved, leaf)
        if (lib_dir / leaf) not in seen:
            targets.append(lib_dir / leaf)
        if not dep.startswith("@rpath/"):
            changes.append((dep, f"@rpath/{leaf}"))
    if changes:
        os.chmod(p, os.stat(p).st_mode | 0o200)
        for old_dep, new_dep in changes:
            subprocess.run(
                ["install_name_tool", "-change", old_dep, new_dep, str(p)],
                check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL
            )
    rel_to_lib = os.path.relpath(lib_dir, p.parent)
    rpath_val = "@loader_path" if rel_to_lib == "." else f"@loader_path/{rel_to_lib}"
    subprocess.run(
        ["install_name_tool", "-add_rpath", rpath_val, str(p)],
        check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL
    )
print(f"  [PASS] Relocated {len(copied)} runtime dylib(s) into {lib_dir}")

# Normalize Homebrew-copied dylibs whose LC_BUILD_VERSION minos exceeds TARGET_OS_MIN (e.g. 27.0/27.2 -> 26.0)
target_min = os.environ.get("MACOSX_DEPLOYMENT_TARGET", "26.0")
def ver_tuple(v):
    parts = [int(x) for x in v.split(".") if x.isdigit()]
    return tuple((parts + [0, 0])[:3])

rewritten = 0
for dylib_path in sorted(lib_dir.glob("*.dylib")):
    if dylib_path.is_symlink():
        continue
    try:
        ot = subprocess.check_output(["otool", "-l", str(dylib_path)], stderr=subprocess.DEVNULL, text=True)
    except Exception:
        continue
    minos_vals = []
    for line in ot.splitlines():
        s = line.strip()
        if s.startswith("minos "):
            minos_vals.append(s.split()[1])
    if any(ver_tuple(v) > ver_tuple(target_min) for v in minos_vals):
        tmp_out = dylib_path.with_suffix(".vtool.tmp")
        res = subprocess.run(
            ["xcrun", "vtool", "-set-build-version", "macos", target_min, "26.5", "-replace", "-output", str(tmp_out), str(dylib_path)],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL
        )
        if res.returncode == 0 and tmp_out.exists():
            os.replace(tmp_out, dylib_path)
            rewritten += 1
        elif tmp_out.exists():
            tmp_out.unlink()
if rewritten:
    print(f"  [PASS] Normalized LC_BUILD_VERSION minos <= {target_min} on {rewritten} bundled dylib(s)")
PY

LOADER_APP="$UNIX_LIB_DIR/wine.app"
if [[ "$MODE" == "4k" && -n "$LOADER_PROFILE" && -f "$LOADER_PROFILE" ]]; then
  WORK_SIGN="$WINE_BUILD/loader-sign"
  mkdir -p "$WORK_SIGN"
  security cms -D -i "$LOADER_PROFILE" > "$WORK_SIGN/profile.plist"
  python3 - "$WORK_SIGN/profile.plist" "$WORK_SIGN/entitlements.plist" "$WORK_SIGN/bundle-id" <<'PY'
import plistlib, sys
profile = plistlib.load(open(sys.argv[1], "rb"))
ents = dict(profile["Entitlements"])
appid = ents["com.apple.application-identifier"]
open(sys.argv[3], "w").write(appid.split(".", 1)[1])
ents["com.apple.security.custom-x18-abi-toggle"] = True
ents["com.apple.security.cs.allow-jit"] = True
ents["com.apple.security.cs.allow-unsigned-executable-memory"] = True
ents["com.apple.security.cs.allow-dyld-environment-variables"] = True
ents["com.apple.security.cs.disable-library-validation"] = True
plistlib.dump(ents, open(sys.argv[2], "wb"))
PY
  bundle_id="$(cat "$WORK_SIGN/bundle-id")"
  cp "$LOADER_PROFILE" "$LOADER_APP/Contents/embedded.provisionprofile"
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $bundle_id" "$LOADER_APP/Contents/Info.plist" 2>/dev/null || true
  if [[ -z "$SIGN_IDENTITY" ]]; then
    SIGN_IDENTITY="$(security find-identity -v -p codesigning | awk '/Apple Development/ { print $2; exit }')"
  fi
  codesign --force --sign "${SIGN_IDENTITY:--}" --options runtime \
    --entitlements "$WORK_SIGN/entitlements.plist" "$LOADER_APP"
else
  HIGHMEM_ENTS="$WINE_BUILD/highmem.entitlements.plist"
  cat > "$HIGHMEM_ENTS" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>com.apple.security.custom-x18-abi-toggle</key>
  <true/>
  <key>com.apple.security.cs.allow-jit</key>
  <true/>
  <key>com.apple.security.cs.allow-unsigned-executable-memory</key>
  <true/>
  <key>com.apple.security.cs.disable-library-validation</key>
  <true/>
</dict>
</plist>
EOF
  codesign --force --sign - --timestamp=none --entitlements "$HIGHMEM_ENTS" "$LOADER_APP"
fi

echo "  [PASS] Built pure arm64 Wine ($MODE) in $WINE_DIST"
echo "         wine loader archs: $(lipo -archs "$LOADER_APP/Contents/MacOS/wine")"
echo "         winemac.so archs:  $(lipo -archs "$UNIX_LIB_DIR/winemac.so")"
