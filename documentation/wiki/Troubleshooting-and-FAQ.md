# Troubleshooting & FAQ

---

## 1. Where are runtime logs stored?

Each CLI `notover run` invocation writes a timestamped log file under:

```text
~/Library/Application Support/NotOver/Logs/
```

In **NotOver.app**, enable **Advanced Mode** (`Cmd+,`) and open **Console & Tools** to filter live `Supervisor`, `Stdout`, and `Stderr` streams, drag-and-drop any `.exe` to inspect PE headers, or run **Run test.exe Self-Test**.

---

## 2. Game fails to find files on a portable SSD (`\?\unix\Volumes\...`)

Isolated bottles hide host directories outside `drive_c` and the primary game folder.
1. Enable **Advanced Mode** (`Cmd+,`).
2. Open **Bottles & Engines -> Configure...** (or Bottle Settings from the game card).
3. Enable external drive access for `/Volumes`, save, and relaunch.
4. For exFAT/APFS volumes, verify standard macOS read/write permissions; read-only NTFS volumes must be copied to an APFS/exFAT drive if a game needs write access.

---

## 3. Game stops or crashes during startup (`c0000005` / `exit=53` / anti-cheat)

- **SteamStub DRM (`exit=53`):** Executables with a Valve `.bind` section require active Steam context. Install the `steam_client` verb in Bottle Settings (or via `notover verb install steam_client --bottle <uuid>`).
- **32-bit `i386` titles under `arm64ec-fex`:** Stock macOS SIP restricts low-4GB allocations needed by some 32-bit `WoW64` runtimes. Switch that bottle's engine to `wine-11.21-osx64-r1` under **Bottles & Engines -> Configure...**.
- **Async network `WinHTTP` crashes:** Fixed cleanly via NotOver's custom `winhttp` cancel/close patch (`TASK-613`); click **Reload** (`Cmd+R`) or switch/refresh engines so `stageEngineRuntimeDLLs` syncs the patched `winhttp.dll`.
- **DirectX 12 (`D3D12CreateDevice` error):** Currently blocked pending Mesa `KosmicKrisp` Vulkan extensions (`VK_EXT_transform_feedback` and `VK_EXT_dynamic_rendering_unused_attachments`, tracked in Issue `#9`). Try passing `-dx11` in **Edit -> Launch Args** if the game supports DirectX 11 fallback.
- **Kernel Anti-Cheat:** Drivers such as Vanguard, kernel BattlEye, or kernel EasyAntiCheat cannot run in user-space Wine and are permanently out of scope. If a title triggers a false-positive PE heuristic marker, **Edit** offers an explicit unsupported override toggle (`NOTOVER_ALLOW_UNSUPPORTED_ANTICHEAT=1`).

---

## 4. Game icon is missing or wrong

Open the game card `...` menu -> **Edit Title, Icon & Launch...**. Wait a moment for **Found in Game Folder & Executable** to populate square artwork found near the executable and embedded PE `.rsrc` icons, click one to preview, and save — or click **Choose Image...** to pick any custom image.

---

## 5. How do I stop a hung Wine process without deleting my bottle?

- In **Regular Mode** or **Advanced Mode**, click **Stop** on the game card or hero banner (waits for clean `wineserver -k` and process-group teardown).
- In **Advanced Mode**, click **Force Kill Wine Processes** from the card menu or **Force Kill** under **Bottles & Engines**.
- Clicking **Remove Game...** always asks before deleting files: choose **Remove from Library Only** to preserve your bottle and installed game files.

---

## 6. macOS Gatekeeper or Notarization questions

Developer ID signed releases (`0.5.0+`) can run outside Developer builds without triggering quarantine prompts once notarized. If `notover doctor` reports missing ad-hoc JIT entitlements on a locally built Engine Bundle, run `notover doctor --fix-signatures`.
