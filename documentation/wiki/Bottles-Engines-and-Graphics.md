# Bottles, Engines & Graphics Routing

Enable **Advanced Mode** (`Cmd+,`) in `NotOver.app` to inspect and customize engines, APFS bottles, DPI presets, graphics backends, and live memory/FPS telemetry.

---

## 1. Engine Bundles

`NotOver` stores self-contained, verified FOSS Engine Bundles under `~/Library/Application Support/NotOver/Engines/`:

| Engine ID | Translation Profile | Primary Use |
| :--- | :--- | :--- |
| `wine-11.23-arm64ec-fex-r1` | `arm64ec-fex` | Default post-Rosetta engine. Wine, DXMT, and KosmicKrisp run natively as `arm64`; `FEX-darwin` JIT-translates guest x86_64 code. |
| `wine-11.21-osx64-r1` | `osx64` (Rosetta 2) | Optional diagnostic fallback on macOS 27 for 32-bit `i386` titles restricted by low-4GB virtual memory limits on stock SIP. |

Under **Bottles & Engines**, you can also fetch SHA-256 checksummed catalogs (`engine-catalog.json`) to install or test updated engine releases side-by-side without recreating bottles.

---

## 2. Isolated APFS Bottles

- **Copy-on-Write Provisioning:** New bottles clone a pre-initialized Golden Template Prefix via `clonefile(2)` in milliseconds with near-zero initial disk overhead.
- **`Z:\` Quarantine & `G:\` Mapping:** Root filesystem `Z:\` (`dosdevices/z:`) is stripped by default so Windows binaries cannot browse your Mac home directory. When launching an executable outside `drive_c`, `NotOver` automatically scopes `G:\` to that game's directory (and `E:\` if inside `/Volumes/<Drive>`).
- **External SSD Permissions:** Enable **Allow External Drive Access (`/Volumes`)** inside Bottle Settings (`Configure...`) when a launcher (such as `HoYoPlay`) uses Windows "Find Game" dialogs pointing to a portable drive.
- **HiDPI / Retina Scaling:** Enable **Retina Mode** and set `192 DPI` (`2x`) for crisp native rendering on MacBook displays (`96 DPI` = `1x`, up to `384 DPI`).

---

## 3. Dependency Verbs & Child Process Tracking

Inside **Display & Bottle Settings...**, install verified dependency packages or toggle Steam integration:
- `vcrun2022_x64`, `vcrun2022_x86`, `vcrun2013_x64`
- `steam_client` (stages Wine's Steam bridge / bootstrapper for titles protected by Valve `.bind` SteamStub DRM)

For multi-process launchers (`launcher.exe` spawning a child game binary), `WineProcessSupervisor` tracks active processes inside the bottle's prefix/PGID so clicking **Stop & Reap** terminates the entire tree and exits `wineserver -k` cleanly.

---

## 4. Graphics Backends & Metal 4

`NotOverPE` inspects PE imports and selects a backend automatically (override per game in the Inspector):

| Backend ID | Pipeline Topology | Intended Workloads |
| :--- | :--- | :--- |
| `dxmt_d3d11` | `D3D10/11 -> DXMT -> Metal 4` | Default 1-hop Metal path with optional **MetalFX Spatial Scale** (`1.0x` to `2.0x`). |
| `dxvk_d3d9` | `D3D8/9/10/11 -> DXVK -> Vulkan ICD -> Metal` | DirectX 8/9 titles or D3D11 fallbacks. |
| `d9mt_d3d9` | `D3D9 -> D9MT -> Metal` | Experimental 1-hop D3D9-to-Metal path. |
| `vkd3d_proton_d3d12` | `D3D12 -> vkd3d-proton -> Vulkan 1.4 -> Metal` | DirectX 12 titles (currently blocked on missing KosmicKrisp extensions; Issue `#9`). |
| `winevulkan_passthrough` | `Vulkan -> Vulkan 1.4 ICD -> Metal` | Native Windows Vulkan titles. |
| `zink_opengl` | `OpenGL -> Mesa Zink -> Vulkan 1.4 -> Metal` | Hardware-accelerated OpenGL on Metal. |
| `wined3d_vulkan` | `D3D -> WineD3D -> Vulkan -> Metal` | Compatibility fallback. |
| `gdi_software` | `Win32 GDI / CoreGraphics` | Setup wizards, launchers, and 2D software apps. |

Enable **Metal HUD** per game or via `--metal-hud` to view live FPS, GPU frame time, memory usage, and MetalFX scaling directly on the game surface.
