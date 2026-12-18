import Foundation
import Observation
import Sparkle

@MainActor
@Observable
final class UpdateController: NSObject, SPUUpdaterDelegate {
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    private(set) var available: String?
    private(set) var isReady = false
    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var readiness: NSKeyValueObservation?
    @ObservationIgnored private weak var model: AppModel?

    func monitor(_ model: AppModel) async {
        // Bare SwiftPM executables have neither a feed nor a replaceable app bundle.
        guard Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil else { return }
        if controller == nil {
            self.model = model
            controller = SPUStandardUpdaterController(
                startingUpdater: true, updaterDelegate: self, userDriverDelegate: nil
            )
            readiness = controller?.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] _, value in
                let ready = value.newValue == true
                Task { @MainActor in self?.isReady = ready }
            }
        }
        guard let updater = controller?.updater else { return }
        do {
            try await Task.sleep(for: .seconds(5))
            while !Task.isCancelled {
                // Probes only update the sidebar. Sparkle presents UI on an explicit click.
                if !updater.sessionInProgress { updater.checkForUpdateInformation() }
                try await Task.sleep(for: .seconds(6 * 60 * 60))
            }
        } catch { return }
    }

    func checkNow() {
        guard let updater = controller?.updater, updater.canCheckForUpdates,
              model?.processingFiles == false else { return }
        updater.checkForUpdates()
    }

    func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        available = item.displayVersionString
    }

    func updaterDidNotFindUpdate(_ updater: SPUUpdater, error: Error) {
        available = nil
    }

    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
                 untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        guard model?.processingFiles == true else { return false }
        Task { @MainActor in
            while model?.processingFiles == true { try? await Task.sleep(for: .seconds(1)) }
            installHandler()
        }
        return true
    }
}
