# Product Requirements Document (PRD) — NotOver

- **Document Status:** `[ACTIVE]`
- **Target Host Platform:** macOS 27.0+ (`Darwin 27.x`, XNU 16KB Page Kernel) on Apple Silicon (`arm64`, optimized for Apple M5 / Metal 4)
- **License:** MIT (Host Orchestrator, CLI, PE Inspector, SwiftUI App) + 100% OSI-Approved Open-Source Runtime Engines

---

## 1. Problem Statement & Competitive Landscape

Apple Silicon hardware—particularly the M5 generation paired with Metal 4 on macOS 27—possesses ample unified memory bandwidth, hardware Total Store Ordering (TSO), and GPU compute throughput to run demanding Windows PC games at native-class frame rates. However, every existing solution on macOS forces an unacceptable compromise:

| Existing Project | Architectural Approach | Core Failure Mode / Why NotOver Rejects It |
| :--- | :--- | :--- |
| **CrossOver** (CodeWeavers) | Commercial closed-source GUI/orchestrator + proprietary bottle scripts + bundles Apple's closed-source `D3DMetal` | **Proprietary lock-in:** Monetizes a closed management wrapper atop open-source Wine/DXMT/FEX and redistributes non-FOSS graphics libraries. |
| **SteaMac** (`fxgl/steamac`) | Boots a full **ARM64 SteamOS Linux VM** via `libkrun` + `Hypervisor.framework` -> Proton 11 -> FEX -> `Virtio-GPU Venus` -> Host KosmicKrisp | **Extreme OS Virtualization Bloat:** Requires a 20+ GB guest OS disk image, runs a second Linux kernel + guest compositor eating gigabytes of unified RAM, and serializes every Vulkan draw call across a hypervisor ring buffer (`Virtio-GPU Venus`). |
| **Whisky** (Archived) | SwiftUI wrapper around legacy x86_64 Wine + Rosetta 2 + Apple GPTK (`D3DMetal`) | **Dead-end architecture:** Runs *entire* Wine + graphics stack inside proprietary Rosetta 2 (which hits general-purpose EOL after macOS 27) and depends on closed-source GPTK binaries. |
| **Sikarugir / Wineskin** | Legacy `.app` wrapper cloning monolithic Wine engines into self-contained app bundles | **Storage duplication & manual guesswork:** Copies hundreds of megabytes per wrapper, lacks static PE telemetry auto-routing, and relies on manual user trial-and-error for DLL overrides. |
| **Stock NotProton** | Unlocks dormant Steam Play hooks in macOS `Steam.app` | **CrossOver-bound:** Hard-wired to invoke a licensed CrossOver installation as its execution backend. |

### The NotOver Thesis
**Zero Virtual Machines. Zero Closed-Source Bloat. Pure User-Space Translation.**

`NotOver` executes Windows games directly as native macOS `arm64` Mach-O processes. Only the unmodified x86/x86_64 game binary passes through in-process **FEX-darwin** JIT translation; the moment execution crosses a Windows API or DirectX/Vulkan boundary via **ARM64EC**, all system services (`ntdll.so`, `winemac.so`, `winecoreaudio.so`, `winehid.so`) and graphics translators (`DXMT`, `DXVK`, `vkd3d-proton`, `KosmicKrisp`) execute as **100% native Apple Silicon ARM64 instructions** calling `Metal.framework` in the exact same address space.

---

## 2. Vision & Measurable Engineering Goals

| ID | Goal | Measurable Acceptance Target |
| :--- | :--- | :--- |
| **G1** | **100% Open-Source End-to-End** | 0 bytes of proprietary runtime code (`CrossOver`, `D3DMetal`) in source or Engine Bundles; verified by CI provenance checks. |
| **G2** | **Zero-VM / Zero-Daemon Footprint** | 0 guest kernels, 0 hypervisor frameworks, 0 background daemons when idle (`0 MB` idle RAM), `< 500 MB` shared Engine Bundle footprint (vs `20+ GB` for `steamac`). |
| **G3** | **Post-Rosetta Future-Proofing** | Primary execution runs on native `arm64` Wine (`ARM64EC` + `WoW64`) + `FEX-darwin`, surviving Apple's general-purpose Rosetta 2 removal in macOS 28. |
| **G4** | **Instant Zero-Copy Bottles** | Provisioning a new isolated `WINEPREFIX` from an Engine Golden Template completes in `<= 50 ms` with `~0 MB` initial disk delta via APFS `clonefile(2)`. |
| **G5** | **Zero-Guesswork Auto-Routing** | Static PE header and `.idata` import analysis (`NotOverPE`) selects the optimal open-source graphics route (`DXMT`, `DXVK`, `vkd3d-proton`, `KosmicKrisp`) automatically with `>= 95%` accuracy across test catalogue. |
| **G6** | **MMMVP Playability (`Rung 1`)** | **PICO PARK: Classic Edition** (`pico_park.exe`) cold-launches in `<= 2.0 s`, holds locked `60 FPS`, consumes `<= 350 MB` total host RSS, supports multi-controller input, and exits with `0` orphan processes. |
| **G7** | **Progressive Catalogue Scaling** | Systematically unlock D3D9 2D -> WoW64 32-bit -> Unity D3D11 (`DXMT`) -> AAA D3D12 (`vkd3d-proton` + `KosmicKrisp` on Metal 4) -> Native macOS Steam Play integration. |

