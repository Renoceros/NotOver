# Project Decision Log (`D-XXX` Register) — NotOver

- **Document Status:** `[ACTIVE]`
- **Authority:** Single source of record for all architectural, runtime, UI, and open product decisions.

---

## How Agents & Teams Use This Log

- Unresolved items tagged `[UNDECIDED -> D-XXX]` in [documentation/01_SRS.md](./01_SRS.md) or [documentation/06_VV.md](./06_VV.md) live in Section 1 until resolved with owner sign-off.
- Decided records in Section 2 preserve historical context (`ADR-001` through `ADR-007` plus M1 milestones) so no architecture rationale is lost.

---

## 1. Open Decisions Queue (Requires Team / User Input)

### `D-010` — 32-Bit `i386` WoW64 & Sub-4GB Pagezero on Stock macOS 27 SIP (Issue `#4`)
- **Date Logged:** `2026-12-23`
- **Question:** How should `NotOver` obtain `com.apple.developer.cross-architecture-support` for `--mode 4k` builds vs relying on `wine-11.21-osx64-r1` fallback for 32-bit `i386` Unity games?
- **Current Fact:** `wine-11.23-arm64ec-fex-r1` proves sub-4GB `MAP_FIXED` reservations (`0x7ffe0000` `KUSER_SHARED_DATA`) and `posix_spawnattr_set_4k_page_size_np` fail `EPERM`/`KERN_INVALID_ARGUMENT` on stock macOS 27.0.1 SIP+AMFI without Apple's restricted `cross-architecture-support` provisioning profile; `wow64_seh_smoke32.exe` passes on `wine-11.21-osx64-r1` (`guard_hits=24`, `wp_hits=16`).
- **Options:**
  1. Provision Apple Developer capability profile for `com.apple.developer.cross-architecture-support` and pass `--mode 4k --profile <path>` to `engine-recipes/build-wine-arm64ec.sh`.
  2. Document `wine-11.21-osx64-r1` (`x86_64-rosetta-diagnostic`) as the 32-bit `i386` fallback on macOS 27 while tracking Wine/FEX upstream user-space 16 KB sub-page emulation for macOS 28.

### `D-011` — DirectX 12 via `KosmicKrisp` Fork & Upstream Mesa MR (Issue `#9`)
- **Date Logged:** `2026-12-21`
- **Question:** Prioritize a dedicated `mesa/mesa` `src/kosmickrisp/` fork implementing `VK_EXT_dynamic_rendering_unused_attachments` and `VK_EXT_transform_feedback` for `vkd3d-proton` (Rung 4 `HITMAN 3`) and upstream back to Mesa.
- **Options:** Fork Mesa `src/kosmickrisp/` during Milestone 3 (`~5-8` days effort) and keep `d3d12_smoke.exe` as the automated gate before commercial Rung 4 runs.

### `D-012` — Scope of Full `lsteamclient` IPC Bridge in `NotOverSteamShim` (Issue `#7`, `#8`)
- **Date Logged:** `2026-12-21`
- **Question:** Order of Steamworks interfaces (`ISteamRemoteStorage` Cloud Saves, `ISteamUserStats` Achievements, `ISteamMatchmaking` / `ISteamNetworkingSockets`) to implement cleanly over `AF_UNIX` IPC to native `Steam.app`.
- **Options:** Implement read/write Cloud storage + Achievements first in Milestone 2 (`#7`), followed by Lobby/Networking sockets (`#8`).

---

## 2. Decided Log (Immutable Architecture & Product Decisions)

### `D-001` — Reject Guest Linux VMs in Favor of Native Darwin User-Space (`ADR-001`)
- **Decided On:** `2026-11-30`
- **Decision:** Execute Windows binaries directly inside native Darwin `arm64` processes (`wine` Mach-O + `FEX-darwin` + `DXMT` / `KosmicKrisp`), prohibiting `libkrun` / `Hypervisor.framework` VMs and `Virtio-GPU Venus`.

### `D-002` — Primary CPU Translation via `Wine ARM64EC` + `FEX-darwin` (`ADR-002`)
- **Decided On:** `2026-11-30`
- **Decision:** Standardize primary runtime translation on native `arm64` Wine (`--enable-archs=arm64ec,aarch64,i386`) + `FEX-darwin`, retaining `x86_64-rosetta-diagnostic` only as an A/B diagnostic baseline for macOS 27.

