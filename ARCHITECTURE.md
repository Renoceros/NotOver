# NotOver — Master Architecture & Visual System Blueprint

**NotOver** is a lean, zero-VM, 100% open-source macOS 27 (`arm64`) game compatibility orchestrator and native SwiftUI + CLI environment engineered to run Windows games directly in Darwin user-space on Apple Silicon (M1–M5).

This document serves as the central architectural index and visual map of the repository.

---

## 1. Specification & Contract Map

| Artifact | Role |
| :--- | :--- |
| [documentation/01_SRS.md](./documentation/01_SRS.md) | **Requirements Specification (SRS):** Functional (`REQ-001`–`REQ-018`), interface, and NFR budgets for `NotOver` across macOS 27+ Apple Silicon hosts. |
| [documentation/02_SDD.md](./documentation/02_SDD.md) | **Design Description (SDD):** In-process Darwin user-space execution, `FEX-darwin` ARM64EC JIT, `DXMT` / `KosmicKrisp`, APFS `clonefile(2)` bottles, Shader Vault, and Swift 6 actor topology. |
| [documentation/08_DECISION_LOG.md](./documentation/08_DECISION_LOG.md) | **Decision Log (`D-XXX`):** Immutable architecture decisions (`D-001`–`D-009`, formerly `ADR-001`–`ADR-007`) and open blockers (`D-010`–`D-012`). |
| [documentation/ENGINE_BUILD_SPEC.md](./documentation/ENGINE_BUILD_SPEC.md) | **Engine SBOM & Build Recipes:** Reproducible compilation flags (`llvm-mingw`, `meson`, `cmake`) and Mach-O Hardened Runtime JIT signing (`codesign`) for every FOSS runtime component. |
| [documentation/GIT_AND_SDLC.md](./documentation/GIT_AND_SDLC.md) | **Governance & SDLC Spec:** Trunk-based branching, Conventional Commits dictionary, Dual-Axis SemVer, 5-layer Quality Gates, and the 6-Stage Closed-Loop SDLC. |
| [contracts/engine-manifest.schema.json](./contracts/engine-manifest.schema.json) | **Schema Contract:** Versioned, SHA-256 checksummed FOSS Engine Bundle boundary (isolating LGPL-2.1+ binaries cleanly from MIT host Swift code). |
| [contracts/bottle-config.schema.json](./contracts/bottle-config.schema.json) | **Schema Contract:** APFS Copy-on-Write (`clonefile(2)`) prefix configuration and scoped drive-letter sandboxing. |
| [contracts/game-profile.schema.json](./contracts/game-profile.schema.json) | **Schema Contract:** Static PE binary telemetry, graphics routing state, Steamworks shim mode, and empirical FPS/RSS/launch benchmarks. |
| [contracts/entitlements.RuntimeHost.plist](./contracts/entitlements.RuntimeHost.plist) | **Mach-O Entitlements:** `allow-jit`, `allow-unsigned-executable-memory`, and `disable-library-validation` required on macOS 27 with SIP active. |
| [roadmap_v1.0.0.md](./roadmap_v1.0.0.md) | **Tier 3 Strategic Roadmap:** Release milestones `v0.0.1` through `v1.0.0` aligned to Rungs 0–5. |
| [plan_v0_1_0.md](./plan_v0_1_0.md) | **Tier 4 Tactical Plan:** Atomic execution blueprint for Cycle 0 + Cycle 1 (**MMMVP: Papers, Please**). |
| [TASKS.md](./TASKS.md) | **Master SDLC Backlog:** Dependency-linked, ID-tracked engineering tasks (`TASK-001` through `TASK-510`) across all cycles. |

---

## 2. Why NotOver Leapfrogs Existing Stacks (Zero-VM Architecture)

Existing solutions either wrap open-source code inside commercial lock-in (**CrossOver**), rely on deprecated x86_64 Rosetta 2 + proprietary `D3DMetal` (**Whisky**), or boot an entire 21 GB ARM64 Linux virtual machine (`libkrun`) and serialize every draw call across a hypervisor boundary (**SteaMac / `fxgl/steamac`**).

`NotOver` eliminates virtual machines, guest kernels, Virtio-GPU serialization, and proprietary binaries completely:

![Stack Comparison](./docs/resources/01-stack-comparison.svg)

| Metric | `fxgl/steamac` (Linux VM) | Legacy Rosetta Wrappers | **NotOver (Zero-VM ARM64EC)** |
| :--- | :--- | :--- | :--- |
| **Guest OS Kernel** | Full ARM64 SteamOS Linux VM (`libkrun`) | None, but full-process Rosetta 2 | **None (Single Native Darwin `arm64` Process)** |
| **Base Disk Footprint** | `~20,000 - 21,000 MB` sparse VM image | `~1,000 MB` per duplicated bottle | **`~450 MB` shared Engine + `~0 MB` per bottle (`clonefile(2)`)** |
| **Graphics Marshaling** | `Game -> DXVK/vkd3d -> Venus IPC -> Host Vulkan -> Metal` | `Game -> x86 Wine -> Closed D3DMetal -> Rosetta -> Metal` | **1-Hop (`DXMT -> Metal 4`) or Native In-Process `ARM64EC -> KosmicKrisp -> Metal 4`** |
| **macOS 28+ Survival** | Survives, at heavy VM RAM/disk cost | Breaks when general Rosetta 2 sunsets | **Native `arm64` + `FEX-darwin` (Zero Rosetta Dependency)** |
| **FOSS Purity** | Open-source host, heavy SteamOS image | Proprietary `D3DMetal` + Rosetta 2 | **100% OSI-Approved Open-Source End-to-End** |

---

## 3. End-to-End CPU & Graphics Translation Topology

