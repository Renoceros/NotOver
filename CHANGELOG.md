# Changelog

All notable changes to **NotOver** are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- Established repository governance, MIT license boundary, and zero-VM / 100% open-source invariants (`.agent/rules/repository-invariants.md`, `CONTRIBUTING.md`).
- Defined formal JSON Schema (Draft 2020-12) contracts for Engine Bundles (`contracts/engine-manifest.schema.json`), APFS Copy-on-Write Bottles (`contracts/bottle-config.schema.json`), and PE-inspected Game Profiles (`contracts/game-profile.schema.json`).
- Defined Mach-O Hardened Runtime JIT and unsigned executable memory entitlement contract (`contracts/entitlements.RuntimeHost.plist`).
- Authored 4-tier specification suite (`documentation/PRD.md`, `documentation/TECH_DOCS.md`, `documentation/ENGINE_BUILD_SPEC.md`, `documentation/GIT_AND_SDLC.md`, `roadmap_v1.0.0.md`, `plan_v0_1_0.md`, `TASKS.md`) and rendered SVG system diagrams (`docs/resources/`).
- Configured GitHub Actions Gate 1-4 continuous integration workflow (`.github/workflows/ci.yml`) and structured issue/PR templates.
