import Combine
import Foundation
import Observation
import Sparkle

/// Coordinates Sparkle 2 automatic and on-demand application updates when running from NotOver.app.
@MainActor
@Observable
final class UpdateController {
    @ObservationIgnored private let updaterController: SPUStandardUpdaterController?
    @ObservationIgnored private var canCheckCancellable: AnyCancellable?
    @ObservationIgnored private var autoCheckCancellable: AnyCancellable?

    private(set) var canCheckForUpdates = false
    var automaticallyChecksForUpdates: Bool {
        didSet {
            guard let updater = updaterController?.updater,
                  updater.automaticallyChecksForUpdates != automaticallyChecksForUpdates else { return }
            updater.automaticallyChecksForUpdates = automaticallyChecksForUpdates
        }
    }

    var isConfigured: Bool {
        updaterController != nil
    }

    var lastUpdateCheckDate: Date? {
        updaterController?.updater.lastUpdateCheckDate
    }

    init() {
        let isBundled = Bundle.main.bundleURL.pathExtension == "app"
        let feedURL = (Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let publicKey = (Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard isBundled, !feedURL.isEmpty, !publicKey.isEmpty else {
            self.updaterController = nil
            self.automaticallyChecksForUpdates = false
            return
        }

        let controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
        self.updaterController = controller
        self.automaticallyChecksForUpdates = controller.updater.automaticallyChecksForUpdates
        self.canCheckForUpdates = controller.updater.canCheckForUpdates

        canCheckCancellable = controller.updater.publisher(for: \.canCheckForUpdates)
            .receive(on: RunLoop.main)
            .sink { [weak self] available in
                self?.canCheckForUpdates = available
            }

        autoCheckCancellable = controller.updater.publisher(for: \.automaticallyChecksForUpdates)
            .receive(on: RunLoop.main)
            .sink { [weak self] enabled in
                guard let self else { return }
                if self.automaticallyChecksForUpdates != enabled {
                    self.automaticallyChecksForUpdates = enabled
                }
            }
    }

    func checkForUpdates() {
        updaterController?.checkForUpdates(nil)
    }
}
