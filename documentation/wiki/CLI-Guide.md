# CLI Guide

The `notover` CLI shares the exact Swift core actors (`NotOverCore`, `NotOverPE`, `NotOverRuntime`, `NotOverBridges`) as `NotOver.app`. Use it to automate bottle setup, inspect PE binaries, diagnose crashes, or batch-launch games from Terminal.

For complete flag tables, see [CLI_REFERENCE.md](../CLI_REFERENCE.md).

---

## 1. Enable `notover` in Terminal

Symlink the binary embedded inside `NotOver.app`:

```zsh
mkdir -p ~/.local/bin
ln -sf /Applications/NotOver.app/Contents/MacOS/notover ~/.local/bin/notover
notover help
```

---

## 2. First-Time Health Check

Confirm your Mac architecture, Engine Bundle signatures, Hardened Runtime JIT entitlements, template `Z:\` quarantine, and self-test harness:

```zsh
notover doctor --self-test
```

If macOS flags modified engine signatures, repair them against the bundled entitlements plist:

```zsh
notover doctor --fix-signatures --self-test
```

---

## 3. Inspect a Windows Binary Before Launching

```zsh
notover inspect "/path/to/game.exe"
```

Pass `--json` for machine-readable `PEMetadata` output (machine type, subsystem, alignment, imported graphics APIs, runtime tags such as `steamstub_drm` or `kernel_anticheat_unsupported`).

---

## 4. Common End-to-End Workflows

### Add an Already-Installed Game (Including External SSDs)

```zsh
notover game add --title "Genshin Impact - SSD" --exe "/Volumes/JellySSD/Genshin Impact game/GenshinImpact.exe"
notover game list
notover run "Genshin Impact - SSD" --metal-hud
```

### Tune Retina 2x Scaling & Window Sync on a Bottle

```zsh
notover bottle list
notover bottle config <bottle-uuid> --retina true --dpi 192 --sync msync --apply
```

### Run Multi-Setup Installers (Inno / GOG / Standard `.exe`)

```zsh
# Native fast unpack for GOG / Inno Setup packs with sibling DLC setups:
notover install ~/Downloads/setup_base.exe --auto-sequence --innoextract --title "My Game" --auto-add

# Or execute standard Wine installer with live debug tracing:
notover install ~/Downloads/GameInstaller.exe --name "MyGame Bottle" --trace --auto-add
```

### Capture Crash Diagnostics or Time-Bounded Smoke Runs

```zsh
notover run "My Game" --trace --timeout 60 --record-benchmark
```

Every `notover run` writes a full session log to `~/Library/Application Support/NotOver/Logs/`.

### Create `.app` Launchers & `.notover` Bundles from CLI

```zsh
notover export-app "My Game" --out /Applications/Games
notover export-recipe "My Game" --out ~/Desktop/MyGame.notover --include-installer --auto-sequence
```

### Clean Global Shader Caches

```zsh
notover vault status
notover vault purge
```
