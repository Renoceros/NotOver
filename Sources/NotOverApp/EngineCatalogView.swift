import SwiftUI
import NotOverCore
import NotOverModels

struct EngineCatalogView: View {
    @Environment(\.dismiss) private var dismiss
    @Bindable var store: AppStore

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            EngineCatalogContent(store: store)

            HStack {
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .help("Close the Engine Catalog sheet")
            }
        }
        .padding(24)
        .frame(width: 620)
    }
}

/// Reusable engine catalog and Steam Play compatibility registration content.
struct EngineCatalogContent: View {
    @Bindable var store: AppStore
    @State private var catalogURLText: String = "https://github.com/Renoceros/NotOver/releases/latest/download/engine-catalog.json"

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("FOSS Engine Catalog & Steam Play")
                    .font(.title3.bold())
                Spacer()
                Button("Register in Steam Play") {
                    store.registerSteamCompatibilityTool()
                }
                .controlSize(.small)
                .help("Registers NotOver in ~/Library/Application Support/Steam/compatibilitytools.d/NotOver")
            }

            GroupBox("Installed FOSS Engine Bundles (\(store.engines.count))") {
                if store.engines.isEmpty {
                    Text("No engine bundles installed in ~/Library/Application Support/NotOver/Engines/.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(store.engines) { item in
                            HStack(alignment: .top, spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.manifest.engineId)
                                        .font(.caption.monospaced().bold())
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    let dxmtVersion = item.manifest.components.graphicsTranslators.dxmt?.version ?? "none"
                                    let vkd3dVersion = item.manifest.components.graphicsTranslators.vkd3dProton?.version ?? "none"
                                    Text("Wine \(item.manifest.components.wine.version) · \(item.manifest.translationProfile.rawValue) · DXMT \(dxmtVersion) · vkd3d \(vkd3dVersion)")
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                        .truncationMode(.tail)
                                }
                                Spacer()
                                Text("Verified")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.green.opacity(0.15), in: Capsule())
                                    .foregroundStyle(.green)
                                    .fixedSize()
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                }
            }

            GroupBox("Remote / Local Checksummed Engine Catalog (.tar.zst)") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        TextField("Catalog JSON URL (https:// or file://)", text: $catalogURLText)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption.monospaced())
                            .help("HTTPS or local file:// URL pointing to a NotOver engine-catalog.json index")
                        Button("Fetch Catalog") {
                            store.fetchEngineCatalog(from: catalogURLText)
                        }
                        .fixedSize()
                        .disabled(store.isBusy)
                        .help("Load available checksummed FOSS Engine Bundles from the specified catalog URL")
                    }

                    if store.catalogEntries.isEmpty {
                        Text("Fetch a signed/SHA-256 engine catalog JSON to install or A/B test additional engine releases.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(store.catalogEntries) { entry in
                                    let alreadyInstalled = store.engines.contains(where: { $0.id == entry.engineId })
                                    HStack(spacing: 12) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text("\(entry.displayName) (\(entry.engineId))")
                                                .font(.caption.monospaced().bold())
                                                .lineLimit(1)
                                                .truncationMode(.middle)
                                            Text("v\(entry.version) · \(entry.translationProfile.rawValue) · SHA-256: \(entry.sha256.prefix(12))...")
                                                .font(.caption2.monospaced())
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                                .truncationMode(.tail)
                                        }
                                        Spacer()
                                        if alreadyInstalled {
                                            Text("Installed")
                                                .font(.caption2.weight(.semibold))
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 3)
                                                .background(Color.green.opacity(0.15), in: Capsule())
                                                .foregroundStyle(.green)
                                                .fixedSize()
                                        } else {
                                            Button("Install") {
                                                store.installCatalogEngine(entry)
                                            }
                                            .controlSize(.small)
                                            .fixedSize()
                                            .disabled(store.isBusy)
                                            .help("Download, verify SHA-256 checksum, and install \(entry.displayName)")
                                        }
                                    }
                                }
                            }
                        }
                        .frame(maxHeight: 180)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
            }
        }
    }
}