### `D-003` — Dual Direct-Metal (`DXMT`) + Vulkan 1.4 (`KosmicKrisp`) Graphics Routing (`ADR-003`)
- **Decided On:** `2026-11-30`
- **Decision:** Route D3D10/11 directly through 1-hop `DXMT` (`winemetal.so` -> Metal 4) and route D3D9 (`DXVK`), D3D12 (`vkd3d-proton`), and OpenGL (`Zink`) through Mesa `KosmicKrisp`.

### `D-004` — SwiftPM-First Dual-Target (`notover` CLI + `NotOverApp`) in Swift 6 (`ADR-004`)
- **Decided On:** `2026-11-30`
- **Decision:** Define the host application in `Package.swift` under Swift 6 strict concurrency with shared core libraries backing both headless CLI automation and `@MainActor @Observable` SwiftUI views.

### `D-005` — APFS `clonefile(2)` Golden Prefixes & `Z:\` Quarantine (`ADR-005`)
- **Decided On:** `2026-11-30`
- **Decision:** Clone bottles from pre-initialized Golden Prefixes via APFS `clonefile(2)` and omit unrestricted `dosdevices/z:` -> `/` by default, mapping `G:\` strictly to the target game folder.

### `D-006` — MIT Host License Separated from LGPL-2.1+ External Engine Bundles (`ADR-006`)
- **Decided On:** `2026-11-30`
- **Decision:** License all Swift targets under MIT (`LICENSE`) and invoke external FOSS Engine Bundles across a process boundary governed by `contracts/engine-manifest.schema.json`.

### `D-007` — Declarative `RegistrySynthesizer` for Retina DPI & Display Config (`ADR-007`)
- **Decided On:** `2026-11-30`
- **Decision:** Synthesize `Windows Registry Editor Version 5.00` patches via `RegistrySynthesizer` (`regedit /S`) for `winemac.drv` Retina mode, DPI (`96`–`384`), and virtual desktop dimensions.

### `D-008` — Wine `11.23` `highmem` 16 KB Default Mode with Recursive Cellar `@rpath` Bundling (`PR #17`)
- **Decided On:** `2026-12-23`
- **Decision:** Build the `arm64ec-fex` primary bundle (`wine-11.23-arm64ec-fex-r1`) on Wine `11.23` with `engine-recipes/patches/wine-11.23-highmem-no-4k.patch` (`-DWINE_HIGH_USER_SHARED_DATA`) and relocate 30 Homebrew Cellar dylibs into `wine/lib` so stock macOS 27 SIP+AMFI runs pure `arm64` Wine + `FEX` + `DXMT` without disabling SIP.

### `D-009` — Minimal `< 32 KB` `notover_test.exe` Harness & Standard vs. Advanced HIG UI Split (`PR #18`, `PR #19`)
- **Decided On:** `2026-12-23`
- **Decision:** Add `engine-recipes/probes/notover_test.c` (`14848` bytes) bundled inside `Resources/Probes/notover_test.exe` for `notover doctor --self-test` and UI verification; default `NotOver.app` to clean **Standard Mode** (`notover.advancedMode = false`, single Play/Stop card control) and gate diagnostic/bottle tooling behind `Settings` (`Cmd+,`) **Advanced Mode**.

### `D-013` — Ordered Multi-Setup Installer Queue & Info-ZIP Zip64 Store Mode for `.notover` (`#21`, `0.3.0-m1 (4)`)
- **Decided On:** `2026-12-23`
- **Decision:** Extend `NotOverRecipe` with backward-compatible `installerSteps` (`RecipeInstallerStep`) and add `GameInstallerService.orderInstallerSequence` (`Base -> Expansion/DLC -> Patch`) so multi-setup packs (e.g., Factorio base + Space Age `.bin` chunks) install sequentially into one bottle. Use APFS `clonefile(2)` staging plus `/usr/bin/zip -0` (store mode) for payloads `> 32 MB` and `/usr/bin/unzip` extraction after empirical testing proved `ditto -c -k` emits corrupt offsets above 4 GiB.

