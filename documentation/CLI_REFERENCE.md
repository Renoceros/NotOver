# `notover` CLI Reference

- **Document Status:** `[ACTIVE]`
- **Binary Location (Packaged App):** `/Applications/NotOver.app/Contents/MacOS/notover`
- **Source Target:** `Sources/NotOverCLI/NotOverCLI.swift`

---

## 1. Quick Setup (`PATH`)

Add the bundled CLI binary inside `NotOver.app` to your shell `PATH`:

```zsh
mkdir -p ~/.local/bin
ln -sf /Applications/NotOver.app/Contents/MacOS/notover ~/.local/bin/notover
```

Ensure `~/.local/bin` is on your `PATH` in `~/.zshrc`, or run directly from a source checkout with:

```zsh
swift run notover help
```

All user-data commands operate on `~/Library/Application Support/NotOver/`:

| Directory / File | Purpose |
| :--- | :--- |
| `Engines/` | Installed FOSS Engine Bundles (`wine-11.23-arm64ec-fex-r1`, `wine-11.21-osx64-r1`). |
| `Bottles/` | Isolated APFS copy-on-write Wine prefixes and `bottle.json` metadata. |
| `Profiles/` | Registered game profiles (`game.json`) and saved custom icons. |
| `ShaderVault/` | Global Metal, DXMT, DXVK, and KosmicKrisp shader caches shared across bottles. |
| `Logs/` | Timestamped runtime logs from `notover run`. |
| `Games/` | Downloaded Windows Steam depots (`steam-<appid>/`). |

Built-in dependency verb downloads are cached under `~/Library/Caches/NotOver/Verbs/`.

---

## 2. Command Overview

```text
notover help | --help | -h
notover doctor [--fix-signatures] [--entitlements <plist>] [--self-test] [--engine <id>]
notover inspect <path-to-exe> [--json]
notover engine list
notover bottle list | create | config | delete
notover verb list | install
notover vault status | purge
notover game list | add | delete
notover install <setup1.exe> [setup2.exe ...] [options] [-- <installer-args>...]
notover run <game-uuid-or-title> [options] [-- <exe-args>...]
notover export-app <game-uuid-or-title> [--out <dir>]
notover export-recipe <game-uuid-or-title> --out <file.notover> [options]
notover steam list | install | register-compat-tool
```

---

## 3. Diagnostics & Inspection

