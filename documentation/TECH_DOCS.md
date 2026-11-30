# Technical Architecture Specification — NotOver

- **Document Status:** `[ACTIVE]`
- **Target Runtime:** macOS 27.0+ (`Darwin 27.0.0`, XNU `16KB` page size), Apple Silicon (`arm64`, Apple M5 `T8142`), Metal 4, Swift 6.3+

---

## 1. Architectural Thesis: Zero-VM In-Process Translation

To leapfrog both virtualized Linux stacks (`fxgl/steamac`) and legacy Rosetta-bound wrappers (`Whisky`, `Sikarugir`), `NotOver` enforces a **Single-Kernel, Single-Address-Space Execution Topology**.

```text
=============================================================================================
  CONTRAST: WHY NOTOVER REJECTS OS VIRTUALIZATION (fxgl/steamac) & ROSETTA WRAPPERS
=============================================================================================

  [A] fxgl/steamac (Bloated Dual-Kernel VM Stack — ~21 GB Disk, 5 Boundary Hops)
  +---------------------------------------------------------------------------------------+
  | Game.exe (x86_64) -> FEX -> Proton (Linux Guest) -> Virtio-GPU Venus Serialization    |
  | ====== Hypervisor.framework / libkrun VM Boundary (Duplicate Kernel & Page Cache) ====|
  | krunkit / virglrenderer -> KosmicKrisp -> Metal.framework -> Apple M5 GPU             |
  +---------------------------------------------------------------------------------------+

  [B] Legacy Whisky / GPTK Stack (Closed-Source & EOL Rosetta 2 Dependency)
  +---------------------------------------------------------------------------------------+
  | Game.exe (x86_64) -> Wine (x86_64) -> Closed D3DMetal (x86_64)                        |
  | ====== Closed Rosetta 2 Translates EVERYTHING (General-Purpose EOL after macOS 27) ===|
  | Metal.framework -> Apple M5 GPU                                                       |
  +---------------------------------------------------------------------------------------+

  [C] NotOver (Zero-VM, 100% FOSS, Native Darwin ARM64EC Stack — 1 to 2 In-Process Hops)
  +---------------------------------------------------------------------------------------+
  | Single Native macOS arm64 Process (wine / ntdll.so)                                   |
  |                                                                                       |
  |   [Unmodified Game PE: x86_64 / i386]                                                 |
  |             │                                                                         |
  |             ▼  (In-process JIT via FEX-darwin: xtajit64.dll / xtajit.dll)             |
  |   [ARM64EC ABI Thunk Boundary — Nanosecond In-Process Register Transition]            |
  |             │                                                                         |
  |     +-------+-----------------------------------+----------------------------+        |
  |     ▼ (D3D10/11: 1 Hop)                         ▼ (D3D9 / D3D12 / Vulkan)    ▼ (OS)   |
  |   DXMT (arm64ec + winemetal.so)        DXVK / vkd3d-proton (arm64ec)   ntdll.so       |
  |     │                                           │                      winemac.so     |
  |     │                                  winevulkan.so (arm64)           winecoreaudio  |
  |     │                                           │                      winehid.so     |
  |     │                                  KosmicKrisp (Mesa Vulkan 1.4)         │        |
  |     +-----------------------+-------------------+                            │        |
  |                             ▼                                                ▼        |
  |                 Apple Metal 4 Framework                        CoreAudio / IOHID /    |
  |                       (M5 GPU)                                    Host APFS Direct    |
  +---------------------------------------------------------------------------------------+
```

### Key Performance Consequences
1. **Zero Graphics Serialization:** Vertex/index staging buffers and unified memory pointers (`MTLBuffer` with `MTLStorageModeShared` / `Managed`) live in the **exact same Darwin virtual address space** as the Windows game process—no `Virtio-GPU Venus` command-stream marshaling or guest-to-host shared-memory copies.
2. **Native ARM64 Graphics Translators:** Because `DXMT`, `DXVK`, and `vkd3d-proton` are cross-compiled with `llvm-mingw` targeting **`arm64ec-w64-mingw32`**, shader translation (`airconv` / `SPIR-V` -> `NIR` -> `MSL`), state tracking, and descriptor management run as **native Apple M5 ARM64 machine code**, completely outside the x86 JIT!

