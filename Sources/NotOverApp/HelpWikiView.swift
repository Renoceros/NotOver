import AppKit
import SwiftUI

enum HelpTopic: String, CaseIterable, Identifiable {
    case gettingStarted = "Getting Started"
    case guiGuide = "GUI, Icons & Shortcuts"
    case cliReference = "CLI Reference"
    case enginesAndGraphics = "Bottles, Engines & Graphics"
    case troubleshooting = "Troubleshooting & FAQ"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .gettingStarted: return "sparkles"
        case .guiGuide: return "square.grid.2x2"
        case .cliReference: return "terminal"
        case .enginesAndGraphics: return "cpu"
        case .troubleshooting: return "wrench.and.screwdriver"
        }
    }
}

/// Native in-app Help & Wiki window covering Regular/Advanced GUI workflows and the complete `notover` CLI.
struct HelpWikiView: View {
    @Binding var selectedTopic: HelpTopic
    @State private var copiedSnippet: String?

    var body: some View {
        NavigationSplitView {
            List(HelpTopic.allCases, selection: $selectedTopic) { topic in
                Label(topic.rawValue, systemImage: topic.systemImage)
                    .tag(topic)
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 225, max: 260)
            .safeAreaInset(edge: .bottom) {
                VStack(alignment: .leading, spacing: 6) {
                    Divider()
                    if let wikiURL = URL(string: "https://github.com/Renoceros/NotOver/wiki") {
                        Link(destination: wikiURL) {
                            Label("GitHub Wiki", systemImage: "arrow.up.right.square")
                                .font(.caption)
                        }
                    }
                    if let cliDocsURL = URL(string: "https://github.com/Renoceros/NotOver/blob/main/documentation/CLI_REFERENCE.md") {
                        Link(destination: cliDocsURL) {
                            Label("CLI Docs Online", systemImage: "doc.text")
                                .font(.caption)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    topicContent
                }
                .padding(24)
                .frame(maxWidth: 760, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .frame(minWidth: 780, minHeight: 540)
    }

    @ViewBuilder
    private var topicContent: some View {
        switch selectedTopic {
        case .gettingStarted:
            HelpSectionHeader(
                title: "Welcome to NotOver",
                subtitle: "Zero-VM, 100% open-source Windows game orchestrator for Apple Silicon macOS."
            )
            HelpCard(title: "How NotOver Runs Windows Games") {
                HelpBullet("Executes directly in macOS arm64 user-space without booting a Linux VM.")
                HelpBullet("Uses Wine 11.23 ARM64EC + FEX-darwin as the primary runtime, keeping DXMT and KosmicKrisp native arm64.")
                HelpBullet("Isolates each title in an APFS copy-on-write bottle (~0 MB initial overhead) with Z:\\ hidden by default.")
                HelpBullet("Regular Mode keeps the library simple; toggle Advanced Mode (Cmd+,) for Bottles & Engines, PE inspection, and live logs.")
            }
            HelpCard(title: "Quick Ways to Add a Game") {
                HelpBullet("Add Game (+): Pick an existing .exe anywhere on your Mac or external APFS/exFAT SSD.")
                HelpBullet("Run Installer: Execute single or multi-part setups (auto-ordered Base -> DLC) or extract Inno/GOG packs via innoextract.")
                HelpBullet("Steam Depot: Fetch Windows Steam depots via DepotDownloader QR scan without installing macOS Steam in Wine.")
                HelpBullet("Import .notover: Drop a shared .notover archive or recipe to recreate a bottle automatically.")
            }

        case .guiGuide:
            HelpSectionHeader(
                title: "GUI, Icons & .app Shortcuts",
                subtitle: "Library navigation, square icon discovery, .app shortcuts, and safe removal."
            )
            HelpCard(title: "Library Navigation & Filtering") {
                HelpBullet("Press Cmd+F in the Games library to jump to the inline Search pill.")
                HelpBullet("Use Playing or Verified filter chips when active without shifting the top window toolbar.")
                HelpBullet("Press Cmd+R at any time to reload bottles, games, icon discovery, and exported .app shortcut status.")
            }
            HelpCard(title: "Game Icons & Customization") {
                HelpBullet("Open a game card's '...' menu -> Edit Title, Icon & Launch... to customize title, args, or artwork.")
                HelpBullet("NotOver automatically extracts embedded PE icons (.rsrc RT_GROUP_ICON) and scans the game folder for square images.")
                HelpBullet("Select any thumbnail under Found in Game Folder & Executable or click Choose Image... for a custom file.")
            }
            HelpCard(title: "QoL Settings (Standard & Advanced View)") {
                HelpBullet("Adjust per-bottle Mouse Sensitivity (0.2x - 3.0x) without altering macOS cursor speed, with options for Captured Camera Only and Linear Mouse (no acceleration).")
                HelpBullet("Toggle Apple's Metal Performance HUD, Cap FPS (30/60/90/120 via DXMT/DXVK), or enable Force SDR on XDR screens.")
                HelpBullet("Multi-monitor: Choose which display games open on (Follow NotOver/Cursor, macOS Primary, or a specific display) and move fullscreen or borderless games between monitors with Opt+Cmd+Drag or Window -> Move to Next Display (Cmd+Opt+Ctrl+M).")
                HelpBullet("Control Window Mode (App Default, Exclusive Display Fullscreen, or Virtual Desktop) and Retina 2x HiDPI crispness directly in Game Details.")
            }
            HelpCard(title: "Standalone .app Shortcuts & Safe Deletion") {
                HelpBullet("Export .app Shortcut... places a native launcher bundle into /Applications/Games (or ~/Applications/Games).")
                HelpBullet("When present, menus expose Re-export .app Shortcut..., Reveal .app Shortcut, and Remove .app Shortcut.")
                HelpBullet("Removing a game always asks whether to keep the APFS bottle & installed files or delete an unshared bottle.")
            }

        case .cliReference:
            HelpSectionHeader(
                title: "notover CLI Reference",
                subtitle: "Scriptable Terminal interface sharing all core actors with NotOver.app."
            )
            HelpCard(title: "1. Add notover to PATH") {
                CodeSnippetCard(
                    code: "mkdir -p ~/.local/bin && ln -sf /Applications/NotOver.app/Contents/MacOS/notover ~/.local/bin/notover",
                    copiedSnippet: $copiedSnippet
                )
            }
            HelpCard(title: "2. Core Commands") {
                CLIEntryRow(cmd: "notover doctor [--fix-signatures] [--self-test] [--engine <id>]", desc: "Check host arm64, codesign JIT entitlements, Z:\\ quarantine, and run notover_test.exe.")
                CLIEntryRow(cmd: "notover inspect <path-to-exe> [--json]", desc: "Inspect PE32/PE32+ headers, imported graphics APIs, runtime tags, and auto route.")
                CLIEntryRow(cmd: "notover engine list", desc: "List installed FOSS Engine Bundles and translation profiles.")
                CLIEntryRow(cmd: "notover bottle list | create | config | delete", desc: "Provision APFS CoW bottles and configure Retina/DPI, Windows version, sync mode (--apply).")
                CLIEntryRow(cmd: "notover verb list | install <verb-id> --bottle <uuid>", desc: "Install built-in verbs: vcrun2022_x64, vcrun2022_x86, vcrun2013_x64, steam_client.")
                CLIEntryRow(cmd: "notover vault status | purge", desc: "Inspect size of global ShaderVault or clear cached compiled shaders.")
                CLIEntryRow(cmd: "notover game list | add | delete", desc: "Register, list, or unregister game profiles without deleting bottles.")
                CLIEntryRow(cmd: "notover install <setup.exe...> [--auto-sequence] [--innoextract] [--auto-add] [--trace]", desc: "Run single or multi-setup installers inside a bottle and auto-rank installed .exe files.")
                CLIEntryRow(cmd: "notover run <uuid-or-title> [--metal-hud] [--backend <id>] [--icd <id>] [--trace] [--timeout <s >] [--record-benchmark]", desc: "Launch game with optional live trace logging, Metal HUD, and benchmark recording.")
                CLIEntryRow(cmd: "notover export-app <uuid-or-title> [--out <dir>]", desc: "Export standalone <Game>.app launcher into /Applications/Games or ~/Applications/Games.")
                CLIEntryRow(cmd: "notover export-recipe <uuid-or-title> --out <file.notover> [--include-installer] [--installer <path>]", desc: "Export shareable .notover recipe or multi-installer bundle.")
                CLIEntryRow(cmd: "notover steam list | install <appid> [--qr | --user <name>] | register-compat-tool", desc: "Discover local Steam apps, fetch Windows depots via QR, or register Steam Play compatibility tool.")
            }
            HelpCard(title: "3. Common Terminal Recipes") {
                CodeSnippetCard(
                    code: "notover doctor --self-test\nnotover install ~/Downloads/setup_game.exe --auto-sequence --innoextract --auto-add\nnotover bottle config <bottle-uuid> --retina true --dpi 192 --apply\nnotover run \"My Game\" --metal-hud --trace",
                    copiedSnippet: $copiedSnippet
                )
            }

        case .enginesAndGraphics:
            HelpSectionHeader(
                title: "Bottles, Engines & Graphics Routing",
                subtitle: "Enable Advanced Mode (Cmd+,) to tune APFS bottles, backends, DPI, and verbs."
            )
            HelpCard(title: "Engine Bundles") {
                HelpBullet("wine-11.23-arm64ec-fex-r1 (arm64ec-fex): Primary post-Rosetta engine running Wine, DXMT, and KosmicKrisp as native arm64.")
                HelpBullet("wine-11.21-osx64-r1 (osx64): Optional fallback for 32-bit i386 titles that require low-4GB allocation under Rosetta 2.")
            }
            HelpCard(title: "Graphics Backends") {
                HelpBullet("dxmt_d3d11: 1-hop D3D10/11 -> Metal 4 with optional MetalFX spatial scaling (1.0x - 2.0x).")
                HelpBullet("dxvk_d3d9 / d9mt_d3d9: D3D8/9 translation via KosmicKrisp Vulkan or 1-hop Metal.")
                HelpBullet("vkd3d_proton_d3d12: DirectX 12 pipeline (currently awaiting Mesa KosmicKrisp extension support, Issue #9).")
                HelpBullet("gdi_software: Win32 installers and 2D software apps.")
            }

        case .troubleshooting:
            HelpSectionHeader(
                title: "Troubleshooting & FAQ",
                subtitle: "Diagnosing external drives, crashes, DRM, and Wine shutdown."
            )
            HelpCard(title: "Common Issues") {
                HelpBullet("External SSD 'path does not exist': Enable External Drive Access (/Volumes) for that bottle in Advanced Mode -> Bottles & Engines -> Configure...")
                HelpBullet("Exit code 53 (SteamStub .bind DRM): Install the steam_client verb in Bottle Settings.")
                HelpBullet("32-bit Unity crash under arm64ec-fex: Switch the bottle's engine to wine-11.21-osx64-r1 in Bottle Settings.")
                HelpBullet("Hung Wine process: Click Stop on the card or Force Kill Wine Processes in Advanced Mode without deleting your bottle.")
                HelpBullet("Runtime logs location: ~/Library/Application Support/NotOver/Logs/ (CLI) or Console & Tools tab (GUI).")
            }
        }
    }
}

private struct HelpSectionHeader: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.title2.bold())
            Text(subtitle)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}

private struct HelpCard<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
            VStack(alignment: .leading, spacing: 7) {
                content()
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.primary.opacity(0.09), lineWidth: 1)
        )
    }
}

private struct HelpBullet: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text("•")
                .foregroundStyle(Color.accentColor)
                .fontWeight(.bold)
            Text(text)
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct CLIEntryRow: View {
    let cmd: String
    let desc: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(cmd)
                .font(.caption.monospaced().weight(.semibold))
                .textSelection(.enabled)
            Text(desc)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 3)
    }
}

private struct CodeSnippetCard: View {
    let code: String
    @Binding var copiedSnippet: String?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                Text(code)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.92))
                    .textSelection(.enabled)
            }
            Button(copiedSnippet == code ? "Copied" : "Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(code, forType: .string)
                copiedSnippet = code
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                    if copiedSnippet == code {
                        copiedSnippet = nil
                    }
                }
            }
            .controlSize(.mini)
        }
        .padding(12)
        .background(Color(red: 0.05, green: 0.06, blue: 0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}