### `notover doctor`
Audits host architecture (`arm64`), Darwin page size, installed Engine Bundles, Hardened Runtime JIT entitlements, quarantine flags, template `Z:\` quarantine, local Steam manifests, `DepotDownloader`, and `notover_test.exe`.

```zsh
notover doctor [--fix-signatures] [--entitlements <plist>] [--self-test] [--engine <id>]
```

| Flag | Description |
| :--- | :--- |
| `--fix-signatures` | Re-applies ad-hoc Hardened Runtime + JIT signature to the engine's `wine` binary. |
| `--entitlements <plist>` | Override entitlements plist (defaults to `contracts/entitlements.RuntimeHost.plist`). |
| `--self-test` | Runs `notover_test.exe` in a temporary isolated bottle (`30s` timeout). |
| `--engine <id>` | Engine bundle ID to use for `--self-test`. |

### `notover inspect`
Statically parses Windows PE32 / PE32+ headers (architecture, subsystem, section alignment, imported graphics APIs, companion runtime tags) and computes the recommended graphics route.

```zsh
notover inspect <path-to-exe> [--json]
```

| Flag | Description |
| :--- | :--- |
| `--json` | Emit pretty-printed `PEMetadata` JSON to stdout. |

---

## 4. Engines, Bottles, Verbs & ShaderVault

### `notover engine`

```zsh
notover engine list
```

Lists installed Engine Bundles under `~/Library/Application Support/NotOver/Engines/`, their translation profile (`arm64ec-fex` or `osx64`), version, and disk path.

### `notover bottle`

```zsh
notover bottle list
notover bottle create <name> [--engine <engine-id>] [--win win10|win11|win7]
notover bottle config <bottle-uuid> [--retina true|false] [--dpi <96..384>] [--win win10|win11|win7] [--sync msync|esync|server] [--apply]
notover bottle delete <bottle-uuid>
```

| Flag | Command | Description |
| :--- | :--- | :--- |
| `--engine <engine-id>` | `create` | Engine Bundle ID (defaults to primary `arm64ec-fex` engine). |
| `--win win10\|win11\|win7` | `create`, `config` | Target Windows compatibility version. |
| `--retina true\|false` | `config` | Toggle Wine Retina display mode. |
| `--dpi <96..384>` | `config` | Wine `LogPixels` DPI (`96` = 1x, `192` = 2x HiDPI sharpness). |
| `--sync msync\|esync\|server` | `config` | Synchronization primitive inside the Wine prefix. |
| `--apply` | `config` | Launch `regedit` in the bottle to apply the synthesized `.reg` patch immediately. |

### `notover verb`

```zsh
notover verb list
notover verb install <verb-id> --bottle <bottle-uuid>
```

Built-in verb catalog IDs:

| Verb ID | Category | Description |
| :--- | :--- | :--- |
| `vcrun2022_x64` | `runtime` | Microsoft Visual C++ 2015-2022 Redistributable (x64). |
| `vcrun2022_x86` | `runtime` | Microsoft Visual C++ 2015-2022 Redistributable (x86). |
| `vcrun2013_x64` | `runtime` | Microsoft Visual C++ 2013 Redistributable (x64). |
| `steam_client` | `storefront` | Valve Steam Client Bootstrapper (for `.bind` SteamStub DRM titles). |

### `notover vault`

```zsh
notover vault status
notover vault purge
```

Reports global `ShaderVault` disk usage in MB/bytes or deletes all cached compiled Metal/DXMT/DXVK/KosmicKrisp shaders across bottles.

---

## 5. Game Management, Installers & Launching

### `notover game`

```zsh
notover game list
notover game add --title <title> --exe <path> [--bottle <uuid>] [--steam-appid <id>] [--rung <0..5>]
notover game delete <game-uuid>
```

`game add` inspects PE headers automatically, maps `G:\` if the executable lives outside `drive_c`, or creates a new APFS bottle when `--bottle` is omitted. `game delete` removes only the game profile entry (`Profiles/<uuid>`) without deleting its bottle.

### `notover install`
Executes one or more Windows installers (`.exe`/`.msi`) or unpacks Inno Setup / GOG installers natively via `innoextract`, then discovers and ranks candidate executables inside `drive_c`.

```zsh
notover install <setup1.exe> [setup2.exe ...] \
  [--auto-sequence] \
  [--innoextract] \
  [--bottle <uuid> | --name <bottle-name> --engine <id> --win win10|win11|win7] \
  [--title <title>] \
  [--rung <0..5>] \
  [--steam-appid <id>] \
  [--auto-add] \
  [--trace] \
  [-- <installer-args>...]
```

| Flag | Description |
| :--- | :--- |
| `--auto-sequence` | Scans the folder of a single setup `.exe` for sibling base + DLC setups and orders them automatically. |
| `--innoextract` | Unpacks Inno Setup / GOG installers directly into `drive_c/Games/<title>` (requires `brew install innoextract`). |
| `--bottle <uuid>` | Install into an existing APFS bottle instead of creating a new one. |
| `--name <bottle-name>` | Display name when provisioning a new bottle. |
| `--engine <id>`, `--win <ver>` | Engine ID and Windows version (`win10`, `win11`, `win7`) for new bottles. |
| `--auto-add` | Automatically registers the top-ranked game executable with `--title`, `--rung`, and `--steam-appid`. |
| `--trace` | Streams live `WINEDEBUG=+err,+warn` / `innoextract` output to stdout. |
| `-- <installer-args>...` | Arguments passed through to each Windows installer executable. |

### `notover run`
Launches a registered game by UUID or case-insensitive title substring, re-maps `G:\` if needed, streams optional diagnostics, and saves logs under `Logs/`.

```zsh
notover run <game-uuid-or-title> \
  [--metal-hud] \
  [--backend <id>] \
  [--icd <id>] \
  [--trace] \
  [--timeout <sec>] \
  [--record-benchmark] \
  [-- <exe-args>...]
