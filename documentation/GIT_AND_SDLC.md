# Git Repository Conventions, Contracts & SDLC Governance

This specification defines the authoritative source-control rules, artifact contracts, versioning guarantees, quality gates, and Software Development Life Cycle (SDLC) mechanics for **NotOver**.

---

## 1. Repository Boundary & Artifact Contract

To keep the repository fast, auditable, and strictly free of binary bloat:

```text
+-----------------------------------------------------------------------------------+
|                        NOTOVER REPOSITORY BOUNDARY CONTRACT                       |
+-----------------------------------------------------------------------------------+
|                                                                                   |
|  TRACKED IN GIT (< 10 MB total clone)         NEVER TRACKED IN GIT                |
|  ------------------------------------         --------------------                |
|  • Swift 6 source (Sources/*, Tests/*)        • Compiled Engine tarballs (.zst)   |
|  • JSON Schema contracts (contracts/*)        • Initialized WINEPREFIX bottles    |
|  • Mach-O entitlement plists                  • Game binaries (.exe/.dll) except  |
|  • Reproducible engine build scripts            tiny (< 32 KB) llvm-mingw test    |
|    & source patch series (engine-recipes/*)     stubs compiled from source        |
|  • Living specs, ADRs, SVG diagrams           • Metal / Vulkan shader caches      |
|  • GitHub Actions CI & release pipelines      • Local session scripts (temp/)     |
|                                                                                   |
+-----------------------------------------------------------------------------------+
```

### Why This Separation Matters
1. **Clone Speed & Auditability:** Contributors clone the entire repository in under two seconds and can inspect every line of Swift and build-recipe shell/CMake/Meson configuration.
2. **Clean Licensing:** `NotOver` source code is 100% **MIT**. Upstream **LGPL-2.1+** projects (`Wine`, `vkd3d-proton`) are fetched from pinned upstream commits at engine-build time, compiled into standalone **Engine Bundles** (`*.tar.zst`), checksummed (`SHA-256`), and published as versioned GitHub Release assets alongside their exact build recipe commit.

---

## 2. Branching Model: Protected Trunk-Based Development

`NotOver` uses **Trunk-Based Development** with short-lived, task-scoped branches. Long-lived `develop` or divergent feature forks are prohibited to prevent integration drift.

```text
main (protected, always green, releasable)
  │
  ├── feat/TASK-102-pe-import-parser ──────► [PR + 4-Tier Gate] ──► Squash/Rebase Merge ──► main
  │
  ├── fix/TASK-114-wineserver-pgid-reap ───► [PR + 4-Tier Gate] ──► Squash/Rebase Merge ──► main
  │
  └── tag: v0.1.0 (Cycle 1 MMMVP Release — Pico Park Classic Verified)
```

### 2.1 Branch Naming Contract
Every working branch must match the regex:
```text
^(feat|fix|refactor|perf|test|docs|chore|ci|engine)/TASK-[0-9]{3}-[a-z0-9-]+$
```
Examples:
- `feat/TASK-103-apfs-clonefile-bottle`
- `engine/TASK-004-dxmt-arm64ec-recipe`
- `fix/TASK-208-fex-16kb-pe-alignment`

### 2.2 Merge Strategy
- **Linear History Only:** Pull requests merge into `main` via **Squash and Merge** (single atomic commit referencing `(#PR)`) or **Rebase and Merge** when preserving a clean sequence of distinct logical phases. Merge commits (`Merge branch 'main' into ...`) are disabled.
- **Branch Lifespan:** Target `< 3 days` per branch; decompose larger epics into vertical task slices in `TASKS.md`.

---

## 3. Conventional Commits Contract

Every commit message on `main` and in PRs must conform strictly to Conventional Commits 1.0.0 with **zero emojis**:

```text
<type>(<scope>): <imperative summary in lowercase, max 72 chars, no trailing period>

<body explaining WHY the change was made, invariants preserved, and trade-offs>

Refs: TASK-NNN
Gate: [PASS] swift test (48/48), Rung 1 cold-launch 1420ms
```

### 3.1 Allowed Commit Types