---

## 2. Solving the Five Hard Darwin / Apple Silicon ABI Constraints

Running unmodified Windows x86/x86_64 binaries inside a native `arm64` macOS 27 process requires explicit architectural solutions to five low-level OS mismatches:

### 2.1 Host 16KB Page Size vs. Windows 4KB Page Granularity
- **Constraint:** Apple Silicon XNU enforces a `16,384-byte` (`0x4000`) hardware page size. Windows PE binaries and the Win32 memory manager (`VirtualAlloc` / `VirtualProtect`) assume `4,096-byte` (`0x1000`) pages.
- **NotOver Engine Contract:**
  1. All NotOver-compiled `arm64ec` / `aarch64` Wine and graphics PE modules are linked with `-Wl,-file-alignment,0x4000 -Wl,-section-alignment,0x4000` so XNU `mmap()` maps them directly from APFS with zero copy overhead.
  2. Unmodified 4KB-aligned game `.exe`/`.dll` images are loaded by Wine `ntdll`'s Darwin image mapper into 16KB-aligned anonymous regions with user-space sub-page protection tracking (`ntdll` soft-guard pages + `FEX-darwin` self-modifying code write-watches).
  3. Windows `KUSER_SHARED_DATA` (`0x7FFE0000`) accesses are handled via `FEX-darwin`'s relocated shared-data load emulation so 16KB boundary constraints around `0x7FFE0000` never fault.

### 2.2 Mach-O `__PAGEZERO` & Low-4GB Address Space for 32-Bit (`WoW64`) Games
- **Constraint:** Standard macOS `arm64` executables include a `4 GB` `__PAGEZERO` (`0x0`–`0x100000000`), which blocks all 32-bit pointer allocations required by 32-bit Windows (`i386` / `WoW64`) executables and launchers.
- **NotOver Engine Contract:**
  - The host `wine` loader binary is linked with `-Wl,-pagezero_size,0x4000` (reserving only the lowest 16KB null-trap page) and uses `wine-preloader` to reserve `0x00010000`–`0x7FFEFFFF` *before* `dyld` maps macOS system frameworks, guaranteeing clean 32-bit address availability for `xtajit.dll` (`libwow64fex.dll`).

### 2.3 Hardened Runtime `W^X`, `MAP_JIT`, and Entitlements
- **Constraint:** macOS 27 enforces strict hardware `W^X` (APRR) and blocks unsigned JIT pages unless explicitly entitled.
- **NotOver Engine Contract:**
  - Engine host binaries (`wine`, `wine-preloader`) are signed (`codesign --force --options runtime --entitlements contracts/entitlements.RuntimeHost.plist`) with:
    - `com.apple.security.cs.allow-jit`
    - `com.apple.security.cs.allow-unsigned-executable-memory`
    - `com.apple.security.cs.disable-library-validation`
  - `FEX-darwin` preserves nested `pthread_jit_write_protect_np()` thread-local APRR states across signal delivery (`SIGSEGV`/`SIGBUS` SMC traps) and Win32 APC callbacks.
  - **Zero SIP Modification:** System Integrity Protection remains 100% enabled at all times.

### 2.4 Memory Ordering (x86 Strong TSO vs. ARM64 Weak Ordering)
- **Constraint:** Multithreaded game engines (Unity `IL2CPP` job workers, DX12 render threads) rely on x86 Total Store Ordering. Naive `dmb ish` barrier insertion degrades JIT speed by ~25–35%.
- **NotOver Engine Contract:** `FEX-darwin` targets ARMv9.2+/M5 `FEAT_LRCPC` / `FEAT_LRCPC3` load-acquire/store-release semantics alongside lock-elision and hardware atomic paths tuned for Apple M-series cores.

