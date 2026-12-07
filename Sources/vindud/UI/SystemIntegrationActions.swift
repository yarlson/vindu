import Foundation
import VinduDaemonSupport

/// Shared system-integration operations for Onboarding and Settings models.
@MainActor
protocol SystemIntegrationControlling: AnyObject {
    var loginItemManager: LoginItemManaging { get }
    var cliInstaller: CLISymlinkInstaller { get }
    var bundledCLIPath: () -> String? { get }
    var loginItemStatus: LoginItemStatus { get set }
    var cliStatus: CLISymlinkStatus { get set }
    var statusMessage: String? { get set }
    var errorMessage: String? { get set }
    var cliInstallSuccessFormat: (String) -> String { get }
}

extension SystemIntegrationControlling {
    func setLoginItemEnabled(_ enabled: Bool) {
        errorMessage = nil
        do {
            try loginItemManager.setEnabled(enabled)
        } catch {
            errorMessage = "Could not update Login Item: \(error.localizedDescription)"
        }
        loginItemStatus = loginItemManager.status
    }

    func openLoginItemsSettings() {
        loginItemManager.openSystemSettings()
    }

    func installCLISymlink() {
        errorMessage = nil
        guard let target = bundledCLIPath() else {
            errorMessage = "Bundled vinductl binary was not found in this app."
            return
        }
        do {
            let linkPath = try cliInstaller.install(bundledCLIPath: target)
            cliStatus = cliInstaller.status(bundledCLIPath: target)
            statusMessage = cliInstallSuccessFormat(linkPath)
        } catch {
            errorMessage = "\(error)"
        }
    }
}
