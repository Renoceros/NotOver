# Third-Party Notices

NotOver is 100% open-source software and orchestrates the following upstream open-source projects without proprietary blobs, hypervisors, or guest OS virtual machines.

| Component | License | Upstream Repository | Role in NotOver |
| :--- | :--- | :--- | :--- |
| **Wine** (macOS / arm64ec) | LGPL-2.1-or-later | https://gitlab.winehq.org/wine/wine | Win32 ABI, Mach/POSIX syscall translation, `winemac.drv`, `winegstreamer` |
| **FEX-darwin** | MIT | https://github.com/FEX-Emu/FEX | User-space x86_64/i386 -> ARM64EC JIT (`libwow64fex.dll`, `libarm64ecfex.dll`) |
| **DXMT** | MIT | https://github.com/3Shain/dxmt | 1-hop Direct3D 11 / D3D10.1 / DXGI -> Metal 4 translation |
| **DXVK** | Zlib | https://github.com/doitsujin/dxvk | Direct3D 8 / 9 -> Vulkan 1.4 translation |
| **vkd3d-proton** | LGPL-2.1-only | https://github.com/HansKristian-Work/vkd3d-proton | Direct3D 12 -> Vulkan 1.4 translation |
| **Mesa KosmicKrisp** (`kosmickrisp-dxvk`) | MIT | https://github.com/Gcenx/kosmickrisp-dxvk | Vulkan 1.4 ICD -> Apple Metal 4 driver |
| **GStreamer** | LGPL-2.1-or-later | https://gstreamer.freedesktop.org | `mfplat` / `winegstreamer` media codecs (`applemedia` VideoToolbox) |
| **DepotDownloader** | GPL-2.0-only | https://github.com/SteamRE/DepotDownloader | Native `arm64` Windows Steam depot fetcher (`-os windows -qr`) |
| **llvm-mingw** | ISC | https://github.com/mstorsjo/llvm-mingw | Cross-compiler for synthetic Win32 probes and `NotOverSteamShim` |

All Wine bottles maintain strict `Z:\` quarantine (`dosdevices/z:` removed) and map only the scoped game directory onto `G:\`.