### 2.5 Dual-Track Diagnostic Escape Hatch on macOS 27
- Because macOS 27 is the final macOS release with general-purpose Rosetta 2, `contracts/engine-manifest.schema.json` supports an optional `x86_64-rosetta-diagnostic` engine profile alongside the primary `arm64ec-fex` profile. If a game crashes on `arm64ec-fex`, developers can run a one-command A/B differential check (`notover run <game> --engine diagnostic-rosetta`) to immediately isolate whether a bug is in **FEX-darwin CPU JIT** vs **KosmicKrisp/DXMT Graphics**!

---

## 3. Graphics Translation Architecture & Auto-Routing Matrix

`NotOver` never forces DirectX 11 through Vulkan when a direct Metal path exists, and never uses deprecated macOS OpenGL 4.1 when Mesa Vulkan 1.4 is available.

| Game API Detected (`NotOverPE`) | Selected `GraphicsRoute` | Exact In-Process Call Chain | DLL Overrides (`WINEDLLOVERRIDES`) |
| :--- | :--- | :--- | :--- |
| **Direct3D 10 / 11** (`d3d11.dll`, `d3d10core.dll`, `dxgi.dll`) | `dxmt_d3d11` **(1-Hop Direct Metal)** | `Game` -> `DXMT d3d11.dll (arm64ec)` -> `winemetal.so (arm64)` -> `Metal 4` (+ optional `MetalFX`) | `d3d11,d3d10core,dxgi=n,b` |
| **Direct3D 9** (`d3d9.dll` — e.g., **PICO PARK: Classic**) | `dxvk_d3d9` *(default)* or `d9mt_d3d9` *(1-Hop)* | `Game` -> `DXVK d3d9.dll (arm64ec)` -> `winevulkan.so` -> `KosmicKrisp` -> `Metal 4` | `d3d9=n,b` + `VK_ICD_FILENAMES=kosmickrisp` |
| **Direct3D 8** (`d3d8.dll`) | `dxvk_d3d9` | `Game` -> `DXVK d3d8.dll + d3d9.dll (arm64ec)` -> `winevulkan.so` -> `KosmicKrisp` -> `Metal 4` | `d3d8,d3d9=n,b` + `VK_ICD_FILENAMES=kosmickrisp` |
| **Direct3D 12** (`d3d12.dll` — e.g., **HITMAN 3**) | `vkd3d_proton_d3d12` | `Game` -> `vkd3d-proton d3d12.dll (arm64ec)` -> `winevulkan.so` -> `KosmicKrisp (Vulkan 1.4)` -> `Metal 4` | `d3d12,d3d12core=n,b;dxgi=n,b` + `VK_ICD_FILENAMES=kosmickrisp` |
| **Vulkan** (`vulkan-1.dll`) | `winevulkan_passthrough` **(1-Hop)** | `Game` -> `vulkan-1.dll` -> `winevulkan.so` -> `KosmicKrisp` -> `Metal 4` | Builtin `vulkan-1=b` + `VK_ICD_FILENAMES=kosmickrisp` |
| **OpenGL 3.2–4.6** (`opengl32.dll`) | `zink_opengl` | `Game` -> `Mesa Zink opengl32` -> `winevulkan.so` -> `KosmicKrisp` -> `Metal 4` | Mesa Zink override + `VK_ICD_FILENAMES=kosmickrisp` |
| **GDI / 2D Only** (No 3D DLLs) | `gdi_software` | `Game` -> `win32u` / `gdi32` -> `winemac.so` (`CoreGraphics` / `IOSurface`) | None (minimal fast-path) |

