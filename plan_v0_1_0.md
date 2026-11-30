# Tactical Implementation Plan — `v0.1.0` (Cycle 0 + Cycle 1: `Papers, Please` MMMVP)

- **Scope:** Execute **Cycle 0 (`Rung 0` Engine Proof-of-Life)** and **Cycle 1 (`Rung 1` MMMVP: `Papers, Please`, AppID `239030`)** end-to-end on macOS 27.0.1 / Apple M5 (replaces retired `PICO PARK: Classic Edition`).
- **Primary Success Metric:** Launch `PapersPlease.exe` (Steam AppID `239030`, 64-bit `x86_64` Unity IL2CPP DirectX 11) from both `notover` CLI and `NotOver.app` via 1-hop `DXMT -> Metal 4`, resolving `G:\PapersPlease_Data` cleanly with `0` orphan processes after exit.

---

## 1. Planned File Manifest (`Cycle 0` -> `Cycle 1`)

### Engine & Verification Tooling (`Cycle 0`)
- `scripts/verify.sh` — Runs Gates 1–4 locally (JSON schema lint, plist lint, zero-emoji check, `swift build`, `swift test`, release build).
- `engine-recipes/bootstrap-toolchains.sh` — Installs/verifies Homebrew Meson/CMake/LLVM dependencies and pinned `llvm-mingw` (`arm64ec-w64-mingw32`, `i686-w64-mingw32`, `x86_64-w64-mingw32`).
- `engine-recipes/build-kosmickrisp.sh` — Compiles Mesa `kosmickrisp` (`libvulkan_kosmickrisp.dylib` + relocatable ICD JSON) targeting macOS 27 Metal 4.
- `engine-recipes/assemble-engine-bundle.sh` — Packages `Wine ARM64EC + FEX-darwin + KosmicKrisp + DXVK + DXMT`, applies `contracts/entitlements.RuntimeHost.plist` via `codesign`, initializes the Golden Template Prefix (`Z:\` stripped), and emits `manifest.json`.
- `engine-recipes/probes/` — Tiny C sources (`pe_exit.c`, `d3d9_smoke.c`) cross-compiled with `llvm-mingw` for deterministic CI/CLI smoke gates.

### Swift 6 Host Codebase (`Cycle 1`)
- `Package.swift` — Swift 6.2+ manifest defining `NotOverModels`, `NotOverPE`, `NotOverCore`, `NotOverRuntime`, `NotOverCLI`, `NotOverApp`, and test targets.
- `Sources/NotOverModels/`
  - `EngineManifest.swift`, `BottleConfig.swift`, `GameProfile.swift`, `PEMetadata.swift`, `LaunchPlan.swift`, `NotOverError.swift`
- `Sources/NotOverPE/`
  - `PEBinaryInspector.swift` (DOS/COFF/OptionalHeader parser, RVA-to-offset mapper, `.idata` & delay-import scanner, runtime tag classifier)
- `Sources/NotOverCore/`
  - `AppPaths.swift` (`~/Library/Application Support/NotOver` layout)
  - `EngineRegistryActor.swift` (manifest validation, SHA-256 check, Golden Prefix readiness)
  - `BottleCloneService.swift` (Darwin `clonefile(2)` wrapper, scoped `dosdevices/` builder, traversal guards)
  - `GraphicsRouter.swift` (deterministic PE -> `DXMT` / `DXVK+KosmicKrisp` / `vkd3d-proton+KosmicKrisp` resolver)
  - `EnvironmentSynthesizer.swift` (pure builder producing sanitized `LaunchPlan` env map + `steam_appid.txt` writer)
- `Sources/NotOverRuntime/`
  - `CodesignVerifier.swift` (checks `allow-jit` & `allow-unsigned-executable-memory` before spawn)
  - `LogRingBuffer.swift` (bounded `Sendable` structured log stream)
  - `MachTelemetrySampler.swift` (`proc_pid_rusage` `ri_phys_footprint` & CPU sampler)
  - `WineProcessSupervisor.swift` (`posix_spawn` PGID launcher, live log pipe reader, `wineserver -k` + PGID reaper)
- `Sources/NotOverCLI/`
  - `NotOverCLI.swift` (`doctor`, `inspect`, `engine list`, `bottle create`, `game add`, `run`, `reap`)
- `Sources/NotOverApp/`
  - `NotOverApp.swift`, `AppStore.swift` (`@MainActor @Observable`), `LibraryView.swift`, `GameDetailView.swift`, `AddGameSheet.swift`, `LiveConsoleDrawer.swift`
- `Tests/`
  - `NotOverModelsTests/` (JSON Schema contract round-trip fixture tests)
  - `NotOverPETests/` (synthetic PE32, PE32+, ARM64EC, malformed/truncated binary fuzz tests)
  - `NotOverCoreTests/` (`clonefile(2)` APFS speed & CoW test, `Z:\` exclusion test, `GraphicsRouter` decision table tests)
  - `NotOverRuntimeTests/` (PGID process-tree spawn & deterministic reaper timeout tests)

---

## 2. Chronological Execution Phases

### Phase 0.1 — Toolchain Audit & Synthetic Probe Compilation
1. Verify `cmake`, `meson`, `ninja`, `llvm`, and fetch pinned `llvm-mingw` into `.toolchains/` (gitignored).
2. Compile `pe_exit64.exe` (`x86_64`), `pe_exit32.exe` (`i386`), and `d3d9_smoke.exe` (`x86_64` calling `Direct3DCreate9` -> clear backbuffer -> present 30 frames -> exit `0`).

### Phase 0.2 — Assemble & Seal FOSS Engine Bundle (`Rung 0` Gate)
1. Build Mesa `KosmicKrisp` (`libvulkan_kosmickrisp.dylib` + relative `kosmickrisp_mesa_icd.aarch64.json`).
2. Assemble `Wine 11 ARM64EC` + `FEX-darwin` (`xtajit64.dll` / `xtajit.dll`) + `DXVK (arm64ec)` + `DXMT (arm64ec)` into `~/Library/Application Support/NotOver/Engines/<engine-id>/`.
3. Sign Mach-O binaries with `contracts/entitlements.RuntimeHost.plist`, initialize `template-prefix/`, strip `dosdevices/z:`, and validate `manifest.json` against `contracts/engine-manifest.schema.json`.
4. **Gate Check:** Run `pe_exit64.exe` and `d3d9_smoke.exe` directly via shell env vars; confirm Metal 4 frame presentation and `0` orphan processes.

### Phase 1.1 — Models, Contracts & `NotOverPE` Parser (Test-First)
1. Scaffold `Package.swift` and implement `NotOverModels` + `NotOverPE`.
2. Write unit tests validating synthetic PE32/PE32+/ARM64EC binaries and real `pico_park.exe` metadata extraction (`x86_64`, `d3d9.dll`, `steam_api*.dll`, `xinput`).

### Phase 1.2 — `NotOverCore` (`clonefile(2)` Bottles + `GraphicsRouter`)
1. Implement `EngineRegistryActor`, `BottleCloneService` (`clonefile`), `GraphicsRouter`, and `EnvironmentSynthesizer`.
2. Verify in `NotOverCoreTests` that cloning a Golden Template Prefix completes in `< 50 ms`, strips `Z:\`, maps `G:\` to the game directory, and synthesizes `WINEDLLOVERRIDES="d3d9=n,b"` + `VK_ICD_FILENAMES=<kosmickrisp>`.

### Phase 1.3 — `NotOverRuntime` & Headless `notover` CLI (`Rung 1` Hardware Gate)
1. Implement `WineProcessSupervisor`, `CodesignVerifier`, `MachTelemetrySampler`, and `notover` CLI subcommands.
2. Acquire/locate `PICO PARK: Classic Edition` (`pico_park.exe`, AppID `461040`, e.g., via Steam depot / local install), register it via `notover game add`, and execute `notover run pico-park --benchmark`.
3. **Hardware Gate (`Rung 1`):** Verify `<= 2.0 s` cold launch, `60 FPS` (with `MTL_HUD_ENABLED=1`), `<= 350 MB` RSS, controller + audio parity, and clean `wineserver` teardown.

### Phase 1.4 — Native SwiftUI `NotOver.app` Binding & `v0.1.0` Release
1. Bind `AppStore` (`@MainActor @Observable`) to `NotOverCore` and `NotOverRuntime` inside `NotOverApp`.
2. Package `NotOver.app` bundle via `scripts/bundle-app.sh`, run full 4-Tier Verification Gate (`scripts/verify.sh`), update `CHANGELOG.md`, and tag `v0.1.0`.

---

## 3. Quality Gates & Exact Verification Commands

```bash
# Gate 1: Contracts, Plist & Zero-Emoji Invariant
./scripts/verify.sh --contracts-only

# Gate 2 & 3: Swift 6 Strict Concurrency Build + Deterministic Unit Suite
swift build -Xswiftc -warnings-as-errors
swift test --parallel

# Gate 4: CLI Doctor & Rung 0 Synthetic Probes
swift run notover doctor
swift run notover smoke-test --rung 0

# Gate 5: Rung 1 MMMVP Empirical Validation (Pico Park Classic)
swift run notover inspect "/path/to/PICO PARK Classic Edition/pico_park.exe"
swift run notover run pico-park-classic --metal-hud --record-benchmark
```

---

## 4. Risk Register & Fallback Mitigations for `v0.1.0`

| Risk Mode | Immediate Diagnostic & Fallback Strategy |
| :--- | :--- |
| **`pico_park.exe` calls `SteamAPI_RestartAppIfNecessary(461040)` and exits** | Stage 1 writes `steam_appid.txt` (`461040`) + `SteamAppId=461040`. If `steam_api64.dll` still requires active IPC before Cycle 5's full `NotOverSteamShim`, inject an open-source clean-room local loopback `steam_api` shim for offline single-machine play while keeping native `Steam.app` open. |
| **Shader or swapchain quirk in `DXVK (d3d9) -> KosmicKrisp` on macOS 27** | Switch `graphicsRoute.backend` in 1 flag (`--backend d9mt_d3d9` or `--backend wined3d_vulkan` or `--icd moltenvk_fallback`) to isolate `DXVK` vs `KosmicKrisp` immediately without code changes. |
| **Upstream `FEX-darwin` signal/alignment edge case on a specific M5 instruction path** | Register a secondary `x86_64-rosetta-diagnostic` FOSS Wine engine on macOS 27 to perform instant A/B fault isolation, then upstream/patch the minimal Darwin fix in `engine-recipes/patches/fex-darwin/`. |
