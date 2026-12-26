# Test Documentation Specification — NotOver

- **Document Status:** `[ACTIVE]`
- **Verification Entry Point:** `scripts/verify.sh`
- **Smoke Runner:** `engine-recipes/run-rung0-smoke.sh`

---

## Agent & Team Instructions

- Link every test case (`TC-XXX`) directly to `REQ-XXX` IDs from [documentation/01_SRS.md](./01_SRS.md).
- Keep setup steps deterministic and under 20 words per sentence.
- Record exact observed command results and timestamps in Section 3.

---

## 1. Master Test Plan

### 1.1 Test Scope & Levels
1. **Static & Schema Gate (Gate 1):** Validate `contracts/*.schema.json` JSON syntax, lint `contracts/entitlements.RuntimeHost.plist`, and enforce zero-emoji invariance across tracked and untracked text files.
2. **Swift 6 Strict Build & Unit Suite (Gates 2–4):** Compile debug and release targets under Swift 6 (`swift test --parallel`) covering `NotOverModelsTests` (3 tests), `NotOverPETests` (11 tests), `NotOverCoreTests` (16 tests), `NotOverRuntimeTests` (8 tests), and `NotOverBridgesTests` (4 tests) (`42` total `@Test` cases).
3. **Synthetic Engine Smoke Suite (Rung 0):** Execute copyright-free `llvm-mingw` probes (`pe_exit64.exe`, `d3d9_smoke.exe`, `opengl_smoke.exe`, `d3d11_smoke.exe`, `mfplat_gc_smoke.exe`, `notover_test.exe`, plus baseline `pe_exit32.exe` / `d3d9_smoke32.exe` / `wow64_seh_smoke32.exe`) against installed Engine Bundles.
4. **End-to-End Orchestrator Self-Test:** Execute `notover doctor --self-test` running `notover_test.exe` inside a disposable APFS cloned bottle (`NotOver_SELFTEST`).
5. **Commercial Compatibility Smoke Runs (Rungs 1–3):** Launch licensed titles (`Papers, Please`, `Overcooked! 2`, `Factorio - Space Age`) to verify live rendering, input, unified memory RSS, and process reaping.

### 1.2 Entry & Exit Criteria
- **PR Merge Entry:** All four gates in `scripts/verify.sh` pass cleanly (`0` compiler warnings under Swift 6 strict concurrency, `42/42` unit tests passing).
- **Engine Bundle Acceptance:** `notover doctor --self-test` returns exit `0` with `[PASS] notover_test`, `cleanReap=true`, and `0` stray `wine` or `wineserver` processes after exit.

---

## 2. Test Case Specifications (`TC-XXX`)