### Priority Tie-Breaking Rule in `GraphicsRouter`
Many multi-API engines (Unity, Unreal, Glacier) exist in directories containing fallback DLLs or delay-load descriptors for multiple DirectX versions. `NotOverPE` inspects both the **Primary `.exe` Import Directory** and **Engine Companion DLLs** (`UnityPlayer.dll`, `GameAssembly.dll`, engine `Binaries/Win64/*.dll`) and resolves priority in order:
`vulkan` (if native default) / `d3d12` > `d3d11` > `d3d9` > `opengl` > `gdi_software`, while always allowing a 1-click per-game `manual_override` in `game.json`.

---

## 4. Storage Architecture: APFS `clonefile(2)` Bottles & Global Shader Vault

### 4.1 Instant Zero-Disk-Delta Bottles via `clonefile(2)`
Traditional Wine wrappers run `wineboot --init` from scratch for every new bottle (taking 8–20 seconds and writing ~800 MB–1.2 GB of duplicated DLLs into `drive_c/windows`).
`NotOver` eliminates both latency and disk waste:
1. When an Engine Bundle is registered, `EngineRegistryActor` initializes **one immutable Golden Template Prefix** (`Engines/<engine-id>/template-prefix/`), runs `wineboot --init` with `WINEDLLOVERRIDES="mscoree,mshtml="`, removes host-user desktop/documents symlinks (sandboxing the prefix from `~/Documents` unless explicitly mapped!), and flushes `wineserver -w`.
2. Creating a new game bottle invokes Darwin's atomic **`clonefile(src, dst, 0)`** C API (`<sys/clonefile.h>`).
3. APFS shares 100% of unmodified data extents on disk via Copy-on-Write. Creating 50 isolated per-game bottles consumes **~0 MB of extra disk space** and completes in **`< 15 milliseconds`**.

### 4.2 Content-Addressed Global Shader Vault
Recreating or upgrading a bottle must never discard compiled GPU shaders:
```text
~/Library/Application Support/NotOver/ShaderVault/
 ├── dxmt/<game-sha256-or-appid>/          # DXMT Metal pipeline & airconv caches
 ├── kosmickrisp/<mesa-version>/           # Mesa disk_cache (NIR -> MSL binaries)
 ├── dxvk/<game-sha256-or-appid>/          # DXVK state caches (.dxvk-cache)
 └── vkd3d-proton/<game-sha256-or-appid>/  # vkd3d-proton pipeline libraries (.cache)
```
`EnvironmentSynthesizer` injects `MESA_SHADER_CACHE_DIR`, `DXVK_STATE_CACHE_PATH`, `VKD3D_SHADER_CACHE_PATH`, and DXMT cache paths automatically before every launch.

---

## 5. Zero-Bloat Steamworks Architecture (`NotOverSteamShim`)

Running Windows `steam.exe` inside Wine spawns 6–8 Chromium `steamwebhelper.exe` processes consuming `1.0–1.5 GB` of RAM—more than 4x the memory of lightweight games like **PICO PARK: Classic Edition**!

`NotOver` solves Steamworks across two clean tiers:
1. **Tier A — Direct AppID Injection (Cycle 1 / MMMVP):**
   - For titles without encrypted SteamStub wrappers (or DRM-free depots), `NotOver` writes `steam_appid.txt` (`461040` for Pico Park Classic) into the working directory and sets `SteamAppId` / `SteamGameId` environment variables.
2. **Tier B — Native macOS Steam IPC Bridge (Cycle 4):**
   - Native macOS `Steam.app` is *already* an `arm64` macOS app running on the host!
   - `NotOverBridges` installs a compatibility tool manifest into `~/Library/Application Support/Steam/compatibilitytools.d/NotOver/` and provides an open-source `steam-shim` + `lsteamclient.dll` (`arm64ec` PE) + `lsteamclient.so` (`arm64` Unix Mach-O) pair modeled on Proton's open-source client bridge.
   - Calls to `SteamAPI_Init()`, Achievements, Cloud Saves, and Friends Lobbies inside the Windows game forward over IPC directly to the host macOS `Steam.app` process—**0 MB of Windows `steamwebhelper.exe` overhead**.

