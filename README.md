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
4. **Rung 3 (Cycle 3):** Multithreaded Unity & 3D DirectX 11 titles via 1-hop **DXMT** (`Overcooked! 2`, `Bloons TD 6`, `Oxygen Not Included`, `House Flipper`).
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
- **Master SDLC Task Backlog:** [TASKS.md](./TASKS.md)
- **Contribution & Clean-Room Rules:** [CONTRIBUTING.md](./CONTRIBUTING.md)

---

## Security, Privacy & Local Execution

- **Zero Telemetry:** `NotOver` contains zero analytics, tracking, or background daemons.
- **System Integrity Protection (SIP):** Remains 100% enabled. Runtime JIT execution uses standard macOS Hardened Runtime entitlements (`contracts/entitlements.RuntimeHost.plist`).
- **Prefix Isolation:** Host root `/` (`Z:\`) is never exposed to Windows prefixes unless explicitly enabled per bottle.

---

## License

`NotOver` host source code, schemas, and documentation are licensed under the **MIT License** ([LICENSE](./LICENSE)). External runtime Engine Bundles aggregate OSI-approved open-source projects (`Wine`, `FEX`, `Mesa/KosmicKrisp`, `DXMT`, `DXVK`, `vkd3d-proton`) under their respective upstream licenses (`MIT`, `LGPL-2.1+`, `zlib`).