| TC ID | Linked REQ(s) | Automated / Manual | Deterministic Execution & Expected Result |
| :--- | :--- | :--- | :--- |
| `TC-001` | `REQ-001`, `REQ-002` | Automated (`NotOverPETests`) | Parse synthetic and companion DLL fixtures -> verify machine arch (`x86_64`, `i386`, `arm64ec`), `GraphicsAPI`, and anti-cheat tags match expected DTOs. |
| `TC-002` | `REQ-003`, `REQ-004` | Automated (`NotOverCoreTests`) | Load valid and malformed `manifest.json` fixtures -> verify strict validation, entitlement checks, and `arm64ec-fex` ranking priority over `x86_64-rosetta-diagnostic`. |
| `TC-003` | `REQ-005`, `REQ-006`, `REQ-007` | Automated (`NotOverCoreTests`) | Clone Golden Template into test bottle -> verify `drive_c` exists, `dosdevices/z:` is absent, `g:` points to game dir, and path-traversal deletes throw `NotOverError`. |
| `TC-004` | `REQ-008`, `REQ-009`, `REQ-014` | Automated (`NotOverCoreTests`) | Synthesize launch plan for DXMT D3D11, DXVK D3D9, and Zink OpenGL routes -> verify `WINEDLLOVERRIDES`, clean `VK_ICD_FILENAMES` on DXMT, `HOME`/`TMPDIR`, and `ShaderVault` env vars. |
| `TC-005` | `REQ-010`, `REQ-011` | Automated (`NotOverRuntimeTests`) | Execute short child processes and PGID cleanup tests -> assert `LogRingBuffer` bounds, `MachTelemetrySampler` non-error behavior, and PGID reaper behavior. |
| `TC-006` | `REQ-012`, `REQ-013` | Automated (`NotOverCoreTests`) | Inspect `.notover` archive creation (including multi-setup `installerSteps` and `.bin` companion collection), `orderInstallerSequence`, and installer executable diffing. |
| `TC-007` | `REQ-015`, `NFR-004` | Automated (`build-probes.sh` + CLI) | Run `./engine-recipes/build-probes.sh && swift run notover doctor --self-test` -> verify `notover_test.exe` size `< 32768` bytes, `[PASS] notover_test`, `fl=0xb100`, `z_present=0`, `cleanReap=true`. |
| `TC-008` | `REQ-016`, `REQ-017` | Automated Build + Manual UI Check | Run `./scripts/bundle-app.sh` and launch `NotOver.app` -> verify Standard Mode hides `Bottles & Engines` and `Console & Tools`, and `Settings` (`Cmd+,`) `Advanced Mode` restores them. |
| `TC-009` | `REQ-018` | Automated (`NotOverBridgesTests`) | Parse Valve VDF / ACF fixtures -> verify nested key extraction and Steam compatibility tool manifest generation. |

---

## 3. Test Execution Log & Summary Report