### `D-014` — ARM64EC Dispatcher Fault Redirection for Legacy Low `KUSER_SHARED_DATA` Reads (`TASK-610`)
- **Decided On:** `2026-12-26`
- **Decision:** Apply `engine-recipes/patches/fex/0001-ARM64EC-Redirect-highmem-KUSER_SHARED_DATA-reads.patch` (`Source/Windows/ARM64EC/Module.cpp`, `HandleLowSharedUserDataRead`) so FEX intercepts `STATUS_ACCESS_VIOLATION` read faults in `[0x7FFE0000, 0x7FFE1000)`, verifies at runtime via `NtQueryVirtualMemory` that `0x7FFE0000` is unmapped (`MEM_FREE`) and `0x1007FFE0000` is committed (`MEM_COMMIT`), emulates the faulting ARM64 scalar/pair/TSO/SIMD load against `0x1007FFE0000 + offset`, and advances `Pc` by 4 before guest SEH dispatch.
- **Rationale:** Enables 64-bit commercial games with hardcoded `0x7FFE0000` reads (such as `GenshinImpact.exe`) to run cleanly in `highmem` mode on stock SIP-enabled macOS without `com.apple.developer.cross-architecture-support` or guest binary patching, while preserving zero overhead and native behavior if a `--mode 4k` loader is later provisioned.

### `D-015` — Cooperative `SuspendDoorbell` Checks on Backward Conditional Branches in `FEXCore` (`TASK-612`)
- **Decided On:** `2026-12-26`
- **Decision:** Apply `engine-recipes/patches/fex/0002-ARM64EC-Emit-suspend-check-on-backward-CondJump.patch` so `Arm64JITCore::Op_CondJump` (`BranchOps.cpp`) emits `EmitSuspendInterruptCheck()` whenever `TrueTargetLabel->Backward.Location` is set.
- **Rationale:** `JIT.cpp` already emitted `EmitSuspendInterruptCheck()` on backward unconditional `PendingTargetLabel` jumps and at block entry points, but intra-block backward conditional branches (such as x86_64 spinlocks and polling loops) omitted the doorbell check. Adding the check prevents multi-thread `SuspendThread` / `GetThreadContext` deadlocks during Unity GC and anti-tamper thread inspection without touching guest memory or `NZCV` flags.

### `D-016` — `winhttp` Request Handle-Close Queue Cancellation & Copy Guard (`TASK-613`)
- **Decided On:** `2026-12-27`
- **Decision:** Apply `engine-recipes/patches/wine/0001-winhttp-Cancel-and-guard-request-queue-on-handle-close.patch` across both `wine-11.23-arm64ec-fex-r1` (`build-wine-arm64ec.sh`) and `wine-11.21-osx64-r1` (`build-winhttp-osx64.sh` via `assemble-engine-bundle.sh`), implementing `request_handle_closing`, `queue->cancelled`, locked `read_data_guarded` guest-buffer copies, and a `-1` socket check in `netconn_cancel_io`. Deduplicate `GStreamer.framework` `libMoltenVK.dylib` via relative symlink in `--arch osx64` and sync `winhttp.dll` inside `EngineCatalogDownloader.stageEngineRuntimeDLLs`.
- **Rationale:** Forensics of mid-mission `cri_vip_unity.dll` (`[CRIWARE] Vip`) crashes on both engines showed async `WinHttpReadData` (`0x2000` chunks) racing `WinHttpCloseHandle` + caller buffer deallocation when `HttpReqPC` aborted an HTTP stream (`request_vtbl.handle_closing` was `NULL`, causing `task_read_data` -> `ucrtbase!memcpy` into unmapped memory). Guarding guest-buffer copies under `queue.lock` avoids callback lock deadlocks while making post-close buffer writes impossible.

### `D-017` — Sparkle 2 Direct Distribution & Notarization Pipeline Outside Mac App Store (`TASK-614`)
- **Decided On:** `2026-12-27`
- **Decision:** Adopt Sparkle 2 (`>= 2.6.0`, resolved `2.11.1`) via SwiftPM for `NotOverApp`, embed & inside-out sign `Sparkle.framework` helpers (`Downloader.xpc`, `Installer.xpc`, `Updater.app`, `Autoupdate` preserving its identifier entitlement) via `scripts/sign-notover-app.sh`, and automate `xcrun notarytool` + `xcrun stapler` + `appcast.xml` generation inside `scripts/package-dist.sh`.
- **Rationale:** `NotOver` requires non-sandboxed subprocess supervision, Hardened Runtime JIT (`allow-jit`, `allow-unsigned-executable-memory`, `cs-disable-executable-page-protection`), and `com.apple.security.custom-x18-abi-toggle` for child Wine processes, which precludes Mac App Store sandboxing. Direct Developer ID notarization paired with Sparkle 2 EdDSA-signed GitHub Release DMGs delivers one-click verified updates without maintaining split builds.
