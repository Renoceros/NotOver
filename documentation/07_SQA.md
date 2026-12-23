# Software Quality Assurance Plan (SQA) — NotOver

- **Document Status:** `[ACTIVE]`
- **Compiler Enforcement:** Swift 6 (`swiftLanguageModes: [.v6]`, strict concurrency)
- **Automated Gate Script:** `scripts/verify.sh`

---

## Agent & Team Instructions

- Maintain zero-emoji compliance, zero-VM invariants, and Swift 6 concurrency safety on every commit.
- Track modules exceeding the `< 300 LOC` maintainability threshold cleanly in Section 3 for scheduled extraction.

---

## 1. Quality Goals & Code Standards

1. **Swift 6 Concurrency Safety:** Compile cleanly under `.v6` mode; avoid `@unchecked Sendable` unless paired with an inline lock or Mach ownership safety comment.
2. **Modular File Size Target (`< 300 LOC`):** Target `< 300` lines per Swift source file so features remain isolated, reviewable, and maintainable without ViewModel monoliths.
3. **SW-STE100 Documentation Hygiene:** Enforce zero emojis, repo-root relative path truncation (`Sources/...`, `documentation/...`), active voice, and exact symbol accuracy across all docs.
4. **Zero-VM & FOSS Purity:** Reject any PR introducing Linux VM dependencies, Rosetta-only lock-in without fallback tagging, or closed-source graphics binaries.

---

## 2. Review & Audit Procedures

### 2.1 Pull Request Review Gate
Every pull request targeting `main` SHALL pass before squash-merge:
1. Branch name matches `^(feat|fix|refactor|perf|test|docs|chore|ci|engine)/TASK-[0-9]{3}-[a-z0-9-]+$`.
2. `./scripts/verify.sh` passes all 4 gates (`JSON schemas`, `plutil -lint`, zero-emoji scan, `swift build`, `swift test --parallel`, `swift build -c release`).
3. PR description links closing GitHub issue(s) and records verified test output.

### 2.2 Scheduled Audits
- Run line-count (`wc -l Sources/*/*.swift`) and orphan-process checks (`ps aux | grep wine`) at each milestone boundary.
- Inspect external runtime bundles with `codesign -dv --entitlements -` after `assemble-engine-bundle.sh` or `bundle-app.sh`.

---

## 3. Quality Audit Log

| Audit Date | Scope Audited | Objective Findings | Remediation Plan |
| :--- | :--- | :--- | :--- |
| `2026-12-23` | `Sources/*/*.swift` line count audit (`wc -l`, `0.3.0-m1 (4)`) | **Pass targets (`<= 300 LOC`):** 23 files compliant (`NotOverModels` incl. `NotOverRecipe.swift` 183, most `NotOverBridges`, `ShaderVaultManager`, `RegistrySynthesizer`, `GraphicsRouter`, `SelfTestHarnessRunner`, `DiagnosticsView`, `EngineCatalogView`, `EditGameSheet`, `LiveConsoleDrawer`, `GameIconView`, `InfrastructureView`). **Scheduled refactors (`> 300 LOC`):** `AppStore.swift` (1556), `NotOverCLI.swift` (1117), `RunInstallerSheet.swift` (882), `WineProcessSupervisor.swift` (859), `NotOverRecipeService.swift` (742), `PEBinaryInspector.swift` (733), `GameInstallerService.swift` (699), `GamesLibraryView.swift` (489), `ImportRecipeSheet.swift` (487), `GameInspectorView.swift` (481), `EnvironmentSynthesizer.swift` (479), `ExportRecipeSheet.swift` (465), `BottleCloneService.swift` (430), `AddGameSheets.swift` (373), `BottleSettingsSheet.swift` (345), `NotOverApp.swift` (322), `EngineCatalogDownloader.swift` (312). | Split `AppStore.swift` by domain extensions (`AppStore+Installers.swift`, `AppStore+Recipes.swift`), split `NotOverCLI.swift` command handlers per subcommand, and extract PE import table helpers from `PEBinaryInspector.swift` during Milestone 2–3 cleanup PRs. |
| `2026-12-23` | Repository typography & CI Gate (`scripts/verify.sh`) | `0` emoji violations, `42/42` Swift Testing checks green, `5/5` JSON schemas valid, `entitlements.RuntimeHost.plist` valid. | Re-run on every PR and documentation edit. |

---

## 4. Non-Conformance Escalation

1. Any broken CI gate blocks PR merge immediately until fixed on the feature branch.
2. Host-security or filesystem-quarantine regressions (`Z:\` leakage, uncanonicalized `deleteBottle`, orphaned `wineserver` processes) receive `P0` priority over feature work.
3. Newly identified platform blockers are logged immediately as `D-XXX` entries in [documentation/08_DECISION_LOG.md](./08_DECISION_LOG.md) and linked GitHub issues.