| Type | Meaning | SemVer Impact |
| :--- | :--- | :--- |
| `feat` | New user-facing, CLI, or runtime capability | `MINOR` (`0.x.0` pre-1.0) |
| `fix` | Defect, crash, race condition, or translation bug fix | `PATCH` |
| `perf` | Measurable reduction in launch latency, CPU overhead, RAM, or shader stutter | `PATCH` |
| `refactor` | Internal restructuring with zero behavioral delta | None |
| `test` | Deterministic unit, integration, or synthetic PE fixture additions | None |
| `contracts` | Schema evolution under `contracts/` or Mach-O entitlement updates | `MINOR` / `MAJOR` |
| `engine` | Changes to FOSS Engine Bundle build recipes, patches, or version pins | Engine Rev bump |
| `docs` | Updates to `documentation/`, `ARCHITECTURE.md`, `README.md`, or ADRs | None |
| `ci` | GitHub Actions workflows, verification scripts, or release automation | None |
| `chore` | Build tooling, `.gitignore`, formatting configs | None |

### 3.2 Canonical Scope Dictionary

| Scope | Owning Subsystem / Directory |
| :--- | :--- |
| `models` | `Sources/NotOverModels` — `Codable`, `Sendable` DTOs and schema types |
| `pe` | `Sources/NotOverPE` — Windows PE32/PE32+/ARM64EC binary header & `.idata` parser |
| `core` | `Sources/NotOverCore` — `EngineRegistryActor`, `BottleCloneService`, `GraphicsRouter`, `ShaderVault` |
| `runtime` | `Sources/NotOverRuntime` — `WineProcessSupervisor`, `posix_spawn`, Mach telemetry, `wineserver` reaper |
| `bridges` | `Sources/NotOverBridges` — Native Steam `compatibilitytools.d`, `steam-shim`, VDF parser |
| `cli` | `Sources/NotOverCLI` — `notover` command-line executable |
| `ui` | `Sources/NotOverApp` — SwiftUI `@Observable` stores and native macOS views |
| `schema` | `contracts/*.schema.json` and `contracts/*.plist` |
| `recipe` | `engine-recipes/*` — Wine, FEX-darwin, DXMT, KosmicKrisp, DXVK, vkd3d-proton build scripts |
| `repo` | Governance, SDLC plans, ADRs, issue/PR templates |

---

## 4. Dual-Axis Versioning & Schema Compatibility Contract

Because `NotOver` strictly decouples the macOS orchestrator from swappable FOSS Engine Bundles, two independent version axes exist:

1. **Host Orchestrator Version (`vMAJOR.MINOR.PATCH`):**
   - Tracks `NotOver.app` and `notover` CLI (`v0.1.0` -> `v0.2.0` -> ... -> `v1.0.0`).
2. **Engine Bundle Identifier (`<wine-ver>-<arch>-<fex-ver>-r<build>`):**
   - Example: `wine-11.2-arm64ec-fex-2609.1-r1`.
   - Immutable once published; updating DXMT or KosmicKrisp produces `-r2` with a new `archiveSha256` in `manifest.json`.

### JSON Contract Evolution Rules (`contracts/*.schema.json`)
- **Additive Optional Fields (`1.0.x` -> `1.1.0`):** Backward-compatible. Existing user bottles (`bottle.json`) and game profiles (`game.json`) must load without manual migration using Swift `Codable` defaults.
- **Breaking Structural Changes (`1.x.x` -> `2.0.0`):** Requires a deterministic `SchemaMigrator` step in `NotOverCore` backed by a snapshot fixture test migrating a `v1` JSON payload to `v2` before mutating disk state, keeping a `.v1.bak` backup alongside the migrated file.

---

## 5. Architecture Decision Records (`ADR-NNN`)