---

## 6. Swift 6 Modular Application Topology

Following the `swift-architecture` MV + Actor-Service standard, `Package.swift` defines a strict acyclic dependency graph with `swiftLanguageModes: [.v6]` and `-strict-concurrency=complete`:

```text
+-----------------------------------------------------------------------------------+
|                        SWIFT 6 PACKAGE DEPENDENCY GRAPH                           |
+-----------------------------------------------------------------------------------+
|                                                                                   |
|         [ NotOverApp (SwiftUI macOS .app) ]      [ notover (Headless CLI) ]       |
|              (@MainActor @Observable MV)           (Deterministic Commands)       |
|                           \                               /                       |
|                            \                             /                        |
|                             v                           v                         |
|   [ NotOverBridges ] -----> [      NotOverRuntime       ]                         |
|   (Steam VDF & Shim)        (WineProcessSupervisor Actor,                         |
|                              posix_spawn PGID, Mach RSS,                          |
|                              LogRingBuffer, CodesignCheck)                        |
|                                           |                                       |
|                                           v                                       |
|                             [        NotOverCore        ]                         |
|                             (EngineRegistryActor,                                 |
|                              BottleCloneService,                                  |
|                              GraphicsRouter, ShaderVault,                         |
|                              EnvironmentSynthesizer)                              |
|                                    /             \                                |
|                                   v               v                               |
|                       [ NotOverPE ]               [ NotOverModels ]               |
|                  (Pure PE32/PE32+/.idata         (Sendable Codable DTOs,          |
|                   Zero-Dep Binary Parser)         Contract Types & Errors)        |
|                                   \               /                               |
|                                    v             v                                |
|                              (Swift Standard Library +                            |
|                               Darwin / Foundation Only)                           |
|                                                                                   |
+-----------------------------------------------------------------------------------+
```

### Subsystem Responsibilities & Concurrency Isolation

1. **`NotOverModels` (Value Types, `Sendable`):**
   - Pure `struct` and `enum` representations matching `contracts/*.schema.json` 1-to-1 (`EngineManifest`, `BottleConfig`, `GameProfile`, `PEMetadata`, `GraphicsRoute`, `LaunchPlan`, `ProcessTelemetry`).
2. **`NotOverPE` (Pure Deterministic Functions):**
   - Memory-safe slice reader (`Data` / `Span<UInt8>`) parsing DOS `IMAGE_DOS_HEADER` (`0x5A4D`), `e_lfanew`, `IMAGE_NT_HEADERS` (`0x00004550`), COFF `Machine` (`0x8664` x86_64, `0x014c` i386, `0xAA64` arm64, `0xA641` arm64ec), `OptionalHeader` (`Magic` `0x10b` PE32 vs `0x20b` PE32+, `SectionAlignment`, `Subsystem`, Data Directory RVA->FileOffset translation across section headers), and `.idata` Import / Delay-Import DLL names.
   - Executes in `< 2 ms` per binary with zero external dependencies.
3. **`NotOverCore` (Actors & Pure Reducers):**
   - `EngineRegistryActor`: Scans `Engines/`, verifies `manifest.json` + SHA-256 + Mach-O entitlements, manages Golden Template Prefixes.
   - `BottleCloneService`: Wraps Darwin `clonefile(2)` + atomic `bottle.json` writes + sandboxed `dosdevices` link hygiene (`c:` -> `../drive_c`, omitting unrestricted `z:` -> `/` root exposure by default and instead mapping only the target game directory!).
   - `GraphicsRouter` & `EnvironmentSynthesizer`: Pure functions `(EngineManifest, BottleConfig, GameProfile) -> LaunchPlan` (100% unit-testable without spawning processes!).