| Run Date (UTC/WIB) | Engine / Target | Suite Executed | Outcome | Measured Evidence |
| :--- | :--- | :--- | :--- | :--- |
| `2026-11-30` | `wine-11.21-osx64-r1` | Rung 0 + Rung 1 (`Papers, Please`) | `[PASS]` | `PapersPlease.exe` DXMT D3D11 (`APPLE M5`, `466.4 MB` peak RSS, `cleanReap=true`). |
| `2026-12-20` | `wine-11.21-osx64-r1` | Rung 3 (`Overcooked! 2` `crossplay_branch`) | `[PASS]` | DXMT 1-hop (`58.8 FPS`, `5.25 ms` GPU, `2054.8 MB` peak RSS, `cleanShutdownVerified=true`). |
| `2026-12-23` | `wine-11.23-arm64ec-fex-r1` | Rung 0 ARM64EC + 64-bit Commercial Smoke | `[PASS]` | `pe_exit64.exe` `88 ms`; `d3d9_smoke.exe` `1785 ms`; `opengl_smoke.exe` `1684 ms`; `d3d11_smoke.exe` `1174 ms`; `mfplat_gc_smoke.exe` `465 ms`; `Papers, Please` and `Factorio - Space Age` (`3024x1964` Retina) rendered cleanly via `xtajit64.dll` + native `arm64` `winemetal.so`. |
| `2026-12-23` | `PR #18` (`main` `491346d`) | `scripts/verify.sh` + `notover doctor --self-test` | `[PASS]` | All 4 `verify.sh` gates green (`41/41` Swift tests); `notover_test.exe` (`14848` bytes) passed `run-rung0-smoke.sh` (`1472 ms`) and `notover doctor --self-test` (`28169 ms`, `frames=10`, `adapter="Apple M5"`, `vendor=0x106b`, `fl=0xb100`, `c_ok=1`, `e_present=0`, `z_present=0`, `steam_signals=1,1,1,1`, `cleanReap=true`). |
| `2026-12-23` | `PR #19` (`main` `57a7fe3`) | `scripts/verify.sh` + `./scripts/bundle-app.sh` | `[PASS]` | All 4 `verify.sh` gates green after HIG & `Advanced Mode` UI changes; `build/NotOver.app` packaged (`17820 KB`). |
| `2026-12-23` | `TASK-605` (`#21`, `0.3.0-m1 (4)`) | `scripts/verify.sh` + 5.5 GB multi-setup `.notover` export | `[PASS]` | All 4 `verify.sh` gates green (`42/42` Swift tests); `notover export-recipe --auto-sequence --include-installer --prefer-innoextract` exported `5.5G` Zip64 `factorio-spaceage.notover` (`Base -> Space Age` + `-1.bin`/`-2.bin`) passing `unzip -Z1` with zero warnings. |
| `2026-12-26` | `TASK-610` (`wine-11.23-arm64ec-fex-r1` `98ec40f0`) | Rung 0 + `kuser_shared_data_smoke.exe` + `notover doctor --self-test` + `GenshinImpact.exe` | `[PASS]` | `kuser_shared_data_smoke.exe` passed (`55 ms`, `nt_major=10`, `build=19045`, `0` VEH leaks); `d3d9_smoke.exe` (`2367 ms`), `opengl_smoke.exe` (`1615 ms`), `d3d11_smoke.exe` (`1332 ms`), `notover_test.exe` (`661 ms`); `doctor --self-test` passed (`cleanReap=true`); `GenshinImpact.exe` reached `D3D_FEATURE_LEVEL_11_1`, `Home LoadScene`, and `FirstChangeToHomeCallback` under `dxmt_d3d11` (`cleanReap=true`). |
| `2026-12-26` | `TASK-612` (`wine-11.23-arm64ec-fex-r1` `47536689`) | Rung 0 (`suspend_spinloop_smoke.exe`) + `scripts/verify.sh` + `GenshinImpact.exe` (`55s`) | `[PASS]` | `suspend_spinloop_smoke.exe` passed `10x` `SuspendThread` + `GetThreadContext` over tight backward `CondJump`; `GenshinImpact.exe` cleared the warning-screen spin deadlock, completed HoYoPass auto-login (`retcode: 0`), and reached `LoginMainPageContext OnSDKLoginCB` (`cleanReap=true`). |
| `2026-12-26` | `TASK-613` (`wine-11.23-arm64ec-fex-r1` + `wine-11.21-osx64-r1`) | Rung 0 (`winhttp_cancel_smoke.exe`) + `scripts/verify.sh` | `[PASS]` | `winhttp_cancel_smoke.exe` (`20x` async `WinHttpReadData` + `WinHttpCloseHandle` + `VirtualFree` abort race cycles) passed cleanly in `1073 ms` (`wine-11.23-arm64ec-fex-r1`) and `1193 ms` (`wine-11.21-osx64-r1`); `scripts/verify.sh` passed all 4 gates (`43/43` Swift tests, `0` warnings). |
| `2026-12-27` | `TASK-614` (`NotOver.app` `0.5.0-rc1`) | `scripts/verify.sh` + `bundle-app.sh` + `package-dist.sh` | `[PASS]` | All 4 `verify.sh` gates green (`0` warnings, `43/43` Swift tests); `NotOver.app` embeds `@rpath/Sparkle.framework` (`2.11.1`) with `SUFeedURL` + `SUPublicEDKey` validated by `plutil -lint` and `codesign --verify --deep --strict`; `package-dist.sh` generates `.dmg`, `.pkg`, and `engine-catalog.json` cleanly (live notarization awaits `notarytool` Keychain profile, Keychain `sign_update` GUI grant awaits interactive click). |

---

## 4. Defect Report Template

When any test fails or regresses, open a GitHub issue containing:
1. **Commit SHA & Engine ID:** Exact `git rev-parse HEAD` and `engineId` (`wine-11.23-arm64ec-fex-r1` or `wine-11.21-osx64-r1`).
2. **Reproduction Command:** Exact CLI command (`notover run ...` or `swift test --filter ...`).
3. **Observed vs. Expected Exit / Telemetry:** Exit code, `cleanReap` status, and tail of `.notover-logs/` or DXMT/FEX stderr.
4. **Classification:** `PE Routing`, `FEX JIT`, `DXMT / KosmicKrisp Graphics`, `Supervisor / Reaper`, or `SwiftUI Presentation`.
