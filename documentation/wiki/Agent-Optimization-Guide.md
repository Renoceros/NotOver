# Agent & Codex Performance Optimization Guide

This guide explains how external coding agents (such as OpenAI Codex, Claude Code, or Gemini CLI) can autonomously diagnose, benchmark, and tune Windows games running under `NotOver`, and how games earn the **Verified** (`verified_gold`) badge.

---

## 1. How a Game Gets the `Verified` Badge

`NotOver` stores verification state in `latestBenchmark` inside each game's profile JSON:

```text
~/Library/Application Support/NotOver/Profiles/<game-uuid>/game.json
```

A game displays the green **Verified** pill (`status = "verified_gold"`) through two code paths:

1. **GUI Normal Exit (`NotOver.app`):**
   Launching from the library and quitting cleanly inside the game (`exitCode == 0` and `cleanReap == true`) writes `latestBenchmark` with `status: "verified_gold"`, `coldLaunchMs` (wall-clock session duration), `peakRssMb`, and `cleanShutdownVerified: true`.
   *(Note: clicking **Stop** in the GUI sends `SIGTERM`/`SIGKILL` to end the session, producing a non-zero exit code that currently records `status: "crashes"`.)*
2. **CLI Bounded Benchmark (`notover run --record-benchmark`):**
   ```zsh
   notover run "<game-uuid-or-title>" --timeout 45 --record-benchmark
   ```
   Records `verified_gold` whenever `cleanShutdownVerified == true` and either `exitCode == 0` **or** the bounded `--timeout` timer elapsed without crashing.

*(Schema note: `steadyStateFps` in `latestBenchmark` is defined in [game-profile.schema.json](../../contracts/game-profile.schema.json) for manual or future telemetry population; `AppStore` and `notover run` currently record duration, peak unified memory footprint, exit code, and clean-reap status automatically.)*

---

## 2. Agent-Inspectable Surfaces & Schemas

| Artifact | Location / Command | Purpose |
| :--- | :--- | :--- |
| **Static PE Report** | `notover inspect "<exe>" --json` | Machine-readable architecture, subsystem, graphics APIs, runtime tags (`steamstub_drm`, `unity_il2cpp`, etc.). |
| **Game Catalog** | `notover game list` | Lists every `gameId`, ladder rung, architecture, backend route, and verification verdict. |
| **Bottle List** | `notover bottle list` | Lists every `bottleId`, engine ID, Windows version, and sync mode. |
| **Game Profile JSON** | `Profiles/<game-uuid>/game.json` | Validated by `contracts/game-profile.schema.json`. Holds `graphicsRoute`, `launchArguments`, `environmentOverrides`, `latestBenchmark`. |
| **Bottle Config JSON** | `Bottles/<bottle-uuid>/bottle.json` | Validated by `contracts/bottle-config.schema.json`. Holds `engineId`, `displayConfig`, `syncPrimitive`, `shaderVaultEnabled`, `installedVerbs`, `environmentOverrides`. |
| **Prefix Filesystem** | `Bottles/<bottle-uuid>/prefix/` | Standard `drive_c/`, `.reg` patches, and `dosdevices/` symlinks. |
| **Live GUI Console** | **Advanced Mode (`Cmd+,`) -> Console & Tools** | Filterable `SUP` / `OUT` / `ERR` stream plus `Inspect Launch Environment -> Copy Env`. |
| **CLI Session Logs** | `~/Library/Application Support/NotOver/Logs/*.log` | Full `[SUPERVISOR]`, `[STDOUT]`, `[STDERR]`, and `[SUMMARY]` output from every run. |

---

## 3. Tunable Performance & Compatibility Knobs

An agent can tune runs non-destructively via CLI flags first, then persist winning settings into `bottle.json`, `game.json`, or `bottle config`:

### A. Graphics Backend & ICD (CLI or `game.json` -> `graphicsRoute`)

| Knob | Values | Effect |
| :--- | :--- | :--- |
| `--backend` | `dxmt_d3d11`, `dxvk_d3d9`, `d9mt_d3d9`, `vkd3d_proton_d3d12`, `winevulkan_passthrough`, `zink_opengl`, `wined3d_vulkan`, `gdi_software` | Switches translation layer (e.g. `dxmt_d3d11` 1-hop Metal 4 vs `dxvk_d3d9`). |
| `--icd` | `kosmickrisp`, `moltenvk_fallback`, `none` | Selects Vulkan driver when using DXVK, Zink, or native Vulkan. |
| `metalFxSpatialScale` | `1.0` to `2.0` (`game.json`) | Sets `DXMT_METALFX_SPATIAL_SWAPCHAIN=1` and `d3d11.metalSpatialUpscaleFactor=<value>` in `DXMT_CONFIG`. |
| `--metal-hud` | flag (sets `MTL_HUD_ENABLED=1`) | Enables Apple's Metal Performance HUD (FPS, GPU time, frame interval, MetalFX resolution). |

### B. Display, Scaling & Virtual Desktop (`notover bottle config`)

