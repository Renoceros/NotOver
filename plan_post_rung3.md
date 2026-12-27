# NotOver — Post-`v0.5.0` Engineering Plan & Issue Map (`v0.5.0` -> `v1.0.0`)

> **Scope & Compatibility Target:** `NotOver` targets **Linux Proton compatibility parity** on Apple Silicon (`arm64`, `macOS 26.0+`) with zero Linux VMs and 100% FOSS runtimes. Kernel-level anti-cheat games (Vanguard, kernel BattlEye, kernel EAC, Ricochet, GameGuard) and Intel Macs are explicit permanent Non-Goals ([documentation/01_SRS.md](./documentation/01_SRS.md)).
>
> **Status (`2026-12-27`):** `v0.5.0` shipped with **M1 Core** (`#1`–`#3` closed), **Sparkle 2 + Apple Notarization** (`#11`–`#12` local release pipeline complete), FEX/Wine crash fixes (`TASK-610`–`TASK-613`), UI/HIG + icon discovery (`TASK-615`), and CLI/GitHub Wiki docs. Open work (`#4`–`#10` plus cloud CI runner modernization for `#11`–`#12`) leads directly to **`v1.0.0`** via [roadmap_v1.0.0.md](./roadmap_v1.0.0.md).

---

## Milestone Dependency Graph (`v0.5.0` -> `v1.0.0`)

```mermaid
flowchart LR
    V05["v0.5.0 Shipped: ARM64EC+FEX, DXMT, Sparkle 2, Notarized DMG (#1-#3)"] --> M2["v0.6.0 / M2: Native Steam Play & lsteamclient (#5-#8)"]
    V05 --> M1R["v0.7.0 / M1+M3: WoW64 (#4), Agent FPS & Rung 2-3 Catalogue (#10)"]
    V05 --> M3["v0.8.0 / M3: DX12 KosmicKrisp + vkd3d-proton (#9)"]
    M2 --> V10["v0.9.0 / v1.0.0 / M4: macOS 26+ CI Automation (#11-#12 CI) & Public GA"]
    M1R --> V10
    M3 --> V10
```

| Milestone / Target | Open Issues | Completed Baseline | Remaining Outcome | Est. Effort |
| :--- | :--- | :--- | :--- | :--- |
| **M1: ARM64EC & WoW64** -> `v0.7.0` | `#4` | `#1`, `#2`, `#3` (`[CLOSED]` in `v0.5.0`), `TASK-610`–`TASK-613` | Pure `arm64` Wine `11.23` + `FEX-darwin` + `winemetal.so` shipped; evaluate `#4` (`i386` WoW64 `cross-architecture-support` entitlement vs `wine-11.21-osx64-r1` fallback). | 0.5–2 days |
| **M2: Native Steam Play (Rung 5)** -> `v0.6.0` | `#5`, `#6`, `#7`, `#8` | `SteamVDFParser`, `compatibilitytools.d` registration, minimal `AF_UNIX` ping scaffold | Automate interim `steamwebhelper` wrapper + Retina scaling (`#5`–`#6`), then replace `Steam.exe` completely via `lsteamclient` IPC (`#7`–`#8`). | 2.5–4.5 days |
| **M3: DX12 & Commercial Catalogue** -> `v0.7.0` / `v0.8.0` | `#9`, `#10` | `Papers, Please` (R1), `Overcooked! 2` (R3), `Factorio`, `Genshin Impact` | Fork Mesa `KosmicKrisp` for `VK_EXT_dynamic_rendering_unused_attachments` + `VK_EXT_transform_feedback` (`#9` / `HITMAN 3`); complete Rung 2–3 catalogue, `mfplat`, and 4-player rumble (`#10`) plus automated agent FPS telemetry. | 5–8 days |
| **M4: Hosted Bundles & CI Automation** -> `v0.9.0` / `v1.0.0` | `#11`, `#12` (CI) | Local Apple Notarized `.dmg`, Sparkle `appcast.xml`, `engine-catalog.json`, `wine-11.23-arm64ec-fex-r1.tar.gz` shipped in `v0.5.0` | Move GitHub Actions workflows from `macos-15` to `macOS 26+` arm64 runners for cloud CI builds, notarization secrets, and `.tar.zst` engine publishing. | 1 day |

---

## Remaining Open Issues Detail (`#4`–`#12`)

### [#4](https://github.com/Renoceros/NotOver/issues/4) — `bug(runtime): 32-bit WoW64 Unity 2017 Mono hits virtual_setup_exception nested exception on signal stack`
- **Status (`v0.5.0`):** `wow64_seh_smoke32.c` added (`TASK-601`). On stock macOS SIP/AMFI, low-4GB allocation (`--mode 4k`) requires Apple-approved `com.apple.developer.cross-architecture-support`; `wine-11.21-osx64-r1` remains the working per-bottle diagnostic fallback.
- **Target (`v0.7.0`):** Re-evaluate entitlement approval or Wine WoW64 highmem reservation workarounds for legacy `i386` titles.

