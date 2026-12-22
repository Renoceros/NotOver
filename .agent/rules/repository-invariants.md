# NotOver Repository & Architectural Invariants

All human contributors and autonomous engineering agents working inside `NotOver` must enforce the following non-negotiable invariants across every design, code change, commit, and release.

## 1. Architectural Guardrails (Anti-Bloat & FOSS Purity)

1. **Zero OS Virtualization (`[NO-VM]`):**
   - Never introduce Linux virtual machines (`libkrun`, `Hypervisor.framework`, `Virtualization.framework`, QEMU, Lima, or guest rootfs disk images) to run Windows software.
   - Never introduce guest-to-host graphics command serialization layers (`Virtio-GPU Venus`, `virglrenderer`).
   - Every Windows executable runs inside a first-class macOS Darwin `arm64` user-space process (`wine` / `ntdll.so`) calling `Metal.framework`, `CoreAudio`, `GameController.framework`, and APFS directly in-process.
2. **100% Open-Source Stack (`[FOSS-ONLY]`):**
   - Never link, bundle, download, or invoke proprietary compatibility runtimes: no CodeWeavers CrossOver binaries, no Apple `D3DMetal.framework` / Game Porting Toolkit proprietary redistributables.
   - Primary CPU translation targets **FEX-darwin** (`xtajit64.dll` / `xtajit.dll`, MIT) paired with **Wine ARM64EC / WoW64** (LGPL-2.1+). Rosetta 2 is permitted solely as an explicitly labeled, opt-in `x86_64-rosetta` A/B diagnostic baseline on macOS 27 and must never be a hard architectural dependency.
   - All graphics translation layers must be OSI-approved open-source software: **DXMT** (MIT), **KosmicKrisp / Mesa** (MIT), **vkd3d-proton** (LGPL-2.1), **DXVK** (zlib), **D9MT** (MIT/zlib), **MoltenVK** (Apache-2.0).
3. **License Boundary Separation (`[LICENSE-BOUNDARY]`):**
   - The `NotOver` host orchestrator, CLI, PE inspector, and SwiftUI application are licensed under **MIT** (`LICENSE`).
   - LGPL-2.1+ components (`Wine`, `vkd3d-proton`, `GStreamer`) reside strictly in external, dynamically invoked **Engine Bundles** (`~/Library/Application Support/NotOver/Engines/<engine-id>/`) described by `contracts/engine-manifest.schema.json`. Never statically link LGPL/GPL C code into `NotOver` Swift targets.
4. **Zero Background Bloat (`[ZERO-DAEMON]`):**
   - `NotOver` runs zero persistent launch agents (`LaunchAgents` / `LaunchDaemons`) and zero background telemetry or updater daemons.
   - Closing a game deterministically reaps its `wineserver` and child process group (`PGID`) within a bounded timeout (`<= 5.0s`), leaving zero orphan Windows processes.
5. **Zero-Copy Prefix Provisioning (`[APFS-COW]`):**
   - Bottle creation from an initialized Engine Golden Template must use APFS copy-on-write (`clonefile(2)` / `FileManager.copyItem` on APFS volumes) rather than byte-by-byte recursive copying.

## 2. Typography & Documentation Invariants

1. **Strict Zero-Emoji Policy:**
   - Never emit Unicode emoji characters in Swift source files, UI strings, CLI output, Markdown documentation, JSON schemas, commit messages, branch names, or pull requests.
   - Use structured ASCII status markers (`[PASS]`, `[FAIL]`, `[GATE]`, `[P0]`, `[ACTIVE]`, `[BLOCKED]`) and SF Symbols exclusively via typed Swift string constants inside native SwiftUI views where system iconography is required.
2. **Contract-First Modifications:**
   - Any change to Engine Bundle layout, Bottle metadata, or Game Profile persistence must update the corresponding JSON Schema under `contracts/` and its `NotOverModels` unit fixtures in the same atomic pull request.
3. **Spec Hierarchy Synchronization:**
   - Architectural shifts must update [documentation/02_SDD.md](../../documentation/02_SDD.md) and record an entry in [documentation/08_DECISION_LOG.md](../../documentation/08_DECISION_LOG.md) before implementation begins.

## 3. Code & Verification Gates

1. **Swift 6 Strict Concurrency:**
   - All Swift targets compile with Swift 6 language mode (`swiftLanguageModes: [.v6]`) without `@unchecked Sendable` unless accompanied by an inline safety proof comment explaining lock or Mach-port ownership.
2. **SwiftPM Source of Truth:**
   - `Package.swift` is the single source of project structure. All core logic lives in testable library modules (`NotOverModels`, `NotOverPE`, `NotOverCore`, `NotOverRuntime`, `NotOverBridges`) shared identically between `notover` (CLI) and `NotOverApp` (SwiftUI).
3. **Four-Tier Verification Gate:**
   - No commit lands on `main` without passing:
     1. Schema & Contract Validation
     2. Static Analysis & Formatting (`swift-format` / SwiftLint)
     3. Deterministic Unit & Integration Tests (`swift test --parallel`)
     4. Release Binary Compilation (`swift build -c release`) + Target Ladder Rung Smoke Check