```zsh
notover bottle config <bottle-uuid> --retina true --dpi 192 --win win10 --sync msync --apply
```

- **Retina / DPI (`--retina`, `--dpi 96..384`):** Use `96` (`1x`) to reduce GPU pixel fill load on heavy 3D games if a title defaults to full `192` DPI native 3K/4K output, or enable `192` DPI for crisp 2x text.
- **Sync Primitive (`--sync msync|esync|server`):** `msync` is default for lowest Mach synchronization overhead; fall back to `esync` or `server` if a title deadlocks under multithreaded mutex contention.
- **Virtual Desktop (`bottle.json` -> `displayConfig.virtualDesktop`):** Force constrained windowed dimensions (`width`, `height`) for fullscreen/cursor-grab bugs or resolution-locked 3D titles.

### C. Precedence-Ordered Environment Overrides (`bottle.json` -> `game.json`)

`EnvironmentSynthesizer` applies `bottle.environmentOverrides` first, then `game.environmentOverrides` (highest precedence):

- `WINEDEBUG`: e.g. `+err,+warn`, `+loaddll`, `+d3d`, `+winhttp` (or `-all` to reduce log I/O overhead during FPS runs).
- `WINEDLLOVERRIDES`: e.g. `winhttp=n,b;d3dcompiler_47=n` to swap native vs Wine builtin DLLs.
- `DXMT_CONFIG`: e.g. `d3d11.metalSpatialUpscaleFactor=1.5` or DXMT frame pacing/presenter options.
- `ShaderVault`: Keep `shaderVaultEnabled: true` across runs to avoid cold Metal shader compilation stutter; run `notover vault purge` only when isolating shader-cache corruption.

### D. Runtime Engine & Dependencies

- Switch `engineId` in `bottle.json` (`wine-11.23-arm64ec-fex-r1` vs `wine-11.21-osx64-r1`) for legacy 32-bit `i386` titles hitting low-4GB SIP boundaries.
- Install missing redistributables (`notover verb install vcrun2022_x64 --bottle <uuid>` or `steam_client` for `.bind` SteamStub DRM).

---

## 4. Autonomous Agent Loop (Observe -> Tune -> Benchmark)

Agents plugged into a Mac running `NotOver` should follow this repeatable cycle:

1. **Inspect Baseline:**
   ```zsh
   notover inspect "<path-to-exe>" --json
   notover game list
   notover bottle list
   ```
2. **Warm Up Shaders & Capture Diagnostic Trace:**
   ```zsh
   notover run "<Game Title>" --trace --metal-hud --timeout 45
   ```
   Read the generated file printed in `[LOG] ~/Library/Application Support/NotOver/Logs/<timestamp>-<slug>.log` to check:
   - Missing DLLs (`err:module:import_dll` -> install verb or set `WINEDLLOVERRIDES`)
   - Exit codes (e.g., `53` -> `steam_client` verb; `c0000005` -> compare engine `arm64ec-fex` vs `osx64`)
   - `peakFootprint=<MB>` and `cleanReap=true|false`
   - Wine/DXMT warnings, Metal shader feature levels, or swapchain resize messages.
3. **Iterate One Variable at a Time:**
   - Adjust **one** knob (`--sync esync`, `--dpi 96`, `metalFxSpatialScale: 1.5`, `DXMT_CONFIG`, `-screen-width 1920 -screen-height 1080` game args, or `--backend`).
   - Re-run bounded smoke benchmark (`--timeout 45 --record-benchmark`) after ShaderVault warms up on pass #2 so cold shader compilation does not skew comparisons.
4. **Verify & Share:**
   - Confirm `cleanReap=true` and `verified_gold` in `Profiles/<game-uuid>/game.json`.
   - Export the tuned configuration for friends:
     ```zsh
     notover export-recipe "<Game Title>" --out ~/Desktop/"<Game Title>.notover"
     ```

---

## 5. Prompt Template for Codex / CLI Agents

Copy this prompt when pointing an agent at a game installed in NotOver:

```text
Optimize "<Game Title>" in NotOver on this Mac:
1. Run `notover game list`, `notover bottle list`, and `notover inspect <exe> --json` (CLI path: `/Applications/NotOver.app/Contents/MacOS/notover`).
2. Run a baseline 45s traced soak via `notover run "<Game Title>" --trace --metal-hud --timeout 45` and inspect the output log in `~/Library/Application Support/NotOver/Logs/`.
3. Check for missing DLLs, Wine/DXMT errors, resolution/DPI overhead, sync primitive contention (`msync` vs `esync`), and `DXMT_CONFIG` / `metalFxSpatialScale` tuning opportunities in `Profiles/<gameId>/game.json` and `Bottles/<bottleId>/bottle.json` (adhering strictly to `contracts/game-profile.schema.json` and `contracts/bottle-config.schema.json`).
4. Apply one optimization change at a time, re-run with `--timeout 45 --record-benchmark`, verify `cleanReap=true` and `verified_gold`, and summarize before/after footprint, stability, and settings.
```
