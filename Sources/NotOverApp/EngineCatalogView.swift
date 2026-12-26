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
                Button {
                    store.registerSteamCompatibilityTool()
                } label: {
                    Label("Register in Steam Play", systemImage: "link.badge.plus")
                }
                .controlSize(.small)
                .help("Registers NotOver in ~/Library/Application Support/Steam/compatibilitytools.d/NotOver")
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("Installed FOSS Engine Bundles (\(store.engines.count))")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)

                if store.engines.isEmpty {
                    Text("No engine bundles installed in ~/Library/Application Support/NotOver/Engines/.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                } else {
                    VStack(spacing: 8) {
                        ForEach(store.engines) { item in
                            let dxmtVersion = item.manifest.components.graphicsTranslators.dxmt?.version ?? "none"
                            let vkd3dVersion = item.manifest.components.graphicsTranslators.vkd3dProton?.version ?? "none"
                            HStack(spacing: 12) {
                                Image(systemName: "gearshape.2.fill")
                                    .font(.title3)
                                    .foregroundStyle(Color.accentColor)
                                    .frame(width: 36, height: 36)
                                    .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                                VStack(alignment: .leading, spacing: 5) {
                                    Text(item.manifest.engineId)
                                        .font(.callout.monospaced().bold())
                                        .lineLimit(1)
                                        .truncationMode(.middle)

                                    HStack(spacing: 6) {
                                        EngineBadge(text: "Wine \(item.manifest.components.wine.version)")
                                        EngineBadge(text: item.manifest.translationProfile.rawValue)
                                        EngineBadge(text: "DXMT \(dxmtVersion)")
                                        EngineBadge(text: "vkd3d \(vkd3dVersion)")
                                    }
                                }

                                Spacer()

                                Label("Verified", systemImage: "checkmark.seal.fill")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.green.opacity(0.15), in: Capsule())
                                    .foregroundStyle(.green)
                                    .fixedSize()
                            }
                            .padding(12)
                            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(Color.primary.opacity(0.09), lineWidth: 1)
                            )
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("Remote / Local Checksummed Engine Catalog (.tar.zst)")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)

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
                                        VStack(alignment: .leading, spacing: 3) {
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
                                    .padding(10)
                                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                            }
                        }
                        .frame(maxHeight: 180)
                    }
                }
                .padding(14)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.primary.opacity(0.09), lineWidth: 1)
                )
            }
        }
    }
}

private struct EngineBadge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.caption2.monospaced())
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Color.primary.opacity(0.06), in: Capsule())
            .foregroundStyle(.secondary)
    }
}
