# Software Design Description (SDD) — NotOver

- **Document Status:** `[ACTIVE]`
- **Architecture Style:** Native Darwin User-Space Execution + Swift 6 MV & Actor Topology
- **Contracts Directory:** `contracts/`

---

## Agent & Team Instructions

- Describe software structure directly from verified types in `Sources/` and scripts in `engine-recipes/`.
- Keep architectural prose under 25 words per sentence with zero banned vague terms.

---

## 1. Design Viewpoints & System Context

### 1.1 Context Diagram

```text
+-----------------------------------------------------------------------------------+
|                        NOTOVER IN-PROCESS EXECUTION TOPOLOGY                      |
+-----------------------------------------------------------------------------------+
|                                                                                   |
|  Host Orchestrator (MIT, arm64)                                                   |
|    NotOver.app (SwiftUI MV) / notover CLI ---> NotOverCore + WineProcessSupervisor|
|                                                         |                         |
|                                              posix_spawn (PGID + Clean Env)       |
|                                                         v                         |
|  External Engine Bundle (FOSS, ~/Library/Application Support/NotOver/Engines/)    |
|    wine (macho-arm64, ntdll.so, winemac.so)                                       |
|      |-- [CPU] x86_64 Game PE ---> FEX-darwin (xtajit64.dll ARM64EC JIT)          |
|      |-- [D3D10/11] -------------> DXMT (aarch64-windows -> winemetal.so -> Metal)|
|      |-- [D3D8/9] ---------------> DXVK (arm64ec) -> winevulkan -> KosmicKrisp    |
|      |-- [D3D12] ----------------> vkd3d-proton (arm64ec) -> KosmicKrisp          |
|      '-- [GDI/Cocoa/Audio/HID] --> winemac.so / winecoreaudio.so / winehid.so     |
+-----------------------------------------------------------------------------------+
```

### 1.2 Architectural Pattern & Constraints
- **Process Boundary Isolation:** MIT Swift modules never link LGPL-2.1+ C/C++ libraries statically; all Wine, FEX, DXMT, and Mesa execution crosses a controlled `posix_spawn` boundary.
- **Swift 6 Strict Concurrency:** `Package.swift` enables `swiftLanguageModes: [.v6]` across seven targets with zero third-party SwiftPM dependencies.
- **Single Kernel User-Space:** Games share the host XNU address space via APFS CoW `clonefile(2)` bottles and direct Metal framework bindings (`winemetal.so`), eliminating hypervisor VM overhead.
- **Darwin 16 KB ABI Mitigation:** `engine-recipes/patches/wine-11.23-highmem-no-4k.patch` builds Wine 11.23 with `-DWINE_HIGH_USER_SHARED_DATA` and recursive Cellar `@rpath` bundling so `arm64ec-fex` runs natively with stock macOS SIP enabled.

---

## 2. Decomposition View (Components & Ownership)

| Module / Directory | Responsibility | Key Entry Types / Files |
| :--- | :--- | :--- |
| `NotOverModels` | `Codable`, `Sendable` DTOs mirroring `contracts/*.schema.json`. | `EngineManifest`, `BottleConfig`, `GameProfile`, `LaunchPlan`, `NotOverRecipe`, `NotOverError` |
| `NotOverPE` | Zero-dependency binary parser for PE32, PE32+, ARM64EC, `.idata`, and companion DLL heuristics. | `PEBinaryInspector` |
| `NotOverCore` | Engine discovery, APFS CoW bottle cloning, graphics routing, env synthesis, registry, shader vault, recipes. | `AppPaths`, `EngineRegistryActor`, `BottleCloneService`, `GraphicsRouter`, `EnvironmentSynthesizer`, `RegistrySynthesizer`, `ShaderVaultManager`, `GameInstallerService`, `NotOverRecipeService`, `DependencyVerbInstaller`, `EngineCatalogDownloader`, `GameCatalogStore` |
| `NotOverRuntime` | PGID-isolated `posix_spawn`, non-blocking pipes, Mach footprint sampling, deterministic reaper, self-test harness. | `WineProcessSupervisor`, `LogRingBuffer`, `MachTelemetrySampler`, `CodesignVerifier`, `SelfTestHarnessRunner` |
| `NotOverBridges` | Steam VDF parsing, `DepotDownloader` invocation, `compatibilitytools.d` installer, Dock `.app` trampoline export, AF_UNIX shim. | `SteamVDFParser`, `SteamDepotInstaller`, `SteamIntegrationService`, `SteamShimBridge`, `AppTrampolineExporter` |
| `NotOverCLI` | Deterministic terminal entry point exposing all core, bottle, verb, vault, steam, and self-test operations. | `NotOverCLIEntry` |
| `NotOverApp` | `@MainActor @Observable` SwiftUI macOS interface supporting **Standard Mode** default and `Settings` (`Cmd+,`) **Advanced Mode**. | `NotOverApplication`, `RootWorkspaceView`, `NotOverSettingsView`, `GamesLibraryView`, `GameInspectorView`, `BottleSettingsSheet`, `DiagnosticsView`, `AppStore` |
| `engine-recipes/` | Reproducible build scripts and patches for `arm64ec-fex` (`Wine 11.23`, `FEX`, `DXMT v0.81`) and probes. | `build-wine-arm64ec.sh`, `build-fex-arm64ec.sh`, `build-dxmt-arm64ec.sh`, `assemble-engine-bundle.sh`, `build-probes.sh`, `run-rung0-smoke.sh` |

---

## 3. Data Design & Storage Schema