4. **`NotOverRuntime` (`WineProcessSupervisor` Actor):**
   - Spawns `wine` via `posix_spawn` with `POSIX_SPAWN_SETPGROUP` (isolated process group `PGID`), clean sanitized environment (stripping host `DYLD_*` pollution while setting exact `WINELOADER`, `WINEPREFIX`, `WINEDLLPATH`, `WINEDLLOVERRIDES`, `VK_ICD_FILENAMES`, `WINEMSYNC`), and non-blocking `stdout`/`stderr` pipes feeding an `AsyncStream<LogEntry>` bounded ring buffer.
   - Samples `proc_pid_rusage` (`rusage_info_v6` `ri_phys_footprint`) every `1.0s` while running to record real Apple Silicon unified memory footprint (`peakRssMb`).
   - On game exit or user Stop: invokes `<engine>/wineserver -k` with `WINEPREFIX`, polls PGID for `<= 3.0s`, and escalates `SIGTERM` -> `SIGKILL` on `-pgid` if any stray Windows helper hangs.
5. **`NotOverApp` (`@MainActor @Observable` SwiftUI MV):**
   - Thin macOS 27 `NavigationSplitView` application (`LibraryView`, `GameInspectorView`, `BottleSettingsSheet`, `EngineCatalogView`, `LiveLogDrawer`). Holds zero business logic—delegates every mutation and launch to `NotOverCore` and `NotOverRuntime`.

---

## 7. Security, Prefix Sandboxing & Code-Signing Hygiene