Whenever an architectural trade-off is resolved (e.g., choosing `FEX-darwin` ARM64EC over `libkrun` VM, choosing SwiftPM over `.xcodeproj`, choosing `KosmicKrisp` over `MoltenVK` as primary Vulkan 1.4 ICD), a concise immutable record is appended to `documentation/TECH_DOCS.md` (Section 10) or `documentation/adr/ADR-NNN-<slug>.md` with:
- **Context:** Technical forces and hardware/OS constraints on macOS 27 / M5.
- **Decision:** Exact path chosen.
- **Rejected Alternatives:** Why alternatives (e.g., `fxgl/steamac` VM, Rosetta-only x86_64 Wine, Electron UI) were rejected.
- **Consequences:** Measurable obligations and trade-offs.

---

## 6. Full SDLC Cycle Protocol

Every release milestone (`Cycle 0` through `Cycle 5`) executes the exact same **6-Stage Closed-Loop SDLC**:

```text
+-----------------------------------------------------------------------------------+
|                         NOTOVER 6-STAGE SDLC CYCLE ENGINE                         |
+-----------------------------------------------------------------------------------+
|                                                                                   |
|  Stage 1: Rung Target & ADR Alignment                                             |
|     • Lock target Game Escalation Ladder rung, latency/RAM budgets, & scope       |
|             │                                                                     |
|             ▼                                                                     |
|  Stage 2: Contract & Test-First Specification                                     |
|     • Update contracts/*.schema.json + write failing deterministic Swift tests    |
|             │                                                                     |
|             ▼                                                                     |
|  Stage 3: Headless CLI Vertical Slice (notover-cli)                               |
|     • Implement Core/PE/Runtime actors & prove end-to-end via CLI before GUI      |
|             │                                                                     |
|             ▼                                                                     |
|  Stage 4: Hardware Escalation Rung Gate (Apple M5 Telemetry)                      |
|     • Execute real Windows binary on target rung; measure launch ms, FPS, RSS,    |
|       controller input, audio, and 0-orphan shutdown                              |
|             │                                                                     |
|             ▼                                                                     |
|  Stage 5: Native SwiftUI Presentation Binding                                     |
|     • Expose verified Core/Runtime actors in thin @MainActor @Observable views    |
|             │                                                                     |
|             ▼                                                                     |
|  Stage 6: 4-Tier CI Gate, Changelog & Tagged Release                              |
|     • Run CI Gates 1-4, update CHANGELOG.md + Compatibility Matrix, tag v0.X.0    |
|                                                                                   |
+-----------------------------------------------------------------------------------+
```

### Why CLI-Before-GUI (`Stage 3` -> `Stage 4` -> `Stage 5`) Is Critical
Most macOS Wine wrappers fail or stall because developers build elaborate SwiftUI bottle-creation screens *before* discovering a 16KB page-alignment fault, missing `allow-unsigned-executable-memory` entitlement, broken `VK_ICD_FILENAMES` resolution, or `wineserver` zombie leak. By mandating that **every feature works deterministically in `notover` CLI and passes the Hardware Escalation Rung Gate (`Stage 4`) before touching SwiftUI (`Stage 5`)**, UI code never masks systems bugs and remains a thin, rock-solid presentation shell.

---

## 7. Multi-Layer Verification Matrix

| Gate | Layer | Tooling / Command | Pass Requirement |
| :--- | :--- | :--- | :--- |
| **Gate 1** | Schema, Plist & Typography | `python3 -m json.tool`, `plutil -lint`, Zero-Emoji scanner | 0 syntax errors, 0 emoji codepoints |
| **Gate 2** | Static & Concurrency Check | `swift build -Xswiftc -warnings-as-errors` (Swift 6 mode) | 0 data-race or Sendable warnings |
| **Gate 3** | Unit & Synthetic PE Suite | `swift test --parallel` | 100% pass, `< 5.0s` total execution, 0 network calls |
| **Gate 4** | Runtime Smoke Suite | `notover doctor` + synthetic `llvm-mingw` PE32/PE32+ exit-code & `vkcube` probes | Exit code `0`, `wineserver` reaped within `5.0s` |
| **Gate 5** | Cycle Ladder Rung Gate | Empirical run on Cycle target title (e.g., Rung 1 `pico_park.exe`) | Meets cold-launch, FPS, RSS, input, & clean-exit budgets |