Inside `NotOver`, `NotOverPE` statically inspects the target Windows `.exe` *before* execution (`< 2 ms`) and routes it through the lowest-overhead open-source path available on macOS 27 / Metal 4:

![End-to-End Translation Routing](./docs/resources/02-translation-routing.svg)

### Core In-Process Translation Rules
1. **CPU (`FEX-darwin` + `ARM64EC`):** Unmodified `x86_64` (`xtajit64.dll`) and `i386` (`xtajit.dll` with `-Wl,-pagezero_size,0x4000` low-4GB reservation) game instructions are JIT-translated in-process with 16KB Darwin page alignment mitigation. All Wine system libraries and `arm64ec` graphics DLLs run as **native Apple M5 ARM64 machine code**.
2. **D3D10 / D3D11 (`DXMT` — 1 Hop):** `d3d11.dll` (`arm64ec`) compiles DXBC -> Metal IR (`airconv`) and submits directly to `Metal.framework` (`winemetal.so`) with optional `MetalFX` upscaling—bypassing Vulkan completely.
3. **D3D8 / D3D9 (`DXVK` or `D9MT`):** `d3d9.dll` (`arm64ec`) translates D3D9 to Vulkan (`winevulkan.so` -> Mesa `KosmicKrisp` Vulkan 1.4 -> Metal 4) or 1-hop Metal (`D9MT`). Used by **MMMVP: PICO PARK: Classic Edition**.
4. **D3D12 (`vkd3d-proton` + `KosmicKrisp`):** `d3d12.dll` (`arm64ec`) maps explicit D3D12 descriptor heaps and async compute onto Mesa `KosmicKrisp` (Vulkan 1.4 conformant on Metal 4 argument buffers and residency sets). Used by **Rung 4: HITMAN 3**.
5. **Vulkan & OpenGL (`winevulkan` / `Zink` + `KosmicKrisp`):** Native Vulkan 1.4 passthrough and OpenGL 4.6-on-Vulkan without touching Apple's deprecated OpenGL 4.1 driver.

---

## 4. Swift 6 Host Application & CLI Architecture

`NotOver` is structured as a merge-conflict-free Swift 6 Package (`Package.swift`) with strict actor isolation (`-strict-concurrency=complete`). Both `NotOverApp` (native SwiftUI MV interface) and `notover` (deterministic headless CLI) consume the exact same core targets:

![Swift 6 Module Topology](./docs/resources/03-swift-module-topology.svg)

---

## 5. Deterministic Launch Lifecycle & Process Supervision

Every game launch follows an auditable, bounded state machine with automatic APFS Copy-on-Write provisioning, Shader Vault binding, Mach `rusage_info_v6` memory telemetry, and deterministic `wineserver` / `PGID` teardown:

![Launch Sequence](./docs/resources/04-launch-sequence.svg)

---

## 6. On-Disk Runtime & Repository Layout

### 6.1 Source Repository Layout (`~/Projects/NotOver`)
```text
NotOver/
├── .agent/rules/                  # Workspace invariants ([NO-VM], [FOSS-ONLY], [ZERO-EMOJI])
├── .github/                       # CI Gate 1-4 workflows, PR contract, & issue forms
├── contracts/                     # JSON Schema (2020-12) contracts & Mach-O JIT entitlements
├── docs/
│   ├── diagrams/                  # Reproducible Mermaid (.mmd) diagram sources
│   └── resources/                 # Rendered standalone vector SVGs
├── documentation/                 # 01_SRS.md..08_DECISION_LOG.md, ENGINE_BUILD_SPEC.md, GIT_AND_SDLC.md
├── engine-recipes/                # (Cycle 0+) Reproducible Wine/FEX/DXMT/KosmicKrisp build scripts
├── Sources/                       # (Cycle 1+) Swift 6 modules: Models, PE, Core, Runtime, Bridges, CLI, App
├── Tests/                         # (Cycle 1+) Deterministic unit, schema, & synthetic PE test suites
├── ARCHITECTURE.md                # This visual master blueprint
├── CHANGELOG.md                   # Semantic version ledger
├── CONTRIBUTING.md                # Clean-room FOSS contribution & licensing rules
├── LICENSE                        # MIT License (host orchestrator)
├── README.md                      # Repository overview & quickstart
├── roadmap_v1.0.0.md              # Multi-cycle strategic release roadmap
├── plan_v0_1_0.md                 # Tactical implementation plan for MMMVP (Pico Park Classic)
└── TASKS.md                       # Complete ID-tracked SDLC task backlog
```

### 6.2 User Runtime Data Layout (`~/Library/Application Support/NotOver`)
```text
~/Library/Application Support/NotOver/
├── config.json                    # Global user settings
├── Engines/<engine-id>/           # Immutable FOSS Engine Bundle (manifest.json + Wine/FEX/DXMT/KosmicKrisp)
│   └── template-prefix/           # Pre-initialized Golden Prefix for APFS clonefile(2)
├── Bottles/<bottle-uuid>/         # Instant CoW WINEPREFIX + bottle.json (Z:\ unmapped by default)
├── Profiles/<game-uuid>.json      # GameProfile + PEMetadata + GraphicsRoute + Telemetry
├── ShaderVault/                   # Persistent content-addressed DXMT / KosmicKrisp / DXVK / vkd3d caches
└── Logs/<timestamp>-<game>.log    # Structured per-session stdout/stderr & telemetry summary
```

---

## 7. Closed-Loop SDLC & 6-Rung Game Escalation Ladder

Every development cycle executes all 6 SDLC stages—proving each capability via unit tests and `notover` CLI on real M5 hardware *before* exposing it in SwiftUI—climbing systematically from **PICO PARK: Classic Edition** up to AAA DirectX 12:

![SDLC and Game Ladder](./docs/resources/05-sdlc-and-game-ladder.svg)