---

## 3. Target User Personas

1. **P1 — Systems-Conscious Mac Gamer (Primary):**
   - Owns an Apple Silicon Mac (M1–M5), refuses to pay recurring commercial fees for closed wrappers around FOSS, and rejects 20 GB Linux VM hacks that waste battery and unified RAM. Wants fast, native-feeling launches and transparent per-game control.
2. **P2 — Open-Source Graphics / Wine Contributor:**
   - Tests bleeding-edge builds of `DXMT`, `KosmicKrisp` (Mesa), `vkd3d-proton`, and `FEX-darwin`. Needs deterministic CLI invocation (`notover run --trace`), side-by-side Engine Bundle A/B switching, Metal HUD toggles, and structured crash/log export without GUI lock-in.
3. **P3 — Plug-and-Play Catalogue Player:**
   - Wants to point `NotOver` at a game folder or click **Play** inside native macOS `Steam.app` and have PE auto-detection configure graphics, audio, controllers, and Steamworks IPC automatically.

---

## 4. Prioritized Feature Requirements Matrix

### P0 — Minimum-Minimum-Minimum Viable Product (`v0.1.0` — Pico Park Classic)
- `[P0-1]` **Static PE Binary Inspector (`NotOverPE`):** Parse PE32 (`i386`), PE32+ (`x86_64`), and `ARM64EC` headers, section alignment, subsystem, and imported DLLs (`d3d9.dll`, `d3d11.dll`, `d3d12.dll`, `steam_api*.dll`, `xinput*.dll`).
- `[P0-2]` **Engine Bundle Registry (`NotOverCore`):** Load, SHA-256 verify, and entitlement-check external FOSS Engine Bundles (`contracts/engine-manifest.schema.json`).
- `[P0-3]` **APFS Copy-on-Write Bottle Manager (`NotOverCore`):** Build Golden Template Prefix per engine and clone instant isolated per-game bottles via `clonefile(2)`.
- `[P0-4]` **Deterministic Graphics & Env Synthesizer (`NotOverCore`):** Map PE metadata to `WINEDLLOVERRIDES`, `VK_ICD_FILENAMES` (`KosmicKrisp`), `WINEMSYNC=1`, and `steam_appid.txt` injection.
- `[P0-5]` **Process Supervisor & Reaper (`NotOverRuntime`):** Launch via `posix_spawn` in isolated process group, stream non-blocking logs, sample Mach RSS/CPU telemetry, and deterministically reap `wineserver` on exit.
- `[P0-6]` **Shared Headless CLI (`notover`) + Minimal Native SwiftUI App (`NotOver.app`):** Inspect, create bottle, launch **PICO PARK: Classic Edition**, view live logs, and toggle Metal HUD.

### P1 — Catalogue Escalation & Runtime Polish (`v0.2.0` – `v0.3.0`)
- `[P1-1]` **1-Hop DXMT Direct3D 10/11 Pipeline + MetalFX Spatial Upscaling:** Full integration of `3Shain/dxmt` (`arm64ec` + `winemetal.so`) for Unity and mid-weight 3D games.
- `[P1-2]` **Direct3D 12 Pipeline (`vkd3d-proton` + `KosmicKrisp` Vulkan 1.4 on Metal 4):** Support async compute, descriptor heaps, and bindless shaders for modern AAA titles (`HITMAN 3`).
- `[P1-3]` **Global Content-Addressed Shader Vault:** Persist Metal/DXMT/KosmicKrisp shader caches across bottle resets.
- `[P1-4]` **32-bit WoW64 (`xtajit.dll` + 16KB Low-4GB Preloader) & Native Dependency Installer:** Clean redistributable installation (`vcrun2022`, `corefonts`, GStreamer `mfplat` video codecs) without fragile shell-scraping where avoidable.
- `[P1-5]` **Automated FOSS Engine Downloader & A/B Engine Switcher:** Fetch checksummed Engine Bundles from GitHub Releases and switch any bottle's engine in one click.

### P2 — Ecosystem & Storefront Parity (`v0.4.0` – `v1.0.0`)
- `[P2-1]` **Zero-Bloat Native Steam Play Bridge (`NotOverSteamShim`):** Register `NotOver` inside macOS Steam's `compatibilitytools.d` and bridge `steam_api*.dll` calls via `lsteamclient` IPC directly to native macOS `Steam.app` (0 MB Windows `steamwebhelper.exe` overhead).
- `[P2-2]` **Standalone `.app` Launcher Generator:** Export lightweight Spotlight/Dock `.app` trampolines for individual games.
- `[P2-3]` **Open-Source Storefront CLI Adapters:** Optional library discovery and launch hooks for `legendary` (Epic Games) and `gogdl` (GOG).

