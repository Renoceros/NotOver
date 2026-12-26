# Software Configuration Management Plan (SCM) — NotOver

- **Document Status:** `[ACTIVE]`
- **Supporting Governance Appendix:** [documentation/GIT_AND_SDLC.md](./GIT_AND_SDLC.md)
- **CI Workflows:** `.github/workflows/ci.yml`, `.github/workflows/ci-release.yml`

---

## Agent & Team Instructions

- Track all controlled schemas, source modules, build scripts, and documentation artifacts below.
- Enforce trunk-based branch regex and Conventional Commits before opening any pull request.

---

## 1. Configuration Identification (Controlled Artifacts)

| Category | Tracked Paths | Control Authority |
| :--- | :--- | :--- |
| Host Swift 6 Source | `Package.swift`, `Sources/*/*.swift`, `Tests/*/*.swift` | PR + `scripts/verify.sh` + CI Gates 1–4 |
| JSON & Entitlement Contracts | `contracts/*.schema.json`, `contracts/entitlements.RuntimeHost.plist` | Schema version bump + Gate 1 check |
| Engine Build Recipes & Probes | `engine-recipes/*.sh`, `engine-recipes/patches/*.patch`, `engine-recipes/probes/*.c`, `engine-recipes/steam-shim/*` | Commit-pinned upstream SHAs + `run-rung0-smoke.sh` |
| Packaging & Verification Scripts | `scripts/verify.sh`, `scripts/bundle-app.sh`, `scripts/sign-notover-app.sh`, `scripts/package-dist.sh` | Code review + distribution verification |
| Engineering Documentation | `documentation/01_SRS.md`..`08_DECISION_LOG.md`, `documentation/ENGINE_BUILD_SPEC.md`, `documentation/GIT_AND_SDLC.md`, `README.md`, `CHANGELOG.md`, `TASKS.md` | SW-STE100 + Zero-Emoji gate |
| Excluded Binary Artifacts | `.build/`, `build/`, `dist/`, `.toolchains/`, `temp/`, Engine tarballs, Wine bottles, Shader caches | Ignored via `.gitignore`; released only as hashed GitHub assets |

---

## 2. Branching, Merging & Change Control Policy

- **Protected Trunk:** `main` accepts changes strictly through pull requests merged via Squash and Merge (`#PR` link required) or linear rebase. Direct commits to `main` are prohibited once branch workflows are active.
- **Branch Naming Contract:** All working branches SHALL match:
  `^(feat|fix|refactor|perf|test|docs|chore|ci|engine)/TASK-[0-9]{3}-[a-z0-9-]+$`
- **Commit Format Contract:** Use Conventional Commits (`feat`, `fix`, `perf`, `refactor`, `test`, `contracts`, `engine`, `docs`, `ci`, `chore`) with zero emojis and lowercase subjects <= 72 characters.
- **Contract-First Rule:** Structural changes to `contracts/*.schema.json` require synchronized updates to `NotOverModels` structs, round-trip unit tests, and `documentation/02_SDD.md` in the same PR.

---

## 3. Versioning & Release Build Policy

`NotOver` maintains dual-axis versioning:
1. **Host Orchestrator SemVer (`vMAJOR.MINOR.PATCH`):** Tags milestones `v0.1.0` (`Rung 1`), `v0.2.0` (`Rung 2`), `v0.3.0` (`Rung 3`), `v0.4.0` (`Rung 4`), and `v1.0.0` (`Rung 5`).
2. **Engine Bundle Identifier (`<wine-ver>-<profile>-r<build>`):** Current active bundles are `wine-11.23-arm64ec-fex-r1` (`arm64ec-fex`, SHA-256 `47536689e614a98c290b901e250def537145ebf9a036e31cef78c0135c530ea7`) and fallback `wine-11.21-osx64-r1` (`x86_64-rosetta-diagnostic`).

Release binaries are assembled deterministically via `scripts/bundle-app.sh` (`<short-version> <build-number>`, e.g. `0.3.0-m1 4`) and `scripts/package-dist.sh`, signed with `contracts/entitlements.RuntimeHost.plist` and Developer ID certificates when present, and verified with `codesign --verify --deep --strict`.

---

## 4. Configuration Status Accounting & Release Checklist

Before cutting or updating any release build:
- [ ] Run `./scripts/verify.sh` and confirm all 4 local gates pass cleanly on `main`.
- [ ] Run `./engine-recipes/build-probes.sh` and `swift run notover doctor --self-test` against the packaged probe binary.
- [ ] Update `CHANGELOG.md` under `[Unreleased]` or the target SemVer header.
- [ ] Verify `scripts/package-dist.sh` packages the intended `NOTOVER_ENGINE_ID` and signed `.app`/`.dmg`/`.pkg`.
- [ ] Confirm zero lingering `wine`, `wineserver`, or `NotOver` child processes remain running on the release host.