### 3.1 Entities & Storage Locations
All persistent state lives under macOS standard Application Support and Caches directories without requiring root privileges:
- **Engine Bundles:** `~/Library/Application Support/NotOver/Engines/<engine-id>/` (`manifest.json`, `template-prefix/`, `wine/`, `graphics/`).
- **Per-Game Bottles:** `~/Library/Application Support/NotOver/Bottles/<uuid>/` (`bottle.json`, `drive_c/`, `dosdevices/`, `.notover-logs/`).
- **Game Catalog:** `~/Library/Application Support/NotOver/Games/<uuid>/game.json`.
- **Shader Vault:** `~/Library/Application Support/NotOver/ShaderVault/{dxmt,kosmickrisp,dxvk,vkd3d-proton}/`.
- **Verb Cache:** `~/Library/Caches/NotOver/Verbs/`.

### 3.2 Schema Definition
JSON Schema (2020-12) files in `contracts/` lock on-disk formats:
- `contracts/engine-manifest.schema.json`: `engineId`, `translationProfile` (`arm64ec-fex` or `x86_64-rosetta-diagnostic`), `archiveSha256`, `requiredEntitlements`, component descriptors, and relative binary/graphics paths.
- `contracts/bottle-config.schema.json`: `bottleId`, `engineId`, `windowsVersion`, `syncPrimitive`, `exposeHostRootZ`, `display` (`retinaMode`, `dpi`, `virtualDesktop`), `installedVerbs`, and installer audit records.
- `contracts/game-profile.schema.json`: `gameId`, `title`, `executableRelativePath`, `peMetadata`, `graphicsRoute` (`backend`, `vulkanIcd`, `dxmtMetalFxScale`, `dllOverrides`), `steamIntegration`, `verdict`, and `latestBenchmark`.
- `contracts/notover-recipe.schema.json`: Portable `.notover` zip manifest bundling profile metadata, ordered `installerSteps`, child process watch hints, launch arguments, and optional multi-part installer payloads (`> 4 GiB` Zip64 supported).

---

## 4. Interface Design (Internal & External Contracts)

### 4.1 Internal Public API Contract
- `PEBinaryInspector.inspect(executableURL:)` parses PE headers in memory without spawning external tools.
- `GraphicsRouter.resolve(peMetadata:profileRouteOverride:)` deterministically maps `PEMetadata` to `GraphicsRoute`.
- `EnvironmentSynthesizer.buildPlan(game:bottle:engine:vaultRoot:)` yields a pure `LaunchPlan` (`environment`, `arguments`, `stagedDLLs`, `workingDirectory`) validated cleanly in unit tests.
- `GameInstallerService.orderInstallerSequence` and `discoverSiblingInstallers` sort multi-setup packs (`Base -> DLC -> Patch`) deterministically using token-subset dominance, role keywords, part numbers, and versions.
- `NotOverRecipeService.exportNotOverArchive` stages files via APFS `clonefile(2)` and uses `/usr/bin/zip -0` Zip64 store mode for payloads above 32 MB, extracting via `/usr/bin/unzip`.
- `SelfTestHarnessRunner.run(engine:probeURL:)` provisions an ephemeral APFS bottle, runs `notover_test.exe`, asserts `[PASS] notover_test`, and deletes the temporary bottle after reaping.

### 4.2 External API / Wire Protocol
- **Wine Execution:** `posix_spawn` launches `<engine>/wine/app` (`wine.app/Contents/MacOS/wine` on `arm64ec-fex` bundles) or `<engine>/wine/bin/wine` with `POSIX_SPAWN_SETPGROUP`, `WINEMSYNC=1` (or `WINEESYNC=1`), `WINEDLLPATH`, and scoped `dosdevices/` links.
- **Steam IPC Bridge:** `SteamShimBridge` listens on an `AF_UNIX` domain socket exchanging newline-delimited JSON `SteamShimRequest` / `SteamShimResponse` payloads (`Contracts` `[UNDECIDED -> D-012]` for full `lsteamclient` parity).
- **Presentation (`NotOverApp`):** `@AppStorage("notover.advancedMode")` gates technical chrome: **Standard Mode** renders only `GamesLibraryView`, `GameInspectorView` standard summary, and native `NotOverSettingsView` (`Cmd+,`); **Advanced Mode** adds `Bottles & Engines` (`InfrastructureView`) and `Console & Tools` (`DiagnosticsView` + `LiveConsoleContent`).

---

## 5. Dependency, Security & Naming Boundary

- **Filesystem Quarantine:** `BottleCloneService` omits `dosdevices/z:` by default and maps `dosdevices/g:` solely to the target game folder; `deleteBottle` canonicalizes paths with `resolvingSymlinksInPath()` and rejects escapes outside `bottlesDirURL`.
- **Hardened Runtime Entitlements:** `contracts/entitlements.RuntimeHost.plist` declares `com.apple.security.cs.allow-jit`, `com.apple.security.cs.allow-unsigned-executable-memory`, `com.apple.security.cs.disable-library-validation`, and `com.apple.security.custom-x18-abi-toggle` (used for `arm64ec` Wine threads).
- **Sign-Off Boundaries:** Every Swift change avoids `Z:\` regressions, preserves zero-emoji compliance, and updates schema fixtures alongside code changes.

---

## 6. Design Sign-Off Checklist

- [x] Swift 6 package modules decompose cleanly with acyclic dependencies (`Models` -> `PE`/`Core` -> `Runtime` -> `Bridges` -> `CLI`/`App`).
- [x] All on-disk files match `contracts/*.schema.json`.
- [x] Both `arm64ec-fex` (`wine-11.23-arm64ec-fex-r1`) and `x86_64-rosetta-diagnostic` (`wine-11.21-osx64-r1`) engine layouts share one `EngineManifest` contract.
- [x] `NotOver.app` separates **Standard Mode** user UX from **Advanced Mode** diagnostics via native `Settings` (`Cmd+,`).
