# GUI Guide (`NotOver.app`)

`NotOver.app` separates everyday game launching (**Regular Mode**) from Wine/graphics engineering controls (**Advanced Mode**). Toggle **Advanced Mode** at any time under **NotOver -> Settings...** (`Cmd+,`).

---

## 1. Toolbar & Library Controls

The unified toolbar remains fixed across tabs and provides four core import actions plus refresh (`Cmd+R`):

- **Add Game (`+`):** Browse to an existing `.exe` on disk (local drive, another bottle's `drive_c`, or an external SSD) and register it.
- **Run Installer:** Provision or target a bottle and run one or more Windows installers (`.exe`/`.msi`) with automatic sibling setup sequencing (`Base -> DLC`) and optional native `innoextract` unpacking for Inno/GOG packs.
- **Steam Depot:** Download a Windows Steam depot via open-source `DepotDownloader` QR scan without installing macOS `Steam.app` inside Wine.
- **Import `.notover`:** Drop or open a shared `.notover` archive or `.notover.json` recipe to recreate a game's bottle, settings, verbs, and setups automatically.
- **Reload (`Cmd+R`):** Refresh bottles, game profiles, engine bundles, icon discovery caches, and `.app` shortcuts.

Inside the **Your Games** header bar:
- Press **`Cmd+F`** to focus the inline **Search games...** pill.
- Use filter chips (**All**, **Playing**, **Verified**) when active.

---

## 2. Game Details & QoL Settings

Every game card opens a **Game Details** view showing **Overview**, **Shortcuts & Sharing**, and a **QoL Settings** card (available in both Regular and Advanced Mode):

- **Mouse Sensitivity:** Per-bottle `0.2x – 3.0x` sensitivity slider inside `winemac.drv` without changing macOS cursor speed, with toggles for **Captured camera only** (keeps menus 1:1) and **Linear mouse (no acceleration)** (`MouseSpeed=0`).
- **Multi-Monitor Placement & Dragging:** Choose **Follow NotOver / Cursor** (opens games on the display where NotOver or the launched `.app` started), **macOS Primary Display**, or a specific monitor. Borderless and fullscreen windows can be moved across monitors via **`Opt+Cmd+Drag`** or **`Window -> Move to Next Display`** (`Cmd+Opt+Ctrl+M`).
- **Window Mode & Retina HiDPI:** Switch between **App Default**, **Fullscreen (Capture Display)**, and **Virtual Desktop** (`1280×720`, `1600×900`, `1920×1080`), plus toggle **Retina HiDPI (2x)**.
- **HUD & Frame Rate:** Toggle **Metal Performance HUD** directly in Regular Mode, set **Frame Rate Cap** (`30 / 60 / 90 / 120 FPS` for DXMT & DXVK), **Force SDR**, **VSync**, **Don't float over other apps on Cmd-Tab**, **Mac shortcuts (`⌘=Ctrl, ⌥=Alt`)**, and **Keep display awake while playing**.

---

## 3. Game Customization & Automatic Icon Discovery

Open **Edit Title, Icon & Launch...** from a card's `...` menu, right-click menu, or the game inspector's **Edit** button.

- **Automatic Icon Resolution:** `NotOver` automatically resolves icons in this order:
  1. Saved custom icon image in your profile folder
  2. Steam local `librarycache` artwork (when linked to a Steam AppID)
  3. Exact sibling icon files (`<exe>.ico`, `<exe>.png`, `icon.ico`, `icon.png`)
  4. Embedded Windows `.rsrc` (`RT_GROUP_ICON` / `RT_ICON`) extracted directly from the PE `.exe`
  5. Square images (`>= 32px`, near 1:1 aspect ratio) discovered near the executable or game root folder (for example climbing above `bin/x64/`)
- **In-Sheet Icon Picker:** Open **Edit** to browse a horizontal strip of square images and embedded PE icons found in the game's directory (**Found in Game Folder & Executable**), or click **Choose Image...** to pick any `.png`, `.jpg`, `.icns`, or `.ico` file.
- **Relocate Executable:** Use **From Bottle** or **Browse...** to swap the target `.exe` inside the existing bottle without reinstalling game data.

---

## 4. Standalone `.app` Shortcuts

Create native macOS app bundles for Spotlight, Finder, and **Games**:

1. Choose **Export .app Shortcut...** from a game card menu or inspector **Share** menu.
2. Save into `/Applications/Games` (default when writable) or `~/Applications/Games`.
3. Once created, menus automatically expose **Re-export .app Shortcut...**, **Reveal .app Shortcut**, and **Remove .app Shortcut** (moves the `.app` bundle to Trash while keeping your bottle and game files untouched).

---

## 5. Sharing `.notover` Bundles

Choose **Share / Export .notover...** to package:
- **Recipe Only:** Shares display title, icon, executable path pattern, engine target, Retina DPI, verbs, graphics route, and child-process tracking hints so another Mac pointing to a local/SSD copy gets identical settings.
- **Bundled Installer(s):** Bundles one or multiple installers (with multi-part `.bin` companions up to multi-GiB archives) in ordered setup sequence.

---

## 6. Safe Game Removal

Removing a game opens a confirmation dialog protecting your installed files:
- **Remove from Library Only (Keep Bottle & Files):** Removes the game card while leaving `drive_c/` and bottle configuration intact so you can re-add another executable later.
- **Remove Game & Delete Bottle:** Shown only when no other library entries share that bottle; permanently deletes the bottle directory and moves any exported `.app` shortcuts for that game to Trash.

---

## 7. Software Updates

Packaged builds include Sparkle 2 automatic update checking. Open **NotOver -> Check for Updates...** or configure background checks under **Settings -> Software Updates**.
