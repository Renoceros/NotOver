# User Documentation Specification — NotOver

- **Document Status:** `[ACTIVE]`
- **Target Application:** `NotOver.app` and `notover` CLI on Apple Silicon (`arm64`, macOS 26.0+)

---

## Agent & Team Instructions

- Match every menu, button, toggle, and sheet label verbatim to `Sources/NotOverApp/`.
- Write imperative procedures with one action per step and at most 20 words per sentence.
- Use zero emojis and zero vague modifiers forbidden by SW-STE100.

---

## 1. Documentation Audience & Delivery Channels

- **Standard Players:** Read this guide inside the repository (`documentation/04_USER_GUIDE.md`), the [Wiki Home](./wiki/Home.md), and `README.md` to install, import, and play Windows games.
- **Advanced Users & Contributors:** Pair this guide with [documentation/CLI_REFERENCE.md](./CLI_REFERENCE.md), `notover --help`, and [documentation/ENGINE_BUILD_SPEC.md](./ENGINE_BUILD_SPEC.md) to automate workflows and verify Engine Bundles.

---

## 2. System Requirements & Installation

- **Hardware:** Apple Silicon Mac (`M1` through `M5`) running macOS 26.0 or newer on APFS storage.
- **Engine Bundle:** One assembled Engine Bundle installed under `~/Library/Application Support/NotOver/Engines/` (`wine-11.23-arm64ec-fex-r1` primary `arm64ec-fex` or `wine-11.21-osx64-r1` diagnostic fallback).

### Procedure 2.1: Install and Verify NotOver
1. Open `NotOver-<version>.dmg` and drag `NotOver.app` into `/Applications`.
2. Open `NotOver.app` from `/Applications`.
3. Press `Cmd+,` to open **Settings** if you need developer controls, otherwise remain in **Standard Mode**.
4. Verify your Engine Bundle health in Terminal by running `notover doctor`.

---

## 3. Core User Procedures (How-To Guides)

### Procedure 3.1: Add and Launch a Windows Executable
1. Click **Add Game** (`+`) in the `NotOver.app` toolbar.
2. Select the target `.exe` file on your local disk or APFS/exFAT volume.
3. Review the auto-detected game title, engine, and graphics route, then save the profile.
4. Click **Play** on the game card inside the **Games** grid.
5. Click **Stop** on the active card to shut down `wineserver` cleanly when finished.

### Procedure 3.2: Run Single or Multi-Setup Installers (`Run Installer`)
1. Click **Run Installer** in the toolbar.
2. Click **Select Setup(s)...** and choose one or more installer `.exe` or `.msi` files.
3. Click **Include & Auto-Sequence** if `NotOver` detects a sibling expansion or base setup in the same folder.
4. Click **Extract Directly** (for Inno Setup / GOG packs with `.bin` chunks) or **Run Installer**.
5. Select the discovered game executable inside `drive_c` and click **Add to Library**.

### Procedure 3.3: Share or Import a `.notover` Game Bundle
1. Open the game card menu (`...`) and select **Share / Export .notover...**.
2. Choose **Installer Setup**, select one or more setup `.exe`/`.msi` files (auto-ordered `Base -> DLC`), or export recipe-only.
3. Click **Export .notover File...** and save the archive (`> 4 GiB` multi-part `.bin` payloads are supported).
4. On the receiving Mac, click **Import .notover**, select the archive, and click **Import & Setup**.

### Procedure 3.4: Export or Remove a Standalone `.app` Shortcut
1. Open the game card menu (`...`) and select **Export .app Shortcut...**.
2. Choose `/Applications/Games` (default when writable) or `~/Applications/Games` and confirm **Export**.
3. Wait for `NotOver` to generate `<Game>.app` with `AppIcon.icns` and reveal it in Finder.
4. Double-click `<Game>.app` from Finder, Spotlight, or **Games** to launch the title directly.
5. To uninstall the shortcut without touching the bottle, choose **Remove .app Shortcut** from the card menu or Inspector **Share** menu.

### Procedure 3.5: Enable Advanced Mode and Run `test.exe` Diagnostics
1. Press `Cmd+,` or open **NotOver -> Settings...**.
2. Toggle **Advanced Mode** on.
3. Select **Console & Tools** in the top tab bar.
4. Click **Run test.exe Self-Test** to verify Win32 windowing, `DXMT` Metal 4 rendering, and `Z:\` quarantine.
5. Select **Bottles & Engines** to manage Engine Bundles, external drive permissions, DXMT/MetalFX sliders, or Shader Vault caches.

---

## 4. Warnings, Privacy & Quotas (User-Facing)

- **Host Filesystem Sandboxing (`Z:\` Quarantine):** New bottles hide `Z:\` (`/`). Map game directories through `G:\` or enable external drive access per bottle only when required.
- **Deleting a Bottle vs. Removing a Game:** Removing a game card prompts whether to keep or delete its bottle. Deleting a bottle permanently removes everything inside `drive_c/`.
- **Telemetry & Network Access:** `NotOver` sends zero usage analytics. Network connections occur only when fetching Steam depots, Downloading an Engine Bundle, or running an online game.
- **Kernel Anti-Cheat & DX12 Limits:** Games requiring Windows kernel anti-cheat drivers will not launch. DirectX 12 titles remain blocked until Issue `#9` resolves missing `KosmicKrisp` Vulkan extensions.

---

## 5. Troubleshooting Table

| Symptom | Likely Cause | Resolution |
| :--- | :--- | :--- |
| App displays "Stopping..." briefly after clicking **Stop**. | `WineProcessSupervisor` is flushing `wineserver -k` and child PGID processes. | Wait up to 5 seconds. In **Advanced Mode**, select **Force Kill Wine Processes** if a helper hangs. |
| Game says external SSD path does not exist. | Bottle lacks `/Volumes` mapping inside `dosdevices/`. | Enable external drive access for that bottle under **Bottles & Engines** (`Advanced Mode`). |
| `d3d12` or DX12 game fails to initialize GPU. | `KosmicKrisp` lacks `VK_EXT_transform_feedback` and `VK_EXT_dynamic_rendering_unused_attachments`. | Wait for Milestone 3 (`#9`) or check whether the title supports a `-dx11` launch flag. |
| 32-bit `i386` Unity 2017 game crashes on startup under `arm64ec-fex`. | Stock macOS SIP restricts low-4GB allocation without `cross-architecture-support`. | Switch that bottle to `wine-11.21-osx64-r1` diagnostic fallback under **Advanced Mode -> Bottles & Engines**. |
| First-run shaders hitch slightly on launch. | Cold `ShaderVault` Metal pipeline compilation on first draw. | Allow initial frame compilation to complete; subsequent runs reuse `ShaderVault` binaries. |
