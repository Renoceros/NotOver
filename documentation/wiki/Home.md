# NotOver Wiki

Welcome to the **NotOver** documentation and help wiki. `NotOver` is a zero-VM, 100% open-source Windows game orchestrator for Apple Silicon macOS (`arm64`, macOS 26.0+).

---

## Wiki Pages

| Page | Topics Covered |
| :--- | :--- |
| [GUI Guide](./GUI-Guide.md) | Regular Mode vs Advanced Mode, game grid, auto icon discovery, `.app` shortcuts, `.notover` sharing, safe removal. |
| [CLI Guide](./CLI-Guide.md) | Everyday terminal recipes for installing, tuning Retina DPI, tracing crashes, and scripting `notover`. |
| [CLI Reference](../CLI_REFERENCE.md) | Exhaustive command, subcommand, flag, and file path reference for `notover`. |
| [Agent & Codex Optimization](./Agent-Optimization-Guide.md) | How `Verified` works plus schemas, logs, Metal HUD, and tuning loops for AI agents. |
| [Bottles, Engines & Graphics](./Bottles-Engines-and-Graphics.md) | APFS copy-on-write bottles, `Z:\` quarantine, external SSDs, ARM64EC+FEX vs OSX64, DXMT/DXVK/KosmicKrisp, ShaderVault. |
| [Roadmap (`v0.5.0 -> v1.0.0`)](./Roadmap.md) | Current status after `v0.5.0` and remaining milestones (`Steam Play`, `Agent Telemetry`, `DX12`, `CI`). |
| [Troubleshooting & FAQ](./Troubleshooting-and-FAQ.md) | Log inspection, external drive access, 32-bit `i386` titles, DX12 status, anti-cheat boundaries. |

---

## Core Design Principles

1. **Zero OS Virtualization:** Executes directly in Darwin `arm64` user-space without booting a Linux VM or hypervisor.
2. **Post-Rosetta Ready:** Primary runtime (`wine-11.23-arm64ec-fex-r1`) runs Wine, DXMT, and KosmicKrisp natively on Apple Silicon, JIT-translating only guest x86_64 code via `FEX-darwin`.
3. **100% FOSS Graphics Stack:** 1-hop `DXMT` (D3D10/11 -> Metal) plus `DXVK`, `vkd3d-proton`, and Mesa `KosmicKrisp` (Vulkan -> Metal) with zero proprietary binaries.
4. **APFS Copy-on-Write Isolation:** Instant ~0 MB initial bottles with `Z:\` hidden by default and explicit scoped drive mappings (`G:\`).
5. **Dual Mode Interface:** Clean **Regular Mode** for everyday gaming (`NotOver.app`) and opt-in **Advanced Mode** (`Cmd+,`) for diagnostics, PE headers, engine switching, and live runtime telemetry.

---

## Developer & Architecture Docs

- [Master Architecture Blueprint](../../ARCHITECTURE.md)
- [Software Requirements Specification (01_SRS.md)](../01_SRS.md)
- [Software Design Description (02_SDD.md)](../02_SDD.md)
- [Engine Build Specification (ENGINE_BUILD_SPEC.md)](../ENGINE_BUILD_SPEC.md)
- [Decision Log (08_DECISION_LOG.md)](../08_DECISION_LOG.md)
