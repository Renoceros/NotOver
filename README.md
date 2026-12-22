# NotOver

**Zero-VM, 100% Open-Source Windows Game Orchestrator for Apple Silicon macOS.**

[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](./LICENSE)
[![Platform: macOS 27+ arm64](https://img.shields.io/badge/Platform-macOS%2027%2B%20(Apple%20Silicon)-black.svg)](./ARCHITECTURE.md)
[![Stack: 100% FOSS](https://img.shields.io/badge/Runtime-100%25%20Open%20Source-success.svg)](./documentation/ENGINE_BUILD_SPEC.md)
[![Privacy: Local First](https://img.shields.io/badge/Privacy-Zero%20Telemetry-informational.svg)](./documentation/PRD.md)

---

## Overview

**NotOver** runs Windows PC games natively inside macOS user-space (`Darwin arm64`) on Apple Silicon (M1–M5) without commercial wrappers (**CrossOver**), without proprietary graphics binaries (**Apple `D3DMetal` / GPTK**), without Rosetta 2 lock-in, and without booting a 20+ GB Linux virtual machine (**`fxgl/steamac`**).

![Stack Comparison](./docs/resources/01-stack-comparison.svg)

---

## Why NotOver Was Built

Most Windows-on-macOS setups force at least one compromise you cannot fix or ship around. `NotOver` is built around four deliberate constraints so every layer stays open, fast, and viable long-term on Apple Silicon:

- **Without commercial wrappers (`CrossOver`):** Bottle orchestration, Retina/DPI tuning, shader caching, and portable `.notover` game recipes should not sit behind a proprietary, paid wrapper. Keeping the orchestrator and engine recipes 100% FOSS means any fix (from Wine driver patches to Chromium child-window rendering) can be inspected, rebuilt, and shared cleanly.
- **Without proprietary graphics binaries (`Apple D3DMetal` / GPTK):** `D3DMetal` is closed-source, non-redistributable by license, and unpatchable when a specific swapchain, shader, or child-HWND bug breaks a game. `NotOver` uses open-source **DXMT** (1-hop D3D10/11 -> Metal) alongside **DXVK**, **`vkd3d-proton`**, and Mesa's **KosmicKrisp** Vulkan-on-Metal driver—so every graphics bug is fixable in code and legally redistributable.
- **Without Rosetta 2 lock-in:** Apple has already dated general-purpose Rosetta 2 support to end in macOS 28. Any Mac gaming stack built on `x86_64` Wine Mach-O binaries has a hard expiration date. `NotOver` is engineered around **Wine 11+ ARM64EC / WoW64 + `FEX-darwin`** so Wine, `DXMT`, and `KosmicKrisp` run as native `arm64` Mach-O binaries—JIT-translating only guest Windows x86 code in-process instead of relying on Rosetta forever. *(Our bootstrap `wine-11.21-osx64-r1` bundle still uses an `x86_64` Wine slice today, with pure `arm64ec` migration tracked as a core milestone.)*
- **Without a 20+ GB Linux virtual machine (`fxgl` / `steamac`):** Hypervisor/VM stacks (`libkrun`, guest Linux rootfs + Mesa + Proton images) burn 20+ GB of disk before installing a single game, split RAM away from macOS unified memory, and add Virtio-GPU (`Venus`) IPC serialization between Vulkan and Metal. Running Wine directly in Darwin user-space gives `~0 MB` initial bottle overhead via APFS `clonefile(2)`, native CoreAudio/HID, and direct Metal access without booting a second OS.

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
| **Static PE Smart Auto-Routing** | `NotOverPE` inspects COFF headers and `.idata` imports in `< 2 ms` before launch to configure DLL overrides, Vulkan ICDs, controller bindings, and Steamworks shims automatically. |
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

- **Master Visual Blueprint:** [ARCHITECTURE.md](./ARCHITECTURE.md)
- **Product Requirements & Budgets:** [documentation/PRD.md](./documentation/PRD.md)
- **Deep Systems & Swift 6 Spec:** [documentation/TECH_DOCS.md](./documentation/TECH_DOCS.md)
- **FOSS Engine Build Recipes:** [documentation/ENGINE_BUILD_SPEC.md](./documentation/ENGINE_BUILD_SPEC.md)
- **Git Conventions & SDLC Engine:** [documentation/GIT_AND_SDLC.md](./documentation/GIT_AND_SDLC.md)
- **JSON Schema & Mach-O Contracts:** [contracts/](./contracts/)
- **Strategic Release Roadmap (`v0.1.0` -> `v1.0.0`):** [roadmap_v1.0.0.md](./roadmap_v1.0.0.md)
- **Tactical Cycle 0/1 Plan (Pico Park MMMVP):** [plan_v0_1_0.md](./plan_v0_1_0.md)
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
7. **macOS 28 Rosetta 2 Removal (`osx64` vs Pure `arm64ec` Engine Bundle):**
   - `NotOver.app`, `notover`, `KosmicKrisp` (`arm64` slice), and `FEX-darwin` (`xtajit64.dll` / `xtajit.dll`) are already `arm64` native, **but** the current `wine-11.21-osx64-r1` bundle still uses `x86_64` Mach-O `wine`, `wineserver`, `ntdll.so`, and `winemetal.so` binaries running under Rosetta 2. Once macOS 28 removes general-purpose Rosetta 2, surviving that transition requires compiling Wine 11+ (`--enable-archs=arm64ec,i386` for `aarch64-apple-darwin`) and DXMT (`winemetal.so`) as pure `arm64` Mach-O binaries.

---

## License

`NotOver` host source code, schemas, and documentation are licensed under the **MIT License** ([LICENSE](./LICENSE)). External runtime Engine Bundles aggregate OSI-approved open-source projects (`Wine`, `FEX`, `Mesa/KosmicKrisp`, `DXMT`, `DXVK`, `vkd3d-proton`) under their respective upstream licenses (`MIT`, `LGPL-2.1+`, `zlib`).
