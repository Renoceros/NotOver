# Contributing to NotOver

Thank you for contributing to **NotOver**. Our goal is to build the leanest, highest-performance, 100% open-source Windows game execution environment on Apple Silicon macOS without OS virtualization bloat or proprietary compatibility wrappers.

Before opening an issue or pull request, read `.agent/rules/repository-invariants.md` and `documentation/GIT_AND_SDLC.md`.

---

## 1. Clean-Room & Open-Source Purity Rules

1. **No Proprietary Code or Decompilation:** Never inspect, reverse-engineer, copy, or redistribute binaries, scripts, bottle templates, or assets from CodeWeavers CrossOver, Apple's proprietary `D3DMetal.framework` (Game Porting Toolkit redistribution component), or Rosetta 2 internals.
2. **Permissive Host / Isolated LGPL Engine Boundary:**
   - All Swift code in this repository (`NotOverModels`, `NotOverPE`, `NotOverCore`, `NotOverRuntime`, `NotOverBridges`, `NotOverCLI`, `NotOverApp`) is licensed under the **MIT License** (`LICENSE`).
   - Any patches or build scripts targeting `Wine` or `vkd3d-proton` live inside dedicated engine-builder directories/repositories and preserve upstream **LGPL-2.1+** licensing with full source provenance recorded in `manifest.json`.
3. **Zero Virtualization Bloat:** Contributions must operate strictly within native macOS user-space processes (`Darwin arm64`). Proposals introducing Linux guest VMs (`libkrun`, `Virtualization.framework`, QEMU) will be declined by design.

---

## 2. Development Prerequisites

- **Hardware:** Apple Silicon Mac (`arm64`, M1 through M5).
- **OS:** macOS 26+ (primary target: **macOS 27.0+**).
- **Toolchain:** Swift 6.2+ (`CommandLineTools` or `Xcode.app`), Git 2.40+, Python 3 (for contract linting).
- **Engine Build Toolchain (only when compiling Engine Bundles from source):** Homebrew `cmake`, `meson`, `ninja`, `llvm`, `llvm-mingw` (`arm64ec-w64-mingw32` + `i686-w64-mingw32`), `nasm`, `spirv-tools`, `spirv-llvm-translator`.

---

## 3. Workflow Summary

1. Claim or reference a tracked task ID from `TASKS.md` (e.g., `TASK-102`).
2. Branch off `main` using `<category>/<task-id>-<kebab-slug>` (e.g., `feat/TASK-102-pe-import-parser`).
3. Write deterministic unit tests alongside pure domain or parser changes before wiring UI.
4. Run the **Four-Tier Verification Gate** locally (`scripts/verify.sh` once initialized in Cycle 1).
5. Commit atomically using **Conventional Commits** (`feat(pe): parse delay-load import descriptors`) with zero emojis.
6. Submit a Pull Request completing `.github/PULL_REQUEST_TEMPLATE.md`.
