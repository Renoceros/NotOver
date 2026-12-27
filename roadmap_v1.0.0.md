# Strategic Release Roadmap (`v0.5.0` -> `v1.0.0`)

This roadmap defines the completed foundation (`v0.0.1` -> `v0.5.0`) and the remaining milestone releases taking **NotOver** from `v0.5.0` to **`v1.0.0`** on Apple Silicon (`arm64`, `macOS 26.0+`), strictly preserving the project's **Zero-VM** (`[NO-VM]`), **100% Open-Source** (`[FOSS-ONLY]`), and **SIP-Enabled** (`[SIP-ON]`) invariants.

---

## Shipped Baseline (`v0.0.1` -> `v0.5.0`)

| Cycle / Release | Status | Anchor Deliverables & Verified Outcomes |
| :--- | :--- | :--- |
| **Cycle 0 (`v0.0.1`)** | `[DONE]` | Reproducible `engine-recipes/` shell toolchain (`llvm-mingw`, Wine, FEX, DXMT, DXVK, KosmicKrisp), Hardened Runtime JIT entitlements, Golden Prefix `Z:\` quarantine, Rung 0 synthetic probes (`4/4` pass). |
| **Cycle 1 (`v0.1.0`)** | `[DONE]` | Swift 6 modular package (`NotOverModels`, `NotOverPE`, `NotOverCore`, `NotOverRuntime`, `NotOverCLI`, `NotOverApp`), APFS `clonefile(2)` bottles, static PE auto-routing, process-group reaper, Rung 1 **`Papers, Please`** (`PapersPlease.exe`, AppID `239030`, 1-hop `DXMT -> Metal 4`) `verified_gold`. |
| **Cycle 2 (`v0.2.0`)** | `[DONE]` | Retina/HiDPI (`96..384` DPI) registry synthesis, native `DependencyVerbInstaller` (`vcrun*`, `steam_client`), 32-bit `WoW64` & OpenGL `Zink` Rung 0 probes, **Overcooked! 2** (`crossplay_branch`, `58.8 FPS`), and `.app` shortcut generation. |
| **Cycle 3 / M1 Core (`v0.3.0-m1` -> `v0.5.0`)** | `[DONE]` | Pure `arm64` Mach-O **Wine `11.23` + `FEX-darwin`** (`wine-11.23-arm64ec-fex-r1`, `#1`–`#3`), native `arm64` `DXMT v0.81`, Global `ShaderVault`, multi-setup `.notover` bundling (`#21`), `notover_test.exe` (`#14`), `highmem` `KUSER_SHARED_DATA` redirection (`TASK-610`), `CondJump` cooperative suspend check (`TASK-612`), `winhttp` async close UAF patch (`TASK-613`), **Sparkle 2** auto-updates + **Apple Notarization** (`TASK-614`), PE/square icon discovery, HIG Regular/Advanced UI, and CLI/Wiki docs (`TASK-615`). Verified live on **Factorio - Space Age** and **Genshin Impact `7.3.0`**. |

---

## Forward Roadmap (`v0.5.0` -> `v1.0.0`)

| Release | Milestone Scope | Linked Issues | Target Outcomes & Exit Gates |
| :--- | :--- | :--- | :--- |
| **`v0.6.0`** | **Native Steam Play & `lsteamclient` IPC (`M2` / Rung 5)** | `#5`, `#6`, `#7`, `#8` | Automate `--in-process-gpu` + Retina CEF scaling in `steam_client` verb (`#5`, `#6`), then replace in-bottle `Steam.exe` with full `NotOverSteamShim` (`lsteamclient` IPC) bridging Steam Cloud saves, Friends/Lobbies, and Achievements to native macOS `Steam.app` via `compatibilitytools.d/NotOver` (`#7`, `#8`, `TASK-505`). |
| **`v0.7.0`** | **WoW64 Polish, Agent Telemetry & Rung 2–3 Catalogue (`M1`/`M3`)** | `#4`, `#10` | Add automated Metal HUD `steadyStateFps` capture into `BenchmarkRecord` and distinguish clean user **Stop** exits from crashes for Codex/agent optimization loops; validate `shapez.io`, `Bloons TD 6`, `Oxygen Not Included`, `House Flipper`, real `mfplat` cutscenes, and 4-player controller rumble (`#10`); resolve/document 32-bit `i386` WoW64 low-4GB SIP gating (`#4`). |
| **`v0.8.0`** | **DirectX 12 on Metal 4 (`M3` / Rung 4)** | `#9`, `TASK-403` | Fork `mesa/mesa` (`src/kosmickrisp/`) to implement `VK_EXT_dynamic_rendering_unused_attachments` and `VK_EXT_transform_feedback`, pass Khronos Vulkan CTS (`dEQP-VK.*`), submit upstream Mesa MR, and verify **HITMAN 3** via `vkd3d-proton -> KosmicKrisp -> Metal 4` with warm `ShaderVault` caching. |
| **`v0.9.0`** | **CI/Release Automation & Optional Storefront Adapters (`M4`)** | `#11`, `#12` (CI) | Upgrade GitHub Actions workflows (`.github/workflows/ci.yml`, `ci-release.yml`) to `macOS 26+` arm64 runners for green cloud verification, automated signed `.tar.zst`/`.tar.gz` Engine Bundle uploads, and optional `legendary` (Epic) / `gogdl` (GOG) CLI adapters. |
| **`v1.0.0`** | **Public FOSS General Availability** | All Rungs `0–5` | Full regression pass across Rungs 0–5 on Apple Silicon (`M1`–`M5`, `macOS 26.0+`), notarized DMG + `.pkg` (with Sparkle `appcast.xml`), complete CLI/Wiki parity, and public v1.0.0 announcement. |

---

## Release Gate Criteria (`v0.5.0` -> `v1.0.0`)

Every minor release on the path to `v1.0.0` must satisfy:
1. **Four-Tier Verification (`./scripts/verify.sh`):** JSON schema validity, entitlements linting, zero-emoji invariant, zero-warning Swift 6 strict concurrency debug/release builds, and 100% unit/integration test pass rate.
2. **Engine Compatibility Gate (`engine-recipes/run-rung0-smoke.sh`):** Zero regressions across synthetic CPU, `winhttp`, `KUSER_SHARED_DATA`, `CondJump`, `DXMT`, `DXVK+KosmicKrisp`, and `OpenGL` probes.
3. **Signed & Notarized Packaging (`scripts/package-dist.sh`):** `NotOver.app` + `.dmg` Apple Notarized & stapled, `engine-catalog.json` SHA-256 verified, and Sparkle `appcast.xml` EdDSA-verified.
4. **Documentation Parity:** Matching updates across `CHANGELOG.md`, `TASKS.md`, `documentation/CLI_REFERENCE.md`, `documentation/wiki/`, and the GitHub Wiki before tagging.

*(Explicit Permanent Non-Goals unchanged through `v1.0.0`: Windows kernel-level anti-cheat drivers and Intel `x86_64` Macs.)*