---

## 5. The 6-Rung Progressive Game Validation Ladder

Rather than attempting complex AAA DirectX 12 engines blindly on day one, `NotOver` enforces a strict **bottom-up empirical ladder** grounded directly in real titles from your library:

| Rung | Target Workload / Titles | Technical Subsystems Exercised | Pass Gate Criteria (Apple M5 / macOS 27) |
| :--- | :--- | :--- | :--- |
| **Rung 0** | **Synthetic CI Micro-Benchmarks** (`pe_exit64.exe`, `pe_exit32.exe`, `vkcube.exe`, `d3d9_tri.exe`, `d3d11_tri.exe`, `d3d12_tri.exe`) | `ntdll.so`, `FEX-darwin` (`xtajit64` + `xtajit`), `winevulkan`, `KosmicKrisp`, `DXVK`, `DXMT`, `vkd3d-proton`, `wineserver` reaper | Exit `0`, frame rendered offscreen/windowed, `< 800 ms` execution, `0` leaked processes. |
| **Rung 1 (MMMVP)** | **`PICO PARK: Classic Edition`** (`pico_park.exe`, Steam AppID `461040`) | `x86_64` PE -> `FEX-darwin` -> `DXVK (d3d9 arm64ec)` [or `D9MT`] -> `KosmicKrisp` -> Metal 4; `CoreAudio`; multi-gamepad `IOHIDManager`/`GCController`; `steam_appid.txt` / Steamworks stub | Cold launch `<= 2.0 s`, locked `60 FPS`, RSS `<= 350 MB`, 2+ controllers + keyboard verified, clean window close. |
| **Rung 2** | **2D & 32-bit WoW64 Indie** (`Papers, Please`, `shapez.io` Windows depot) | 32-bit `i386` PE (`-Wl,-pagezero_size,0x4000` low-4GB reservation + `xtajit.dll`), OpenGL (`Zink -> KosmicKrisp`) / D3D9, HiDPI/Retina scaling, APFS save persistence | 60+ FPS, crisp Retina rendering, zero mouse-cursor coordinate offset, clean save/reload. |
| **Rung 3** | **Unity & Mid-Weight 3D D3D11** (`Bloons TD 6`, `Overcooked! 2`, `Oxygen Not Included`, `House Flipper`) | `UnityPlayer.dll` + Mono/IL2CPP multithreaded GC & APC signal handling under `FEX-darwin`; **1-Hop `DXMT` (`d3d11` -> Metal 4)**; `msync`; GStreamer `mfplat` cutscenes | 60–120 FPS on M5, zero GC thread-suspension deadlocks, 4-player couch co-op controllers verified (`Overcooked! 2`). |
| **Rung 4** | **Modern AAA DirectX 12** (`HITMAN 3` / World of Assassination) | Glacier 2 explicit `D3D12` -> **`vkd3d-proton (arm64ec)` -> `KosmicKrisp` (Vulkan 1.4 -> Metal 4)**; descriptor heaps, async compute, Shader Vault binary caching, MetalFX upscaling | Stable playable frame pacing on M5, Shader Vault eliminates repeat-run compilation stutters, RSS within unified memory budget. |
| **Rung 5** | **Native Steam Play End-to-End** (Launch Rungs 1–4 directly from macOS `Steam.app`) | `compatibilitytools.d` VDF registration, `NotOverSteamShim` + `lsteamclient` IPC to native macOS `Steam.app` | One-click Play inside native macOS Steam with working Steam Cloud saves, Achievements, and Friends lobbies; `0` Windows `steamwebhelper.exe` processes. |

---

## 6. Non-Functional Requirements & Hard Budgets

1. **Host App Binary Size:** `NotOver.app` + `notover` CLI combined `< 15 MB` uncompressed (zero bundled web runtimes or Electron frameworks).
2. **Startup Overhead:** `NotOver` orchestration layer (`PE inspect` + `bottle verify` + `env synthesis` + `posix_spawn`) adds `<= 35 ms` wall-clock latency prior to `wine` process entry.
3. **Privacy & Local-First Execution:** `0` analytics SDKs, `0` crash-reporting clouds, `0` unsolicited network requests. Network sockets open exclusively when the user explicitly triggers an Engine Bundle download from GitHub Releases or when a launched game itself uses networking.
4. **Explicit Non-Goals:**
   - Kernel-level Windows anti-cheat drivers (`vgk.sys`, kernel-enforced EAC/BattlEye, Ricochet, GameGuard) — `NotOver` targets the same compatibility envelope as **Linux Proton** (if a game runs on Linux via Proton, that is what we aim to support); kernel anti-cheat titles are permanently out of scope and will not be supported.
   - Intel Mac (`x86_64` host) support — `NotOver` exclusively targets Apple Silicon (`arm64`) + Metal 4 (`KosmicKrisp` and `ARM64EC` require Apple Silicon).
