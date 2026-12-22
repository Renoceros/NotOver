# NotOver — Post-Rung-3 Engineering Plan & Atomic Issue Map

> **Scope & Compatibility Target:** `NotOver` targets **Linux Proton compatibility parity** on Apple Silicon (`arm64`, macOS 27+/28) with zero Linux VMs and 100% FOSS runtimes. Kernel-level anti-cheat games (Vanguard, kernel BattlEye, kernel EAC, Ricochet, GameGuard) and Intel Macs are explicit permanent Non-Goals ([documentation/01_SRS.md](./documentation/01_SRS.md)).
>
> **Status:** Planning & GitHub issue atomization complete (`M1`–`M4`, Issues `#1`–`#12`). Execution is scheduled milestone by milestone.

---

## Executive Summary & Milestone Dependency Graph

```mermaid
flowchart LR
    M1["M1: Pure ARM64EC Engine & WoW64 (#1-#4)"] --> M2["M2: Native Steam Play & lsteamclient (#5-#8)"]
    M1 --> M3["M3: DX12 & Rung 2-4 Catalogue (#9-#10)"]
    M1 --> M4["M4: Hosted Bundles & Release v1.0 (#11-#12)"]
    M2 --> M4
```

| Milestone | GitHub Milestone | Issues | Primary Outcome | Est. Effort |
| :--- | :--- | :--- | :--- | :--- |
| **M1** | [M1: Pure ARM64EC Engine & WoW64 Stability](https://github.com/Renoceros/NotOver/milestone/1) | `#1`, `#2`, `#3`, `#4` | Survive macOS 28 Rosetta 2 removal with native `arm64` Wine + `winemetal.so` + `FEX-darwin`; fix 32-bit WoW64 Unity Mono signal-stack crashes. | 2–4 days |
| **M2** | [M2: Native Steam Play & lsteamclient IPC (Rung 5)](https://github.com/Renoceros/NotOver/milestone/2) | `#5`, `#6`, `#7`, `#8` | Automate the interim `steam_client` wrapper/DPI fixes (`#5`–`#6`, ~0.5 day), then replace Windows `Steam.exe` entirely with real `lsteamclient` IPC to native macOS `Steam.app` (`#7`–`#8`). | 2.5–4.5 days |
| **M3** | [M3: DirectX 12 & Commercial Catalogue Validation (Rungs 2-4)](https://github.com/Renoceros/NotOver/milestone/3) | `#9`, `#10` | Fork Mesa `KosmicKrisp` to implement `VK_EXT_dynamic_rendering_unused_attachments` + `VK_EXT_transform_feedback` (`#9`) for `vkd3d-proton` (`HITMAN 3`) and upstream via MR; complete Rung 2–3 catalogue validation (`#10`). | 5–8 days |
| **M4** | [M4: Hosted Engine Bundles & Public Release Readiness (v1.0.0)](https://github.com/Renoceros/NotOver/milestone/4) | `#11`, `#12` | Publish checksummed `.tar.zst` Engine Bundles on GitHub Releases for 1-click `EngineCatalogDownloader` installs and add Developer ID signing + notarization. | 1 day |

---

## Milestone 1: Pure ARM64EC Engine & WoW64 Stability (macOS 28 Ready)

Everything in `NotOver` except the Wine host binaries (`wine`, `wineserver`, `ntdll.so`, `winemac.so`, `winemetal.so`) is already `arm64` native. Moving the Wine host process off `x86_64` Rosetta 2 future-proofs `NotOver` for macOS 28 and removes Rosetta 2's exception-server interaction with 32-bit WoW64 signal stacks.

### [#1](https://github.com/Renoceros/NotOver/issues/1) — `feat(engine): compile pure arm64 Mach-O Wine 11+ (--enable-archs=arm64ec,i386) for macOS 28`
- **Target Files:** `engine-recipes/build-wine-arm64ec.sh`, `engine-recipes/patches/`
- **Technical Scope:**
  - Configure Wine 11.21+ for `aarch64-apple-darwin` with `--enable-archs=arm64ec,i386` and `--enable-win64` using `llvm-mingw` (`arm64ec-w64-mingw32-clang`, `i686-w64-mingw32-clang`) and Xcode Clang (`arm64`).
  - Preserve `-Wl,-pagezero_size,0x4000` in `wine-preloader` for low-4GB 32-bit address space reservation on 16 KB Darwin kernels.
  - Ensure `winemac.so` exports `macdrv_client_surface_acquire_metal_swapchain` and `WineMetalView` symbols required by DXMT.
  - Bundle `FEX-darwin` `xtajit64.dll` (`system32`) and `xtajit.dll` (`syswow64`) with `HKLM\Software\Microsoft\Wow64` registry keys.
  - Sign all `arm64` Mach-O binaries with [contracts/entitlements.RuntimeHost.plist](./contracts/entitlements.RuntimeHost.plist).
- **Acceptance Criteria:** `file` confirms `arm64` Mach-O across `wine`, `wineserver`, `ntdll.so`, `winemac.so`; `pe_exit64.exe` and `pe_exit32.exe` exit `0` with zero Rosetta 2 translation.

### [#2](https://github.com/Renoceros/NotOver/issues/2) — `feat(engine): compile native arm64 winemetal.so and arm64ec DXMT builtins`
- **Target Files:** `engine-recipes/build-dxmt-arm64ec.sh`
- **Technical Scope:**
  - Cross-compile `3Shain/dxmt` (`v0.80+`) Unix backend `winemetal.so` as native `arm64` Mach-O linked against `Metal.framework`, `MetalFX.framework`, and `QuartzCore.framework`.
  - Build PE builtins (`d3d11.dll`, `d3d10core.dll`, `dxgi.dll`, `winemetal.dll`) for `arm64ec-windows` (or `x86_64-windows` + ARM64EC thunks) and `i386-windows`.
- **Acceptance Criteria:** `file winemetal.so` reports `arm64`; `d3d11_smoke.exe` renders and exits `0` on Apple M5 via pure `arm64` Wine.

### [#3](https://github.com/Renoceros/NotOver/issues/3) — `feat(engine): assemble and validate wine-11.x-arm64ec-fex Engine Bundle across Rungs 0-3`
- **Target Files:** `engine-recipes/assemble-engine-bundle.sh`, [contracts/engine-manifest.schema.json](./contracts/engine-manifest.schema.json)
- **Technical Scope:**
  - Emit `wine-11.21-arm64ec-fex-r1` with `"translationProfile": "arm64ec-fex"`, `arm64` `GStreamer.framework`, and `arm64` `KosmicKrisp` ICD (`graphics/kosmickrisp/kosmickrisp_mesa_icd.json`).
  - Verify `EngineRegistryActor` automatically prefers `arm64ec-fex` over `x86_64-rosetta-diagnostic`.
- **Acceptance Criteria:** All 7 Rung 0 probes + **Papers, Please** (Rung 1) + **Overcooked! 2** `crossplay_branch` (Rung 3) pass with visual `screencapture` verification and `0` orphan processes.

### [#4](https://github.com/Renoceros/NotOver/issues/4) — `bug(runtime): 32-bit WoW64 Unity 2017 Mono hits virtual_setup_exception nested exception on signal stack`
- **Target Files:** `engine-recipes/probes/wow64_seh_smoke32.c`, `engine-recipes/build-probes.sh`, `engine-recipes/patches/`
- **Technical Scope:**
  - Reproduce deterministically with a 32-bit `i386` C probe triggering `AddVectoredExceptionHandler` + `VirtualProtect` guard-page fault.
  - Re-test under pure `arm64` Wine + `FEX-darwin` (`xtajit.dll`, `#1`); if still reproducible, patch Darwin signal-stack sizing / 16 KB page alignment in `ntdll/unix/`.
- **Acceptance Criteria:** `wow64_seh_smoke32.exe` passes and legacy 32-bit Unity 2017 Mono completes `Begin MonoManager ReloadAssembly`.

---

## Milestone 2: Native Steam Play & `lsteamclient` IPC (Rung 5)

Harden the interim in-bottle Windows `Steam.exe` path immediately (`#5`, `#6`) so `.bind` (`SteamStub`) titles work reliably out-of-the-box today, then eliminate Windows `Steam.exe` completely via real `lsteamclient` IPC (`#7`, `#8`).

### [#5](https://github.com/Renoceros/NotOver/issues/5) — `feat(steam-bridge): automate --in-process-gpu steamwebhelper wrapper and steam.cfg in steam_client verb`
- **Target Files:** `engine-recipes/steam-shim/steamwebhelper_wrapper.c`, [Sources/NotOverCore/DependencyVerbInstaller.swift](./Sources/NotOverCore/DependencyVerbInstaller.swift)
- **Technical Scope:** Check in `steamwebhelper_wrapper.c` (`--in-process-gpu --no-sandbox`) and automate backup (`steamwebhelper_real.exe`), wrapper placement, and `Steam/steam.cfg` (`BootStrapperInhibitAll=Enable`) inside the `steam_client` verb.
- **Acceptance Criteria:** `notover verb install steam_client` produces a visibly rendered (non-black) Steam Sign-In window with zero manual edits.

### [#6](https://github.com/Renoceros/NotOver/issues/6) — `bug(steam-bridge): Windows Steam CEF renders low-res/blurry under software compositing on Retina displays`
- **Target Files:** `engine-recipes/steam-shim/steamwebhelper_wrapper.c`, [Sources/NotOverCore/RegistrySynthesizer.swift](./Sources/NotOverCore/RegistrySynthesizer.swift)
- **Technical Scope:** Pass `--force-device-scale-factor=2` (or bottle DPI scale) in `steamwebhelper_wrapper.c` paired with `RetinaMode=Y` and verify crisp text + accurate mouse hit-testing.

### [#7](https://github.com/Renoceros/NotOver/issues/7) — `feat(steam-bridge): implement lsteamclient IPC bridge in NotOverSteamShim for Steam Cloud, Friends, and Achievements`
- **Target Files:** [engine-recipes/steam-shim/notover_steam_shim.c](./engine-recipes/steam-shim/notover_steam_shim.c), [engine-recipes/steam-shim/build-steam-shim.sh](./engine-recipes/steam-shim/build-steam-shim.sh), [Sources/NotOverBridges/SteamShimBridge.swift](./Sources/NotOverBridges/SteamShimBridge.swift)
- **Technical Scope:**
  - Expand `NotOverSteamShim` from the minimal `AF_UNIX` ping scaffold into a clean-room `lsteamclient` / `steamclient64.dll` + `steamclient.dll` bridge forwarding `ISteamUser`, `ISteamUserStats`, `ISteamRemoteStorage` (Cloud saves), `ISteamApps`, `ISteamFriends`/`ISteamMatchmaking`, and `ISteamNetworkingSockets` over `AF_UNIX` to native macOS `Steam.app` (without injecting into `Steam.app` or stripping `.bind` DRM).
  - Populate `HKCU\Software\Valve\Steam\ActiveProcess` cleanly for `.bind` validation.
- **Acceptance Criteria:** `Papers, Please` and `Overcooked! 2` run with `0` Windows `Steam.exe`/`steamwebhelper.exe` processes and working Cloud saves + Achievements.

### [#8](https://github.com/Renoceros/NotOver/issues/8) — `feat(steam-bridge): validate Rung 5 one-click Play from native macOS Steam.app via compatibilitytools.d`
- **Target Files:** [Sources/NotOverBridges/SteamIntegrationService.swift](./Sources/NotOverBridges/SteamIntegrationService.swift), [TASKS.md](./TASKS.md) (`TASK-505`)
- **Acceptance Criteria:** Clicking **Play** in native macOS `Steam.app` launches Rung 1 & Rung 3 titles through `compatibilitytools.d/NotOver`, syncs Cloud saves, and leaves `0` orphan processes 3 seconds after exit.

---

## Milestone 3: DirectX 12 & Commercial Catalogue Validation (Rungs 2–4)

### [#9](https://github.com/Renoceros/NotOver/issues/9) — `bug(graphics): DirectX 12 (vkd3d-proton) blocked on Mesa KosmicKrisp missing VK_EXT_transform_feedback and VK_EXT_dynamic_rendering_unused_attachments`
- **Target Files:** [engine-recipes/probes/d3d12_smoke.c](./engine-recipes/probes/d3d12_smoke.c), [engine-recipes/assemble-engine-bundle.sh](./engine-recipes/assemble-engine-bundle.sh), [TASKS.md](./TASKS.md) (`TASK-401`, `TASK-403`)
- **Actionable Fork & Upstream Contribution Strategy (`mesa/mesa` `src/kosmickrisp/`):**
  1. **`VK_EXT_dynamic_rendering_unused_attachments` (~1 day):** Relax dynamic rendering attachment compatibility checks and skip unused/null attachments in `kk_cmd_render.c` and `kk_graphics_pipeline.c` (mirroring `Honeykrisp` / `NVK`), and advertise `EXT_dynamic_rendering_unused_attachments = true` in `kk_physical_device.c`.
  2. **`VK_EXT_transform_feedback` (~3–5 days):** Lower vertex/stream-out outputs in NIR to Metal storage buffer writes (mirroring `Honeykrisp` / `NVK`), implement `vkCmdBindTransformFeedbackBuffersEXT` / `Begin` / `End` / `DrawIndirectByteCountEXT` + indexed queries, and advertise `EXT_transform_feedback` features/properties.
  3. **Validation & Upstream MR:** Validate against Khronos Vulkan CTS (`dEQP-VK.dynamic_rendering.*`, `dEQP-VK.transform_feedback.*`), ship the patched `KosmicKrisp` in our Engine Bundle, verify `d3d12_smoke.exe` + **HITMAN 3** (Rung 4), and submit clean upstream Merge Request(s) to `mesa/mesa` on Freedesktop GitLab.

### [#10](https://github.com/Renoceros/NotOver/issues/10) — `chore(runtime): validate remaining Rung 2-3 catalogue titles, mfplat cutscenes, and 4-player gamepad rumble`
- **Target Files:** [TASKS.md](./TASKS.md) (`TASK-205`, `TASK-304`), [README.md](./README.md)
- **Technical Scope:** Validate `shapez.io` (Rung 2), `Bloons TD 6`, `Oxygen Not Included`, `House Flipper` (Rung 3), real-game `mfplat` WMV/H.264/VC-1 cutscenes, and 4-player `GCController` / `XInputSetState` rumble in `Overcooked! 2`.

---

## Milestone 4: Hosted Engine Bundles & Public Release Readiness (`v1.0.0`)

### [#11](https://github.com/Renoceros/NotOver/issues/11) — `feat(release): publish checksummed .tar.zst FOSS Engine Bundles to GitHub Releases for EngineCatalogDownloader`
- **Target Files:** `.github/workflows/build-engine-bundle.yml`, [Sources/NotOverCore/EngineCatalogDownloader.swift](./Sources/NotOverCore/EngineCatalogDownloader.swift)
- **Acceptance Criteria:** `NotOverApp` `EngineCatalogView` downloads, SHA-256 verifies, extracts, and switches a bottle to a hosted `.tar.zst` Engine Bundle in one click.

### [#12](https://github.com/Renoceros/NotOver/issues/12) — `feat(release): add Apple Developer ID signing and notarization to bundle-app.sh and CI release workflow`
- **Target Files:** [scripts/bundle-app.sh](./scripts/bundle-app.sh), [.github/workflows/ci-release.yml](./.github/workflows/ci-release.yml)
- **Acceptance Criteria:** Tagged release `.dmg` passes `spctl -a -vvv -t exec NotOver.app` and `xcrun stapler validate NotOver.dmg`; local dev builds keep ad-hoc `-` signing as default.

---

## Recommended Execution Order (For Later Sessions)
1. **Quick Win (0.5 day):** `#5` -> `#6` (automate `steamwebhelper` wrapper + Retina scaling in `steam_client` verb).
2. **Core Architectural Leap (2–4 days):** `#1` -> `#2` -> `#3` -> `#4` (pure `arm64ec-fex` Engine Bundle + 32-bit WoW64 signal-stack fix).
3. **Zero-Bloat Steam UX (2–4 days):** `#7` -> `#8` (real `lsteamclient` IPC + Rung 5 native `Steam.app` Play).
4. **DX12 + Catalogue + Release (6–9 days):** `#9` (KosmicKrisp fork + upstream MR + `HITMAN 3`) -> `#10` -> `#11` -> `#12`.