### [#5](https://github.com/Renoceros/NotOver/issues/5) & [#6](https://github.com/Renoceros/NotOver/issues/6) — Interim Windows `steam_client` Verb Polish (`v0.6.0` Quick Win)
- Automate `--in-process-gpu --no-sandbox` `steamwebhelper` wrapper (`#5`) and `--force-device-scale-factor=2` Retina CEF scaling (`#6`) + `Steam/steam.cfg` (`BootStrapperInhibitAll=Enable`) inside [Sources/NotOverCore/DependencyVerbInstaller.swift](./Sources/NotOverCore/DependencyVerbInstaller.swift) so `.bind` SteamStub DRM titles work cleanly while `#7` is built.

### [#7](https://github.com/Renoceros/NotOver/issues/7) & [#8](https://github.com/Renoceros/NotOver/issues/8) — Real `lsteamclient` IPC & Native macOS `Steam.app` Play (`v0.6.0` / Rung 5)
- Expand [engine-recipes/steam-shim/notover_steam_shim.c](./engine-recipes/steam-shim/notover_steam_shim.c) and [Sources/NotOverBridges/SteamShimBridge.swift](./Sources/NotOverBridges/SteamShimBridge.swift) into a clean-room `lsteamclient` bridge forwarding `ISteamUser`, `ISteamUserStats`, `ISteamRemoteStorage` (Cloud saves), `ISteamFriends`/`Matchmaking`, and `ISteamNetworkingSockets` over `AF_UNIX` to native macOS `Steam.app`.
- Validate Rung 1–3 titles launching directly from macOS `Steam.app` **Play** via `compatibilitytools.d/NotOver` (`#8`, `TASK-505`) with zero Windows `Steam.exe` processes.

### [#9](https://github.com/Renoceros/NotOver/issues/9) — DirectX 12 (`vkd3d-proton`) Blocked on Mesa `KosmicKrisp` (`v0.8.0` / Rung 4)
- **Target:** Fork `mesa/mesa` `src/kosmickrisp/` to implement:
  1. `VK_EXT_dynamic_rendering_unused_attachments` (`~1 day`): relax attachment compatibility checks in `kk_cmd_render.c` and `kk_graphics_pipeline.c`.
  2. `VK_EXT_transform_feedback` (`~3–5 days`): NIR lowering to Metal storage buffer writes + `vkCmd*TransformFeedback*EXT` commands.
- **Gate:** Pass Khronos Vulkan CTS subsets, bundle patched `KosmicKrisp`, verify `d3d12_smoke.exe` + **HITMAN 3** (Rung 4), and submit upstream Merge Request(s) to `mesa/mesa`.

### [#10](https://github.com/Renoceros/NotOver/issues/10) — Remaining Rung 2–3 Catalogue, Agent Telemetry, `mfplat` & Controller Rumble (`v0.7.0`)
- Complete validation on `shapez.io` (Rung 2), `Bloons TD 6`, `Oxygen Not Included`, `House Flipper` (Rung 3), commercial `mfplat` video cutscenes, and 4-controller `XInputSetState` rumble in `Overcooked! 2`.
- Extend `BenchmarkRecord` capture (`steadyStateFps` parsing from Metal HUD logs + clean GUI user-Stop status handling) to power autonomous Codex optimization runs documented in [documentation/wiki/Agent-Optimization-Guide.md](./documentation/wiki/Agent-Optimization-Guide.md).

### [#11](https://github.com/Renoceros/NotOver/issues/11) & [#12](https://github.com/Renoceros/NotOver/issues/12) — Cloud CI Runner Modernization (`v0.9.0`)
- **Completed Locally in `v0.5.0`:** `scripts/package-dist.sh` builds Developer ID signed, Apple Notarized & stapled `NotOver.app` + `NotOver-<version>.dmg`, signs all 76 engine Mach-O binaries inside `wine-11.23-arm64ec-fex-r1.tar.gz`, emits `engine-catalog.json`, and signs Sparkle `appcast.xml`.
- **Remaining:** Migrate `.github/workflows/ci.yml` and `.github/workflows/ci-release.yml` off `macos-15` onto `macOS 26+` arm64 runners with CI keychain/notary secrets so tagged GitHub Releases build and verify hands-free in CI.

---

## Execution Order (`v0.5.0` -> `v1.0.0`)
1. **`v0.6.0` (Steam Bridge):** `#5` -> `#6` -> `#7` -> `#8` (first quick win + eliminate Windows `Steam.exe` bloat).
2. **`v0.7.0` (Telemetry & Catalogue):** Agent `steadyStateFps` / `BenchmarkRecord` polish + `#10` + `#4`.
3. **`v0.8.0` (DirectX 12):** `#9` (`KosmicKrisp` fork + upstream MR + `HITMAN 3` Rung 4).
4. **`v0.9.0` -> `v1.0.0` (Public GA):** `#11`/`#12` `macOS 26+` CI workflow migration + full Rung 0–5 GA sign-off.