```

| Flag | Description |
| :--- | :--- |
| `--metal-hud` | Enables Apple's native Metal Performance HUD overlay. |
| `--backend <id>` | Overrides graphics backend (`dxmt_d3d11`, `dxvk_d3d9`, `d9mt_d3d9`, `vkd3d_proton_d3d12`, `winevulkan_passthrough`, `zink_opengl`, `wined3d_vulkan`, `gdi_software`). |
| `--icd <id>` | Overrides Vulkan ICD (`kosmickrisp`, `moltenvk_fallback`, `none`). |
| `--trace` | Prints live `[SUPERVISOR]` / `[STDOUT]` / `[STDERR]` output and sets `WINEDEBUG=+err,+warn`. |
| `--timeout <sec>` | Terminates and reaps the process group cleanly after `<sec>` seconds. |
| `--record-benchmark` | Saves run duration, peak unified memory footprint, clean reap, and verdict onto the game profile. |
| `-- <exe-args>...` | Appends command-line arguments to the Windows game executable. |

---

## 6. Exporting Shortcuts, `.notover` Bundles & Steam Integration

### `notover export-app`
Creates a standalone `<Game>.app` trampoline bundle (defaults to `/Applications/Games` if writable, otherwise `~/Applications/Games`) wired to launch via `notover run <game-uuid>`.

```zsh
notover export-app <game-uuid-or-title> [--out <dir>]
```

### `notover export-recipe`
Exports a portable `.notover` bundle (or recipe-only package) capturing bottle configuration, Retina DPI, graphics routing, verbs, environment overrides, child process hints, and optional installer payloads.

```zsh
notover export-recipe <game-uuid-or-title> --out <file.notover> \
  [--include-installer] \
  [--installer <path> ...] \
  [--auto-sequence] \
  [--prefer-innoextract] \
  [--title <title>] \
  [--icon <png>] \
  [--child-hints <a,b>] \
  [--notes <text>]
```

Note: `--installer` can be passed multiple times (`Base` + `DLC`). Passing `--include-installer` without `--installer` auto-discovers the setup recorded when the bottle was created.

### `notover steam`

```zsh
notover steam list
notover steam install <appid> [--qr | --user <username>] [--title <title>] [--rung <0..5>]
notover steam register-compat-tool
```

| Subcommand | Description |
| :--- | :--- |
| `steam list` | Lists locally discovered Steam manifests and Windows executables. |
| `steam install <appid>` | Fetches a Windows depot using open-source `DepotDownloader` (QR code by default or cached Steam `--user`) and registers the game automatically. |
| `steam register-compat-tool` | Writes NotOver's Steam Play manifest into `~/Library/Application Support/Steam/compatibilitytools.d/NotOver`. |

---

## 7. Common CLI Workflows

### Verify Health & Run Self-Test Harness

```zsh
notover doctor --self-test
```

### Install Multi-Part GOG Installer & Enable Retina HiDPI

```zsh
notover install ~/Downloads/setup_factorio.exe --auto-sequence --innoextract --title "Factorio" --auto-add
notover bottle list
notover bottle config <bottle-uuid> --retina true --dpi 192 --apply
notover run "Factorio" --metal-hud
```

### Download Steam Windows Depot & Launch with Trace Logging

```zsh
notover steam install 239030 --qr --title "Papers, Please"
notover run "Papers, Please" --trace --record-benchmark
```

For autonomous Codex / AI agent performance tuning loops, `game.json` / `bottle.json` schemas, and `verified_gold` recording rules, see [wiki/Agent-Optimization-Guide.md](./wiki/Agent-Optimization-Guide.md).
