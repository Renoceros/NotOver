# Reproducible Open-Source Engine Bundle Build Specification

This specification documents the exact upstream repositories, SPDX licenses, compiler toolchains, and build invocations used to assemble a **100% open-source NotOver Engine Bundle** for macOS 27 (`arm64`) with zero CrossOver or proprietary Apple GPTK (`D3DMetal`) components.

---

## 1. Upstream Open-Source Bill of Materials (SBOM)

| Component | Upstream Source | SPDX License | Target Binary Format | Role in Engine Bundle |
| :--- | :--- | :--- | :--- | :--- |
| **Wine** (11.x) | `https://gitlab.winehq.org/wine/wine` | `LGPL-2.1-or-later` | Host: `macho-arm64`; Guest: `arm64ec,aarch64,i386` PE | Core Windows NT/Win32 kernel, user32, audio, HID, `winevulkan`, `winemac.drv` |
| **FEX-darwin** | `https://github.com/FEX-Emu/FEX` (+ Darwin ARM64EC integration patches, e.g., `dbc-hbin/FEX-darwin`) | `MIT` | `aarch64-w64-mingw32` PE (`libarm64ecfex.dll` / `xtajit64.dll`, `libwow64fex.dll` / `xtajit.dll`) | In-process x86_64 and 32-bit x86 (`WoW64`) -> ARM64 JIT translator |
| **KosmicKrisp** (Mesa 26+) | `https://gitlab.freedesktop.org/mesa/mesa` | `MIT` | `macho-arm64` (`libvulkan_kosmickrisp.dylib` + ICD `.json`) | Conformant Vulkan 1.4-on-Metal 4 host driver |
| **DXMT** | `https://github.com/3Shain/dxmt` | `MIT` | `arm64ec` PE (`d3d11.dll`, `d3d10core.dll`, `dxgi.dll`) + `macho-arm64` (`winemetal.so`) | Direct 1-hop D3D10/D3D11 -> Metal 4 + MetalFX translator |
| **DXVK** | `https://github.com/doitsujin/dxvk` | `zlib` | `arm64ec-w64-mingw32` & `i686-w64-mingw32` PE (`d3d9.dll`, `d3d8.dll`) | Direct3D 8 / 9 -> Vulkan translator (runs natively as ARM64EC code) |
| **vkd3d-proton** | `https://github.com/HansKristian-Work/vkd3d-proton` | `LGPL-2.1-only` | `arm64ec-w64-mingw32` PE (`d3d12.dll`, `d3d12core.dll`) | Direct3D 12 -> Vulkan 1.4 translator |
| **D9MT** *(Optional A/B)* | `https://github.com/Sikarugir-App/d9mt` | `MIT` / `zlib` | `arm64ec` / `i686` PE (`d3d9.dll`) | Experimental 1-hop Direct3D 9 -> Metal backend |
| **MoltenVK** *(Fallback ICD)* | `https://github.com/KhronosGroup/MoltenVK` | `Apache-2.0` | `macho-arm64` (`libMoltenVK.dylib` + ICD `.json`) | Secondary fallback Vulkan ICD for legacy shader regression triage |

---

## 2. Host Build Toolchain Prerequisites (macOS 27 `arm64`)

All components cross-compile deterministically on an Apple Silicon Mac without requiring a Linux VM:

```bash
# 1. Core build systems & SPIR-V / LLVM stack for Mesa KosmicKrisp & DXMT
brew install cmake meson ninja pkgconf python@3.13 \
             llvm libclc spirv-tools spirv-llvm-translator \
             freetype sdl2 gstreamer molten-vk zstd

# 2. llvm-mingw toolchain supporting arm64ec-w64-mingw32, aarch64-w64-mingw32, x86_64-w64-mingw32, i686-w64-mingw32
# Pinned release archive from https://github.com/mstorsjo/llvm-mingw/releases
export LLVM_MINGW_ROOT="$PWD/.toolchains/llvm-mingw"
export PATH="$LLVM_MINGW_ROOT/bin:$(brew --prefix llvm)/bin:$PATH"
```

---

## 3. Component Compilation Contracts

### 3.1 Wine 11+ (`arm64ec,aarch64,i386` + Darwin 16KB & Low-4GB Invariants)
- **Critical Linker Invariants:**
  - Host Mach-O `wine` loader MUST link with `-Wl,-pagezero_size,0x4000` so 32-bit `WoW64` guest allocations below `0x100000000` succeed.
  - Builtin PE DLLs (`arm64ec` / `aarch64`) MUST align sections to `0x4000` (16KB) to satisfy XNU `mmap()` page alignment on APFS:
