# NotOver

**Zero-VM, 100% Open-Source Windows Game Orchestrator for Apple Silicon macOS.**

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](./LICENSE)
[![Platform: macOS 27+ arm64](https://img.shields.io/badge/Platform-macOS%2027%2B%20(Apple%20Silicon)-black.svg)](./ARCHITECTURE.md)
[![Stack: 100% FOSS](https://img.shields.io/badge/Runtime-100%25%20Open%20Source-success.svg)](./documentation/ENGINE_BUILD_SPEC.md)
[![Privacy: Local First](https://img.shields.io/badge/Privacy-Zero%20Telemetry-informational.svg)](./documentation/01_SRS.md)

---

## Overview

**NotOver** runs Windows PC games natively inside macOS user-space (`Darwin arm64`) on Apple Silicon (M1–M5). Most Windows-on-macOS setups force at least one compromise you cannot inspect, patch, or ship around—so `NotOver` is built around four deliberate architectural constraints:

- **No commercial wrappers (`CrossOver`):** Bottle orchestration, Retina/DPI tuning, shader caching, and portable `.notover` game recipes should not sit behind a proprietary, paid wrapper. Keeping every layer 100% FOSS means any fix—from Wine driver patches to Chromium child-window rendering—can be audited, rebuilt, and shared openly.
- **No proprietary graphics binaries (`Apple D3DMetal` / GPTK):** `D3DMetal` is closed-source, non-redistributable by license, and unpatchable when a swapchain, shader, or child-HWND bug breaks a game. `NotOver` uses open-source **DXMT** (1-hop D3D10/11 -> Metal) alongside **DXVK**, **`vkd3d-proton`**, and Mesa's **KosmicKrisp** Vulkan-on-Metal driver so every graphics bug can be fixed in source and legally redistributed.
- **No Rosetta 2 lock-in:** Apple has already dated general-purpose Rosetta 2 support to end in macOS 28, giving `x86_64` Wine stacks a hard expiration date. `NotOver` runs on **Wine 11.23 ARM64EC + `FEX-darwin`** (`wine-11.23-arm64ec-fex-r1`) so Wine, `DXMT`, and `KosmicKrisp` execute natively as `arm64` Mach-O binaries while JIT-translating only guest 64-bit Windows code in-process, retaining `wine-11.21-osx64-r1` strictly as an optional macOS 27 diagnostic fallback.
- **No 20+ GB Linux virtual machine (`fxgl` / `steamac`):** Hypervisor/VM stacks (`libkrun`, guest Linux rootfs + Mesa + Proton images) consume 20+ GB before a single game is installed, partition RAM away from macOS unified memory, and insert Virtio-GPU (`Venus`) IPC overhead between Vulkan and Metal. Running Wine directly in Darwin user-space gives `~0 MB` initial bottle overhead via APFS `clonefile(2)`, native CoreAudio/HID, and direct Metal access without booting a second OS.

![Stack Comparison](./docs/resources/01-stack-comparison.svg)

---

## TL;DR Disclosure (Target Reader: Power Users)

`NotOver` is an **early-stage, power-user FOSS orchestrator**—not a turnkey `Proton` or `CrossOver` replacement yet. Expect to assemble your Engine Bundle locally (`engine-recipes/assemble-engine-bundle.sh`), inspect logs/DLL overrides when a title misbehaves, and fetch Windows Steam depots via QR (`DepotDownloader`). Our compatibility target is **Linux Proton parity**: if a Windows game runs on Linux via Proton, that is what `NotOver` aims to support. See [Known Gaps, Caveats & Engineering Reality Check](#known-gaps-caveats--engineering-reality-check) below for full technical details.

- **Optimal Use Case:** Single-player or Proton-compatible `x86_64` / `i386` **DirectX 11, DirectX 9, or OpenGL** Windows titles (e.g., indie/mid-weight Unity or custom-engine games without third-party launchers or kernel anti-cheat) where you want 1-hop `DXMT -> Metal 4` translation, instant APFS CoW bottles, strict `Z:\` host quarantine, and zero Linux VM overhead.
- **Current Gaps:** **DirectX 12 AAA games** (tracked in [Issue #9](https://github.com/Renoceros/NotOver/issues/9): requires implementing `VK_EXT_transform_feedback` and `VK_EXT_dynamic_rendering_unused_attachments` in a `KosmicKrisp` fork and upstreaming to Mesa), **live-service/WebView2 launchers** (EA App, Ubisoft Connect, Battle.net, Xbox Live SSO), **Denuvo/VMProtect DRM**, or games requiring full **Steamworks online/Cloud/Friends** (`NotOverSteamShim` is currently a minimal IPC stub, tracked in [Issue #7](https://github.com/Renoceros/NotOver/issues/7)).
- **Explicit Non-Goals (Permanently Out of Scope):** **Kernel-level anti-cheat games** (Vanguard, kernel BattlEye, kernel EAC, Ricochet, GameGuard) and **Intel Macs**. Just like Linux Proton, `NotOver` will not attempt to support Windows kernel anti-cheat drivers.

---

## Core Architectural Differentiators

| Capability | Technical Mechanism |
| :--- | :--- |
| **Zero OS Virtualization** | Executes inside a single native macOS `arm64` Mach-O process (`wine` / `ntdll.so`). Zero `libkrun` VMs, zero duplicate Linux kernels, zero `Virtio-GPU Venus` IPC serialization. |
| **Post-Rosetta CPU Translation** | Uses **Wine 11+ ARM64EC / WoW64** paired with **FEX-darwin** (`xtajit64.dll` & `xtajit.dll`) with 16KB Darwin page alignment and low-4GB reservation (`-Wl,-pagezero_size,0x4000`). Only game PE code is JIT-translated; Wine and graphics translators run as native M5 ARM64 code. |
| **Minimum-Hop Metal 4 Graphics** | Routes **D3D10/11** directly to Metal in **1 hop** via **DXMT** (`arm64ec`), and routes **D3D9** (**DXVK**), **D3D12** (**vkd3d-proton**), and **Vulkan** via Mesa's conformant **KosmicKrisp** Vulkan 1.4-on-Metal 4 driver. |
| **Static PE Auto-Routing** | `NotOverPE` inspects COFF headers and `.idata` imports in `< 2 ms` before launch to configure DLL overrides, Vulkan ICDs, controller bindings, and Steamworks shims automatically. |
| **Instant Zero-Copy Bottles** | Clones pre-initialized Golden Template Prefixes via Darwin's APFS **`clonefile(2)`** syscall in `< 15 ms` with `~0 MB` initial disk overhead and `Z:\` unmapped by default for host filesystem safety. |
| **Global Shader Vault** | Persists compiled Metal / DXMT / KosmicKrisp / `vkd3d-proton` shader caches outside individual bottles so prefix resets never re-introduce shader compilation stutter. |
| **CLI + Native SwiftUI Parity** | Built in **Swift 6** (`Package.swift`) with 100% shared actors powering both the scriptable `notover` CLI and the lightweight `@MainActor @Observable` `NotOver.app` GUI (`< 15 MB` total app size, `0` background daemons). |

---

## Progressive Game Validation Ladder

Development follows a strict 6-cycle empirical escalation ladder:

1. **Rung 0 (Cycle 0):** Synthetic `llvm-mingw` PE32/PE32+ probes, `vkcube`, and D3D9 (`DXVK+KosmicKrisp`) / D3D11 (`DXMT`) smoke tests (`[VERIFIED 4/4]`).
2. **Rung 1 — MMMVP (Cycle 1):** **`Papers, Please`** (`PapersPlease.exe`, Steam AppID `239030`, x86_64 Unity IL2CPP DirectX 11 via 1-hop **DXMT -> Metal 4**; replaces retired Pico Park Classic, with D3D9 DXVK+KosmicKrisp also verified) — `[VERIFIED]`.
3. **Rung 2 (Cycle 2):** 2D & 32-bit `WoW64` Indie titles (`shapez.io`, legacy 32-bit `i386` titles).
4. **Rung 3 (Cycle 3):** Multithreaded Unity & 3D DirectX 11 titles via 1-hop **DXMT** (**`Overcooked! 2`** `crossplay_branch` `x86_64` — `[VERIFIED]`; `Bloons TD 6`, `Oxygen Not Included`, `House Flipper` pending).
5. **Rung 4 (Cycle 4):** Modern AAA DirectX 12 titles via **vkd3d-proton + KosmicKrisp** on Metal 4 (`HITMAN 3`).
6. **Rung 5 (Cycle 5):** Zero-bloat Native macOS `Steam.app` Play integration (`compatibilitytools.d` + `NotOverSteamShim` / `lsteamclient` IPC, `0 MB` Windows `steamwebhelper.exe` overhead).

---

## Documentation & Governance Index

- **Help & Wiki Home:** [documentation/wiki/Home.md](./documentation/wiki/Home.md)
- **CLI Reference Manual (`notover`):** [documentation/CLI_REFERENCE.md](./documentation/CLI_REFERENCE.md)
- **User Documentation & How-To Guide:** [documentation/04_USER_GUIDE.md](./documentation/04_USER_GUIDE.md)
- **Software Requirements Specification (SRS):** [documentation/01_SRS.md](./documentation/01_SRS.md)
- **Software Design Description (SDD):** [documentation/02_SDD.md](./documentation/02_SDD.md)
- **Test Documentation Specification:** [documentation/03_TEST_SPEC.md](./documentation/03_TEST_SPEC.md)
- **Software Configuration Management Plan (SCM):** [documentation/05_SCM.md](./documentation/05_SCM.md)
- **Verification & Validation Plan (V&V / RTM):** [documentation/06_VV.md](./documentation/06_VV.md)
- **Software Quality Assurance Plan (SQA):** [documentation/07_SQA.md](./documentation/07_SQA.md)
- **Project Decision Log (`D-XXX` Register):** [documentation/08_DECISION_LOG.md](./documentation/08_DECISION_LOG.md)
- **Master Visual Blueprint:** [ARCHITECTURE.md](./ARCHITECTURE.md)
- **FOSS Engine Build Recipes:** [documentation/ENGINE_BUILD_SPEC.md](./documentation/ENGINE_BUILD_SPEC.md)
- **Git Conventions & SDLC Engine:** [documentation/GIT_AND_SDLC.md](./documentation/GIT_AND_SDLC.md)
- **JSON Schema & Mach-O Contracts:** [contracts/](./contracts/)
- **Strategic Release Roadmap (`v0.1.0` -> `v1.0.0`):** [roadmap_v1.0.0.md](./roadmap_v1.0.0.md)
- **Post-Rung-3 Engineering Plan & GitHub Issue Map:** [plan_post_rung3.md](./plan_post_rung3.md)
- **Master SDLC Task Backlog:** [TASKS.md](./TASKS.md)
- **Contribution & Clean-Room Rules:** [CONTRIBUTING.md](./CONTRIBUTING.md)

---

## Security, Privacy & Local Execution

- **Zero Telemetry:** `NotOver` contains zero analytics, tracking, or background daemons.
- **System Integrity Protection (SIP):** Remains 100% enabled. Runtime JIT execution uses standard macOS Hardened Runtime entitlements (`contracts/entitlements.RuntimeHost.plist`).
- **Prefix Isolation:** Host root `/` (`Z:\`) is never exposed to Windows prefixes unless explicitly enabled per bottle.

---

## Known Gaps, Caveats & Engineering Reality Check

`NotOver` is an early-stage, zero-VM orchestrator. Unlike `Proton` (backed by Valve/CodeWeavers across thousands of title-specific hacks) or commercial wrappers, several subsystems are incomplete, untested on heavy commercial titles, or blocked by upstream macOS/driver limits:

1. **DirectX 12 (`vkd3d-proton` + `KosmicKrisp`) is Currently Blocked ([Issue #9](https://github.com/Renoceros/NotOver/issues/9)):**
   - Verified with `engine-recipes/probes/d3d12_smoke.c`: `vkd3d-proton 3.1` fails `D3D12CreateDevice` (`hr=0x80070057`) on `Gcenx/kosmickrisp-dxvk` (`f703efc`) because Mesa `KosmicKrisp` lacks `VK_EXT_transform_feedback` and `VK_EXT_dynamic_rendering_unused_attachments`. Wine's builtin `d3d12` also returns `hr=0x80004002`. **DX12 games will not run** until those two extensions are implemented (planned via a `mesa/mesa` `src/kosmickrisp/` fork + upstream Merge Request in [plan_post_rung3.md](./plan_post_rung3.md)).
2. **Explicit Non-Goal (Kernel Anti-Cheat) & Third-Party Launcher/DRM Gaps:**
   - **Kernel anti-cheat (Explicit Non-Goal — Out of Scope):** Kernel-level Windows anti-cheat drivers (Vanguard, kernel-enforced BattlEye, kernel-enforced EasyAntiCheat, Ricochet, GameGuard) cannot run in user-space Wine/FEX-darwin and are blocked by default in `NotOverPE`. Just like Linux Proton, `NotOver` will not attempt to support kernel anti-cheat titles.
   - **Third-party launchers & WebView2/CEF** (EA App, Ubisoft Connect, Battle.net, Rockstar, Epic Online Services, MSAL/Xbox Live SSO) frequently break due to embedded Chromium rendering, Windows `Schannel`/root-CA mismatches, or undocumented NT syscalls.
   - **Tamper-resistant DRM** (Denuvo, VMProtect, Themida) is untested and prone to `PAGE_GUARD` / timing-check failures under JIT translation.
3. **Networking & `NotOverSteamShim` Completeness:**
   - Standard Win32 TCP/UDP (`ws2_32.dll`) maps to Darwin sockets, but raw ICMP sockets, UPnP/NAT-PMP quirks, and `WinHTTP`/`Schannel` TLS edge cases can break multiplayer logins or patchers. Restricted networks blocking Steam CM ports (`27018`/`27019`) require `DepotDownloader` to fail over to `:443` WebSocket servers.
   - `NotOverSteamShim` (`engine-recipes/steam-shim/notover_steam_shim.c` + `SteamShimBridge.swift`) is currently a **minimal `AF_UNIX` IPC scaffold** (`SteamAPI_Init`, `SteamAPI_Shutdown`, `SteamAPI_RestartAppIfNecessary`, session ping). It does **not** yet bridge Steam Cloud saves, `ISteamNetworkingSockets` P2P/SDR, Friends lobbies, Workshop, or Achievements to native `Steam.app`.
4. **16 KB Darwin Page Size & 32-Bit (`WoW64`) Edge Cases:**
   - Apple Silicon enforces 16 KB hardware pages while x86 Windows software assumes 4 KB page granularity. Wine + `FEX-darwin` emulate 4 KB semantics, which passes synthetic probes and `Papers, Please` (`x86_64`), but custom allocators, older 32-bit JIT engines, or `VirtualProtect` guard-page tricks can still hit `STATUS_ACCESS_VIOLATION`.
5. **Media Codecs (`mfplat`), Audio & Multi-Controller Hardware:**
   - Bundled `GStreamer.framework` (`winegstreamer.so`) passes synthetic `MFStartup` + `MFCreateMediaType` checks, but real-game cutscenes (WMV/VC-1, `IMFSourceReader` frame-sync quirks) and 4-player physical gamepad hot-plug/rumble (`XInputSetState` / `DInput8` force feedback) have not yet been stress-tested on commercial 3D titles like `Overcooked! 2`.
6. **Hosted Engine Binaries & Gatekeeper Signing:**
   - `EngineCatalogDownloader` (`TASK-402`) is implemented and unit-tested, but **no prebuilt `.tar.zst` Engine Bundles are hosted on GitHub Releases yet** — building/assembling `wine-11.21-osx64-r1` locally via `engine-recipes/assemble-engine-bundle.sh` is still required.
   - `scripts/bundle-app.sh` uses ad-hoc Hardened Runtime signing (`codesign --sign -`), so `.dmg` builds distributed to other Macs will trigger macOS Gatekeeper warnings without Developer ID signing and notarization.
7. **32-Bit `i386` WoW64 Entitlement Gate (`#4` / `D-010`) vs. Pure `arm64ec-fex`:**
   - The primary `wine-11.23-arm64ec-fex-r1` bundle runs Wine `11.23`, `winemetal.so`, `KosmicKrisp`, and `FEX-darwin` (`xtajit64.dll`) as native `arm64` Mach-O binaries with zero Rosetta 2 dependency, verified across Rung 0, `Papers, Please`, and `Factorio - Space Age` on stock macOS 27 SIP. However, 32-bit `i386` WoW64 low-4GB reservations require `com.apple.developer.cross-architecture-support` on stock SIP; `wine-11.21-osx64-r1` remains available as a diagnostic fallback for legacy 32-bit titles.

---

## License

`NotOver` host source code, schemas, and documentation are licensed under the **MIT License** ([LICENSE](./LICENSE)). External runtime Engine Bundles aggregate OSI-approved open-source projects (`Wine`, `FEX`, `Mesa/KosmicKrisp`, `DXMT`, `DXVK`, `vkd3d-proton`) under their respective upstream licenses (`MIT`, `LGPL-2.1+`, `zlib`).
