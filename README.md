<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="./Sources/NotOverApp/Resources/NotOverLogoDark.png" />
  <source media="(prefers-color-scheme: light)" srcset="./Sources/NotOverApp/Resources/NotOverLogo.png" />
  <img src="./Sources/NotOverApp/Resources/NotOverLogo.png" alt="NotOver Logo" width="144" height="144" />
</picture>

# NotOver

**Zero-VM, 100% Open-Source Windows Game Orchestrator for Apple Silicon macOS.**

[![Release: v0.5.1](https://img.shields.io/badge/Release-v0.5.1-brightgreen.svg)](https://github.com/Renoceros/NotOver/releases/tag/v0.5.1)
[![Platform: macOS 26.0+ arm64](https://img.shields.io/badge/Platform-macOS%2026.0%2B%20(Apple%20Silicon)-black.svg)](./ARCHITECTURE.md)
[![Stack: 100% FOSS](https://img.shields.io/badge/Runtime-100%25%20Open%20Source-success.svg)](./documentation/ENGINE_BUILD_SPEC.md)
[![Privacy: Zero Telemetry](https://img.shields.io/badge/Privacy-Zero%20Telemetry-informational.svg)](./documentation/01_SRS.md)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](./LICENSE)

[Quick Start](#quick-start) · [Why NotOver](#why-notover) · [Features](#architecture--capabilities) · [CLI Manual](./documentation/CLI_REFERENCE.md) · [Wiki](./documentation/wiki/Home.md) · [Known Gaps](#known-gaps-caveats--engineering-reality-check)

</div>

---

## Overview

**NotOver** runs unmodified Windows PC games natively inside macOS user-space (`Darwin arm64`) on Apple Silicon (M1–M5) with System Integrity Protection enabled (`[SIP-ON]`), zero guest Linux virtual machines, and zero proprietary translation layers.

The codebase provides two clean interfaces powered by the same Swift 6 core:
- **`NotOver.app`:** A native SwiftUI macOS application offering an uncluttered **Regular Mode** game library by default and an opt-in **Advanced Mode** (`Cmd+,`) for APFS bottle management, PE inspection, graphics routing, MetalFX sliders, and live Wine diagnostics.
- **`notover` CLI:** A scriptable Terminal binary bundled inside `NotOver.app` for health checks, binary inspection, multi-installer automation, headless benchmarking, and `.notover` / `.app` packaging.

---

## Quick Start

### Option A: Packaged macOS App (Recommended)

1. Download the Apple Notarized & stapled **`NotOver-0.5.1.dmg`** from [GitHub Releases](https://github.com/Renoceros/NotOver/releases/latest).
2. Drag `NotOver.app` into `/Applications` and open it.
3. On first launch, NotOver automatically extracts its bundled FOSS engine (`wine-11.23-arm64ec-fex-r1`) into `~/Library/Application Support/NotOver/Engines/`.
4. Add a Windows game via **Add Game (`+`)**, **Run Installer** (single or multi-setup Base + DLC), **Steam Depot** (QR login via `DepotDownloader`), or **Import `.notover`**.
5. Updates are delivered via **Sparkle 2** (**NotOver -> Check for Updates...**).

### Option B: CLI in Terminal

Link the CLI shipped inside `NotOver.app`:

```zsh
mkdir -p ~/.local/bin
ln -sf /Applications/NotOver.app/Contents/MacOS/notover ~/.local/bin/notover

notover doctor --self-test
notover inspect "/path/to/game.exe"
notover run "Papers, Please" --metal-hud
```

See [documentation/CLI_REFERENCE.md](./documentation/CLI_REFERENCE.md) and [documentation/wiki/CLI-Guide.md](./documentation/wiki/CLI-Guide.md) for every command and flag.

### Option C: Build from Source

```zsh
git clone https://github.com/Renoceros/NotOver.git
cd NotOver
./scripts/verify.sh
./scripts/bundle-app.sh
```

---

## Why NotOver?

Most Windows-on-macOS setups force a compromise you cannot inspect, patch, or redistribute. NotOver is engineered around four hard architectural boundaries:

| Avoided Compromise | NotOver Design Choice |
| :--- | :--- |
| **No commercial wrappers (`CrossOver`)** | Bottle orchestration, HiDPI presets, shader caching, and portable `.notover` recipes are 100% open source—fixes can be audited, rebuilt, and shared freely. |
| **No proprietary graphics (`Apple D3DMetal` / GPTK)** | Uses open-source **DXMT** (1-hop D3D10/11 -> Metal 4), **DXVK**, **`vkd3d-proton`**, and Mesa's **KosmicKrisp** Vulkan 1.4-on-Metal driver—patchable in source and legally redistributable. |
| **No Rosetta 2 lock-in** | Runs **Wine 11.23 ARM64EC + `FEX-darwin`** (`wine-11.23-arm64ec-fex-r1`) natively as `arm64` Mach-O binaries, JIT-translating only guest 64-bit Windows code (`wine-11.21-osx64-r1` remains available strictly as a diagnostic fallback). |
| **No 20+ GB Linux VM (`fxgl` / `steamac`)** | Executes directly in Darwin user-space with `~0 MB` initial APFS bottle overhead via `clonefile(2)`, native CoreAudio/HID, and direct Metal access—no guest kernel or Virtio-GPU IPC. |

<div align="center">
  <img src="./docs/resources/01-stack-comparison.svg" alt="NotOver vs VM and Legacy Wrapper Stacks" width="840" />
</div>

---

## Architecture & Capabilities

| Capability | Technical Mechanism |
| :--- | :--- |
| **Post-Rosetta CPU Translation** | Pairs **Wine 11.23 ARM64EC / WoW64** with **FEX-darwin** (`xtajit64.dll`), 16 KB Darwin page alignment, `highmem` `KUSER_SHARED_DATA` fault redirection, and cooperative backward-branch suspend checks. |
| **Minimum-Hop Metal 4 Graphics** | Routes **D3D10/11** directly to Metal in **1 hop** via **DXMT** (`arm64ec` + MetalFX spatial scaling) and routes **D3D8/9**, **Vulkan**, and **OpenGL** via **DXVK** / **Zink** / **KosmicKrisp**. |
| **Static PE Inspection & Icon Discovery** | `NotOverPE` inspects COFF headers, `.idata` / delay imports, runtime tags, and `.rsrc` icons (`RT_GROUP_ICON`) in `< 2 ms`, paired with async square-artwork discovery in game folders. |
| **Instant Zero-Copy APFS Bottles** | Clones Golden Template Prefixes via `clonefile(2)` in `< 15 ms`, strips `Z:\` (`dosdevices/z:`) by default for host quarantine, and mounts scoped `G:\` / `/Volumes` drives on demand. |
| **Global Shader Vault** | Shares compiled DXMT, KosmicKrisp, DXVK, and `vkd3d-proton` shader caches outside bottle prefixes so bottle resets keep zero-stutter caches intact. |
| **Multi-Setup Installers & `.notover` Bundles** | Sequences Base + DLC setups (or unpacks Inno/GOG packs natively with `innoextract`), exports portable `.notover` recipes/archives, and creates/removes `.app` shortcuts in `/Applications/Games` or `~/Applications/Games`. |
| **CLI + SwiftUI + In-App Help** | Built in **Swift 6** with strict concurrency, an offline **Help & Wiki** viewer (`Cmd+?`), per-bottle **QoL Settings** (mouse sensitivity scaling, multi-monitor targeting/dragging, FPS cap, Metal HUD, Force SDR), and signed **Sparkle 2** updates (`appcast.xml`). |

<div align="center">
  <img src="./docs/resources/02-translation-routing.svg" alt="Static PE Inspection and Graphics Translation Routing" width="840" />
</div>

---

## Progressive Game Validation Ladder

1. **Rung 0 (Cycle 0):** Synthetic `llvm-mingw` PE32/PE32+ probes, `d3d9_smoke`, `d3d11_smoke`, `notover_test.exe`, `kuser_shared_data_smoke`, `suspend_spinloop_smoke`, and `winhttp_cancel_smoke` — `[VERIFIED]`.
2. **Rung 1 — MMMVP (Cycle 1):** **`Papers, Please`** (`PapersPlease.exe`, Steam AppID `239030`, `x86_64` Unity IL2CPP D3D11 via 1-hop `DXMT -> Metal 4`) — `[VERIFIED]`.
3. **Rung 2 (Cycle 2):** 2D & 32-bit `WoW64` Indie titles (`shapez.io`, legacy `i386`).
4. **Rung 3 (Cycle 3):** Multithreaded Unity & 3D DirectX 11 titles (`Overcooked! 2` `[VERIFIED]`, `Factorio - Space Age` verified on `arm64ec-fex`, `Genshin Impact` `7.3.0` verified launching & patched against `winhttp` close UAF on both engines).
5. **Rung 4 (Cycle 4):** DirectX 12 titles via `vkd3d-proton + KosmicKrisp` (blocked on Issue `#9`).
6. **Rung 5 (Cycle 5):** Zero-bloat Native macOS `Steam.app` Play bridge (`compatibilitytools.d` + `NotOverSteamShim` IPC).

---

## Wiki, CLI & Documentation Index

| Document | Scope |
| :--- | :--- |
| **[Wiki Home](./documentation/wiki/Home.md)** | Guided overview across GUI, CLI, engines, and troubleshooting |
| **[GUI Guide](./documentation/wiki/GUI-Guide.md)** | Regular vs Advanced Mode, icon discovery, `.app` shortcuts, `.notover` sharing |
| **[CLI Reference (`notover`)](./documentation/CLI_REFERENCE.md)** | Exhaustive command, flag, and workflow reference for Terminal automation |
| **[Agent & Codex Optimization](./documentation/wiki/Agent-Optimization-Guide.md)** | How `Verified` is earned plus logs, JSON schemas, and tuning loops for AI agents |
| **[CLI Cookbook](./documentation/wiki/CLI-Guide.md)** | Task-oriented CLI recipes for GOG packs, SSD games, DPI, and trace logs |
| **[Bottles, Engines & Graphics](./documentation/wiki/Bottles-Engines-and-Graphics.md)** | APFS bottles, `Z:\` quarantine, `arm64ec-fex` vs `osx64`, DXMT/MetalFX |
| **[Roadmap (`v0.5.0 -> v1.0.0`)](./roadmap_v1.0.0.md)** | Completed `v0.5.0` baseline and remaining `M2`/`M3`/`M4` milestones to `v1.0.0` |
| **[Troubleshooting & FAQ](./documentation/wiki/Troubleshooting-and-FAQ.md)** | Logs, external SSD permissions, SteamStub `exit=53`, `i386` fallback, DX12 limits |
| **[User Guide](./documentation/04_USER_GUIDE.md)** | Concise step-by-step operating procedures (`SW-STE100`) |
| **[Architecture & Blueprint](./ARCHITECTURE.md)** | Module topology, process supervision, and lifecycle diagrams |
| **[Engine Build Spec](./documentation/ENGINE_BUILD_SPEC.md)** | Reproducible shell recipes (`engine-recipes/`) for building FOSS engines |
| **[Engineering Governance](./documentation/01_SRS.md)** | Full numbered suite (`01_SRS.md` through `08_DECISION_LOG.md`), [contracts/](./contracts/), [TASKS.md](./TASKS.md), [CHANGELOG.md](./CHANGELOG.md) |

---

## Security & Local Execution

- **Zero Telemetry:** NotOver contains no analytics, tracking, or background daemons.
- **System Integrity Protection (`[SIP-ON]`):** Always remains enabled; Wine/FEX JIT execution uses standard macOS Hardened Runtime entitlements (`contracts/entitlements.RuntimeHost.plist`).
- **Prefix Isolation:** Host root `/` (`Z:\`) is hidden from Windows bottles unless explicitly enabled.

---

## Known Gaps, Caveats & Engineering Reality Check

NotOver is an active, power-user FOSS orchestrator targeting **Linux Proton compatibility parity**—not a turnkey commercial wrapper:

1. **DirectX 12 (`vkd3d-proton` + `KosmicKrisp`) is Blocked ([Issue #9](https://github.com/Renoceros/NotOver/issues/9)):** `vkd3d-proton` fails `D3D12CreateDevice` (`hr=0x80070057`) until `KosmicKrisp` implements `VK_EXT_transform_feedback` and `VK_EXT_dynamic_rendering_unused_attachments` upstream in Mesa.
2. **Explicit Non-Goal (Kernel Anti-Cheat) & DRM Limits:** Kernel-level anti-cheat drivers (Vanguard, kernel BattlEye, kernel EAC, Ricochet, GameGuard) are permanently out of scope. Third-party WebView2/CEF launchers (EA App, Ubisoft Connect, Battle.net, Xbox Live) and Denuvo/VMProtect remain unsupported or untested.
3. **`NotOverSteamShim` Completeness ([Issue #7](https://github.com/Renoceros/NotOver/issues/7)):** Currently provides a minimal `AF_UNIX` IPC stub (`SteamAPI_Init` / `Shutdown` / session ping) and does not yet bridge Steam Cloud, P2P sockets, Friends lobbies, or Achievements.
4. **32-Bit `i386` WoW64 Boundary (`#4` / `D-010`):** Pure `wine-11.23-arm64ec-fex-r1` runs `x86_64` titles without Rosetta 2; legacy 32-bit `i386` titles hitting stock SIP low-4GB allocation limits can fall back to `wine-11.21-osx64-r1` per bottle.

---

## License

`NotOver` host source code, schemas, and documentation are licensed under the **MIT License** ([LICENSE](./LICENSE)). External runtime Engine Bundles aggregate OSI-approved open-source projects (`Wine`, `FEX`, `Mesa/KosmicKrisp`, `DXMT`, `DXVK`, `vkd3d-proton`) under their respective licenses—see [THIRD_PARTY_NOTICES.md](./THIRD_PARTY_NOTICES.md).