```bash
./configure \
  --prefix="$STAGE/wine" \
  --enable-archs=arm64ec,aarch64,i386 \
  --without-x \
  --without-oss \
  --with-coreaudio \
  --with-macdrv \
  --with-vulkan \
  --with-sdl \
  --with-gstreamer \
  LDFLAGS="-Wl,-pagezero_size,0x4000" \
  CROSSLDFLAGS="-Wl,-file-alignment,0x4000 -Wl,-section-alignment,0x4000"
make -j"$(sysctl -n hw.ncpu)" && make install
```

### 3.2 `FEX-darwin` (`xtajit64.dll` & `xtajit.dll`)
- Built using `llvm-mingw` (`aarch64-w64-mingw32-clang++` + `arm64ec-w64-mingw32-clang++`) with Darwin `16KB` PE alignment, nested `pthread_jit_write_protect_np` state restoration, and `KUSER_SHARED_DATA` trap emulation enabled:
  - Installs `libarm64ecfex.dll` (wired as `xtajit64.dll` in `system32`) for 64-bit `x86_64` PE translation.
  - Installs `libwow64fex.dll` (wired as `xtajit.dll` in `system32`) for 32-bit `i386` PE translation.

### 3.3 Mesa `KosmicKrisp` (Vulkan 1.4 -> Metal 4 Driver)
```bash
python3 -m venv .venv-mesa && source .venv-mesa/bin/activate
pip install mako packaging pyyaml

meson setup build-kosmickrisp \
  --buildtype=release \
  -Dplatforms=macos \
  -Dvulkan-drivers=kosmickrisp \
  -Dgallium-drivers="[]" \
  -Dprefix="$STAGE/graphics/kosmickrisp"

meson compile -C build-kosmickrisp
meson install -C build-kosmickrisp
```
- **Post-Install ICD Rewrite:** Rewrite `library_path` inside `kosmickrisp_mesa_icd.aarch64.json` to `./libvulkan_kosmickrisp.dylib` (relative path!) so the Engine Bundle remains 100% relocatable across any user directory without hardcoded build paths.

### 3.4 `DXMT` (1-Hop Direct3D 10/11 -> Metal 4)
- Compiled with Meson targeting `arm64ec` PE (`d3d11.dll`, `d3d10core.dll`, `dxgi.dll`) + `aarch64-apple-darwin` (`winemetal.so` / `winemetal.dll`), placed into `graphics/dxmt/` and Wine's `lib/wine/aarch64-unix/`.

### 3.5 `DXVK` (`d3d9.dll` / `d3d8.dll`) & `vkd3d-proton` (`d3d12.dll`)
- Both cross-compiled via Meson cross-files targeting **`arm64ec-w64-mingw32`** (for 64-bit games, executing natively on M5 ARM64!) and **`i686-w64-mingw32`** (for 32-bit WoW64 D3D8/D3D9 games), linked with `-Wl,-file-alignment,0x4000`.

---

## 4. Hardened Runtime Signing & Bundle Sealing Contract

Every executable and `.so`/`.dylib` inside the assembled Engine Bundle MUST be signed with Hardened Runtime + `contracts/entitlements.RuntimeHost.plist` before archiving so `FEX-darwin` JIT and `dlopen` succeed on macOS 27 with SIP enabled:

```bash
# 1. Sign all Mach-O shared libraries (.dylib, .so)
find "$STAGE" \( -name "*.dylib" -o -name "*.so" \) -print0 | \
  xargs -0 -n1 codesign --force --sign - --timestamp=none

# 2. Sign host Wine loaders with JIT & unsigned-executable-memory entitlements
for bin in wine wine-preloader wineserver; do
  if [ -f "$STAGE/wine/bin/$bin" ]; then
    codesign --force --sign - --options runtime --timestamp=none \
      --entitlements contracts/entitlements.RuntimeHost.plist \
      "$STAGE/wine/bin/$bin"
  fi
done

# 3. Generate Golden Template Prefix once inside builder, strip user symlinks, seal manifest.json, and compress with zstd -19
```

### Bootstrap Pragmatism Note (Cycle 0 / Cycle 1 Fast-Start)
To reach **Rung 1 (`PICO PARK: Classic Edition`)** rapidly in Cycle 0/1 without blocking for hours on full LLVM/Wine compilation from scratch on day one, `NotOver` supports **two valid FOSS engine ingestion paths**:
1. **Path 1 (Fast Bootstrap):** Assemble an initial `manifest.json`-compliant Engine Bundle from verified upstream open-source CI artifacts (`Gcenx` / `WineHQ` macOS Wine builds + official `3Shain/dxmt` GitHub Releases + `doitsujin/dxvk` + `vkd3d-proton` + local Meson build of `KosmicKrisp` + `FEX-darwin`).
2. **Path 2 (Self-Hosted Reproducible Builder — Cycle 2+):** Automated `engine-recipes/build-engine.sh` + GitHub Actions workflow compiling the entire SBOM reproducibly from pinned source commits.
