# Roadmap (`v0.5.0` -> `v1.0.0`)

`NotOver` is currently at **`v0.5.0`**. Core engine execution (`wine-11.23-arm64ec-fex-r1`), 1-hop `DXMT` Metal 4 graphics, APFS `clonefile(2)` bottles, Sparkle 2 updates, Apple Notarization, and agent-ready logs/JSON contracts are shipped. Remaining work moves cleanly across four milestones to **`v1.0.0`**.

---

## Shipped in `v0.5.0`

- Native `arm64` Mach-O Wine `11.23` + `FEX-darwin` + native `arm64` `DXMT v0.81` + `KosmicKrisp` Vulkan 1.4 (`#1`–`#3` closed).
- `highmem` `KUSER_SHARED_DATA` fault redirection, `CondJump` cooperative suspend check, and `winhttp` async close UAF fix (`TASK-610`–`TASK-613`).
- Apple Notarized & stapled `NotOver.dmg` + Sparkle 2 (`2.11.1`) EdDSA-signed `appcast.xml` + Developer ID signed Engine Bundle (`engine-catalog.json`).
- Multi-setup `.notover` bundling (`#21`), `.app` shortcut export & removal (`/Applications/Games` / `~/Applications/Games`), PE `.rsrc` & square folder icon discovery, Regular/Advanced UI, and CLI/Wiki docs (`TASK-615`).

---

## Planned Milestones to `v1.0.0`

| Target | Focus | GitHub Issues | Key Deliverables |
| :--- | :--- | :--- | :--- |
| **`v0.6.0`** | **Native Steam Play (Rung 5)** | `#5`, `#6`, `#7`, `#8` | Automate interim `steamwebhelper` `--in-process-gpu` + Retina scaling (`#5`, `#6`), then implement full `lsteamclient` IPC (`Cloud`, `Friends`, `Achievements`) in `NotOverSteamShim` for 1-click Play from native macOS `Steam.app` (`#7`, `#8`). |
| **`v0.7.0`** | **Catalogue, Agent Telemetry & WoW64** | `#4`, `#10` | Add automated `steadyStateFps` parsing from Metal HUD logs into `BenchmarkRecord`, validate `shapez.io`, `Bloons TD 6`, `Oxygen Not Included`, `House Flipper`, `mfplat` cutscenes, and 4-player rumble (`#10`), and address 32-bit `i386` WoW64 SIP constraints (`#4`). |
| **`v0.8.0`** | **DirectX 12 on Metal 4 (Rung 4)** | `#9` | Fork Mesa `KosmicKrisp` to add `VK_EXT_dynamic_rendering_unused_attachments` and `VK_EXT_transform_feedback`, pass Khronos Vulkan CTS, upstream via Mesa MR, and verify **HITMAN 3** on `vkd3d-proton`. |
| **`v0.9.0` -> `v1.0.0`** | **CI Automation & Public GA** | `#11`, `#12` (CI) | Move `.github/workflows/` from `macos-15` to `macOS 26+` arm64 runners for hands-free CI builds/notarization, optional Epic/GOG adapters, and complete Rung `0–5` GA sign-off. |

---

## Full Engineering Plans

- [Strategic Multi-Cycle Roadmap (`roadmap_v1.0.0.md`)](../../roadmap_v1.0.0.md)
- [Post-`v0.5.0` Engineering Plan & Issue Map (`plan_post_rung3.md`)](../../plan_post_rung3.md)
- [Master Task Backlog (`TASKS.md`)](../../TASKS.md)
