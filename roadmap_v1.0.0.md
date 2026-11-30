# Strategic Multi-Cycle Release Roadmap (`v0.0.1` -> `v1.0.0`)

This roadmap maps the evolution of **NotOver** across **six complete, closed-loop SDLC cycles**. Each cycle unlocks the next rung of the **Progressive Game Validation Ladder** on Apple M5 / macOS 27 without ever compromising the project's **Zero-VM** and **100% Open-Source** invariants.

---

## Release & Escalation Summary Matrix

| Cycle | Target Version | Ladder Rung | Anchor Validation Workload(s) | Core Architectural Capability Unlocked |
| :--- | :--- | :--- | :--- | :--- |
| **Cycle 0** | `v0.0.1` | **Rung 0** | Synthetic `pe_exit64.exe`, `pe_exit32.exe`, `vkcube.exe`, `d3d9_tri.exe` | Reproducible FOSS Engine Bundle (`Wine ARM64EC` + `FEX-darwin` + `KosmicKrisp` + `DXVK` + `DXMT`), JIT entitlements, Golden Prefix |
| **Cycle 1 (MMMVP)** | `v0.1.0` | **Rung 1** | **`Papers, Please`** (`PapersPlease.exe`, AppID `239030`, x86_64 Unity IL2CPP D3D11) | Swift 6 Package (`Models`, `PE`, `Core`, `Runtime`, `CLI`, `App`), APFS `clonefile(2)` bottles, 1-hop DXMT + DXVK/KosmicKrisp routing, `G:\` DOS path translation, deterministic reaper |
| **Cycle 2** | `v0.2.0` | **Rung 2** | **`shapez.io`** & 32-bit `i386` Indie depots | 32-bit `WoW64` (`xtajit.dll` + `-Wl,-pagezero_size,0x4000` preloader), Mesa `Zink` OpenGL-on-Vulkan, Retina/HiDPI scaling, native redistributable installer |
| **Cycle 3** | `v0.3.0` | **Rung 3** | **`Overcooked! 2`**, **`Bloons TD 6`**, **`Oxygen Not Included`**, **`House Flipper`** | **1-Hop `DXMT` (`d3d10/d3d11` -> Metal 4 + MetalFX)**, Unity Mono/IL2CPP multithreaded GC stability under `FEX-darwin`, Global Shader Vault, GStreamer `mfplat` |
| **Cycle 4** | `v0.4.0` | **Rung 4** | **`HITMAN 3` (World of Assassination)** | **Direct3D 12 (`vkd3d-proton arm64ec` -> `KosmicKrisp` Vulkan 1.4 -> Metal 4)**, async compute, bindless descriptors, automated Engine Downloader |
| **Cycle 5** | `v1.0.0` | **Rung 5** | Native macOS `Steam.app` Play across Rungs 1–4 + Epic/GOG CLI | **`NotOverSteamShim` (`compatibilitytools.d` + `lsteamclient` IPC to macOS Steam, 0 MB `steamwebhelper.exe`)**, `.app` Dock trampolines, public FOSS v1.0 release |

---

## Detailed SDLC Cycle Specifications

### Cycle 0 (`v0.0.1`) — Toolchain & FOSS Engine Proof-of-Life (`Rung 0`)
- **Objective:** Prove the entire underlying open-source C/C++/Metal/PE runtime stack on macOS 27 (`Darwin 27.0.0`) from deterministic shell recipes *before* writing Swift orchestration code.
- **Deliverables:**
  1. `engine-recipes/` scripts + toolchain bootstrap (`llvm-mingw`, `meson`, `cmake`, `KosmicKrisp` Mesa build, `DXVK`/`DXMT`/`FEX-darwin`/Wine assembly).
  2. First sealed, `manifest.json`-compliant Engine Bundle (`wine-11.x-arm64ec-fex`) signed with `contracts/entitlements.RuntimeHost.plist`.
  3. Tiny open-source C test fixtures compiled with `llvm-mingw` (`pe_exit64.exe`, `pe_exit32.exe`, `d3d9_tri.exe`) so automated CI can test CPU + GPU translation without proprietary game assets.
- **Exit Gate (`Rung 0`):** `pe_exit64.exe`, `pe_exit32.exe`, `vkcube.exe` (`KosmicKrisp`), and `d3d9_tri.exe` (`DXVK -> KosmicKrisp`) execute cleanly and exit `0` with `0` lingering `wineserver` processes.

---

### Cycle 1 (`v0.1.0`) — MMMVP: `Papers, Please` (`Rung 1`)
- **Objective:** Deliver the complete vertical slice of `NotOver` (`notover` CLI + `NotOver.app` SwiftUI GUI) running **`Papers, Please`** (`AppID 239030`, replacing retired Pico Park Classic) seamlessly via 1-hop DXMT -> Metal 4.
- **Deliverables:**
  1. `Package.swift` (Swift 6 strict concurrency) with `NotOverModels`, `NotOverPE`, `NotOverCore`, `NotOverRuntime`, `NotOverCLI`, and `NotOverApp`.
  2. Static PE32/PE32+ header and `.idata` parser (`NotOverPE`) accurately identifying `pico_park.exe` (`x86_64`, `d3d9.dll`, `steam_api*.dll`, `xinput`).
  3. Instant `< 15 ms` APFS `clonefile(2)` bottle provisioning with `Z:\` unmapped by default.
  4. `WineProcessSupervisor` actor (`posix_spawn` PGID isolation, live log ring buffer, `proc_pid_rusage` RSS sampling, bounded `wineserver -k` reaper).
  5. Minimal, zero-clutter SwiftUI macOS 27 interface: Library Grid, Add Executable (auto-inspected), One-Click Play/Stop, Metal HUD toggle, and Live Log Drawer.
- **Exit Gate (`Rung 1`):**
  - `pico_park.exe` cold-launches from both `notover run` and `NotOver.app` in `<= 2.0 s`.
  - Steady `60 FPS`, host physical footprint `<= 350 MB`, crisp CoreAudio sound effects, `>= 2` simultaneous gamepads + keyboard working, and `0` stray processes `3.0 s` after quitting.

---

### Cycle 2 (`v0.2.0`) — 32-Bit `WoW64`, OpenGL `Zink`, & Dependency Polish (`Rung 2`)
- **Objective:** Conquer legacy 32-bit (`i386`) indie binaries, OpenGL titles, Retina display scaling, and redistributable verbs.
- **Deliverables:**
  1. Hardened low-4GB address reservation verification (`-Wl,-pagezero_size,0x4000` + `wine-preloader`) + `FEX-darwin` `xtajit.dll` (`WoW64`) stress suite.
  2. Mesa `Zink` (`opengl32` -> `KosmicKrisp`) routing for OpenGL 3.2–4.6 games.
  3. Retina/HiDPI DPI & virtual-desktop controller in `BottleSettingsSheet` (`winemac.drv` registry synthesis).
  4. Clean declarative redistributable installer (`vcrun2022`, `corefonts`, `xact`) with cached SHA-256 cab extraction.
- **Exit Gate (`Rung 2`):** Windows builds of **`Papers, Please`** and **`shapez.io`** achieve `verified_gold` status with pixel-accurate mouse input on Retina displays.

---

### Cycle 3 (`v0.3.0`) — 1-Hop `DXMT` DirectX 11, Shader Vault & Unity (`Rung 3`)
- **Objective:** Unlock mid-weight 3D and multithreaded Unity (`Mono` + `IL2CPP`) DirectX 10/11 titles via direct 1-hop Metal translation.
- **Deliverables:**
  1. Full **DXMT (`arm64ec` `d3d11.dll` + `winemetal.so`)** routing in `GraphicsRouter`, including `MetalFX` spatial upscaling configuration (`DXMT_METALFX_SPATIAL_SCALE`).
  2. **Global Content-Addressed Shader Vault** (`ShaderVaultManager`) persisting DXMT, KosmicKrisp, and DXVK caches across bottle clones/deletions.
  3. Thread-suspension / Win32 APC / signal-mask hardening for Unity Boehm GC and `IL2CPP` worker pools under `FEX-darwin`, plus GStreamer `mfplat` video cutscene support.
- **Exit Gate (`Rung 3`):** **`Overcooked! 2`** (including 4-controller couch co-op), **`Bloons TD 6`**, **`Oxygen Not Included`**, and **`House Flipper`** run at `60–120 FPS` on M5 with zero GC deadlocks.

---

### Cycle 4 (`v0.4.0`) — Modern AAA DirectX 12 on Metal 4 (`Rung 4`)
- **Objective:** Scale up to demanding modern DirectX 12 engines using `vkd3d-proton` (`arm64ec`) + Mesa `KosmicKrisp` (Vulkan 1.4 -> Metal 4).
- **Deliverables:**
  1. `vkd3d-proton` (`d3d12.dll`, `d3d12core.dll` compiled for `arm64ec-w64-mingw32`) wired into `KosmicKrisp` Vulkan 1.4 argument buffers and residency sets.
  2. Automated **Engine Catalog & Downloader** in `NotOverCore` / `NotOverApp` (fetching signed, SHA-256 verified Engine Bundles from GitHub Releases + 1-click per-bottle engine switching and `x86_64-rosetta-diagnostic` A/B comparison).
  3. Frame-time percentile & unified-memory pressure profiler overlay integration.
- **Exit Gate (`Rung 4`):** **`HITMAN 3` (World of Assassination)** boots cleanly into complex crowd levels (e.g., Dubai / Miami / Berlin), sustains smooth playable frame pacing on M5, and reuses cached `ShaderVault` pipelines on subsequent launches with zero compilation hitching.

---

### Cycle 5 (`v1.0.0`) — Zero-Bloat Native Steam Play & Public FOSS Release (`Rung 5`)
- **Objective:** Deliver Steam Deck-class UX directly inside native macOS `Steam.app` without CrossOver or Windows `steamwebhelper.exe` bloat, and publish `NotOver v1.0.0`.
- **Deliverables:**
  1. **`NotOverBridges` (`SteamPlayBridge` + `NotOverSteamShim`):** Installs `compatibilitytool.vdf` / `toolmanifest.vdf` into macOS Steam's `compatibilitytools.d` and bridges `steam_api.dll` / `steam_api64.dll` via open-source `lsteamclient` IPC directly to running native macOS `Steam.app`.
  2. Standalone `.app` bundle exporter (Spotlight/Dock game shortcuts) and optional `legendary` (Epic) / `gogdl` (GOG) adapters.
  3. Full GitHub Actions release pipeline producing signed/notarized `NotOver.dmg` + reproducible FOSS Engine Bundles, complete `THIRD_PARTY_NOTICES.md`, and static docs site (`docs/index.html`).
- **Exit Gate (`Rung 5`):** Clicking **Install** and **Play** on Windows-only games directly inside native macOS `Steam.app` launches them through `NotOver` with working Steam Cloud saves, Achievements, and `0` Windows `steamwebhelper.exe` processes.