1. **No Root Filesystem Exposure (`Z:\` Quarantine):**
   - By default, stock Wine symlinks `dosdevices/z:` to macOS `/`, allowing any Windows executable (or buggy uninstaller!) to read or delete files in `$HOME`.
   - `NotOver` replaces unrestricted `z:\ -> /` with targeted read-only/scoped drive mappings: `c:\` -> `drive_c`, `g:\` -> `<game-install-directory>`, and `s:\` -> `<ShaderVault/game>`!
2. **Path Traversal & Symlink Escape Validation:**
   - Before cloning or deleting any bottle, `BottleCloneService` canonicalizes paths (`URL.resolvingSymlinksInPath()`) and asserts containment strictly inside `~/Library/Application Support/NotOver/Bottles/`.
3. **Engine Checksum & Entitlement Verification:**
   - `NotOverRuntime` verifies `codesign -d --entitlements :-` on the Engine's `wine` binary prior to `posix_spawn` and surfaces a clear, actionable diagnostic (`notover doctor --fix-signatures`) if macOS Gatekeeper quarantine (`com.apple.quarantine`) or missing ad-hoc JIT entitlements would cause an opaque `SIGKILL` (`Namespace CODESIGNING, Code 2`).

---

## 8. Embedded Architecture Decision Records (ADRs)

### ADR-001: Reject Guest Linux VMs (`libkrun` / `steamac`) in Favor of Native Darwin User-Space
- **Context:** Projects like `fxgl/steamac` boot an ARM64 SteamOS Linux VM via `libkrun` and serialize Vulkan over `Virtio-GPU Venus`.
- **Decision:** Run strictly in native Darwin `arm64` user-space (`wine` Mach-O + `FEX-darwin` + `DXMT` / `KosmicKrisp`).
- **Consequences:** Eliminates ~20 GB disk overhead, 2+ GB guest OS RAM, and Virtio-GPU serialization latency; requires solving Darwin 16KB page alignment and Mach-O entitlements directly in our Engine Build Spec.

### ADR-002: Primary CPU Translation via `Wine ARM64EC` + `FEX-darwin` (Post-Rosetta Ready)
- **Context:** macOS 27 is Apple's final general-purpose Rosetta 2 release; Rosetta 2 is also proprietary.
- **Decision:** Standardize on `Wine 11+ (--enable-archs=arm64ec,aarch64,i386)` paired with `FEX-darwin` (`xtajit64.dll` / `xtajit.dll`). Keep `x86_64-rosetta-diagnostic` strictly as an optional macOS 27 A/B debugging baseline.
- **Consequences:** 100% open-source CPU translation; `DXMT`, `DXVK`, and `vkd3d-proton` run as native `arm64ec` ARM64 machine code without JIT overhead.

### ADR-003: Dual Direct-Metal (`DXMT`) + Conformant Vulkan 1.4 (`KosmicKrisp`) Graphics Strategy
- **Context:** Routing D3D11 through Vulkan adds unnecessary overhead when `3Shain/dxmt` maps D3D10/11 straight to Metal; conversely, D3D12 (`vkd3d-proton`) and D3D9 (`DXVK`) require Vulkan 1.3/1.4 features beyond legacy `MoltenVK`.
- **Decision:** Route D3D10/11 directly through **DXMT** (1 hop to Metal 4) and route Vulkan, D3D12 (`vkd3d-proton`), and D3D9 (`DXVK`) through Mesa's **KosmicKrisp** Vulkan 1.4 driver (retaining `D9MT` and `MoltenVK` as selectable A/B alternatives).
- **Consequences:** Minimum possible API hops per DirectX generation, 100% open-source MIT/LGPL/zlib stack.

### ADR-004: SwiftPM-First Dual-Target (`notover` CLI + `NotOverApp` SwiftUI) with Swift 6 MV
- **Context:** Complex `.xcodeproj` files cause merge conflicts and cannot build on CommandLineTools-only environments; UI-first wrappers obscure low-level Wine/Metal failures.
- **Decision:** Define the entire host codebase in `Package.swift` (Swift 6 strict concurrency) with 100% shared core modules driving both `notover` CLI and a thin `@MainActor @Observable` SwiftUI app.
- **Consequences:** Every capability is scriptable, CI-testable without GUI automation flakiness, and free of ViewModel boilerplate.

### ADR-005: APFS `clonefile(2)` Golden Prefixes & Scoped Drive Letters (No `Z:\ -> /`)
- **Context:** Per-game bottle isolation usually costs ~1 GB per game, pushing users to cram all games into one fragile shared bottle; Wine's default `Z:\` exposes the entire macOS filesystem.
- **Decision:** Pre-build one Golden Prefix per Engine and clone per-game bottles via `clonefile(2)` with `Z:\` unmapped by default.
- **Consequences:** Sub-50ms, zero-disk-cost per-game isolation with strong filesystem hygiene.

### ADR-006: Permissive MIT Host Separated from External LGPL-2.1+ Engine Bundles
- **Context:** Mixing MIT Swift code with statically linked LGPL/GPL C libraries complicates licensing and notarization.
- **Decision:** License `NotOver` under MIT and interact with Engine Bundles exclusively via `posix_spawn` and JSON manifests (`contracts/engine-manifest.schema.json`).
- **Consequences:** Crystal-clear license compliance and effortless third-party/community engine swapping.

### ADR-007: Declarative `RegistrySynthesizer` & 32-Bit `WoW64` / OpenGL Validation Strategy (`Cycle 2`)
- **Context:** Retina HiDPI scaling, DPI (`LogPixels`), and virtual desktop dimensions in Wine live inside `user.reg` (`HKCU\Software\Wine\Mac Driver`, `HKCU\Control Panel\Desktop`, `HKCU\Software\Wine\Explorer`), while 32-bit `i386` `WoW64` games require both `syswow64` DXVK staging (`x32`) and low-4GB address space reservation (`-Wl,-pagezero_size,0x4000`).
- **Decision:** Synthesize deterministic `Windows Registry Editor Version 5.00` patches via `RegistrySynthesizer` (applied via `regedit /S`), stage `x32` DXVK DLLs into `syswow64` alongside `x64` into `system32`, and validate 32-bit `WoW64` Direct3D 9 (`d3d9_smoke32.exe`) and OpenGL (`opengl_smoke.exe`) via copyright-free `llvm-mingw` synthetic probes.
- **Consequences:** Zero manual `winecfg` guesswork, pixel-accurate Retina cursor behavior, and automated regression coverage for 32-bit `i386` and OpenGL titles.
