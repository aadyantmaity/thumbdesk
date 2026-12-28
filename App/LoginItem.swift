import Observation
import ServiceManagement

/// Opens Thumbdesk when the person logs in. macOS keeps the setting, so it is never stored here.
@MainActor
@Observable
final class LoginItem {
    static let turnOnArgument = "--open-at-login"

    private(set) var status = SMAppService.mainApp.status
    private(set) var hasFailed = false

    var isOn: Bool {
        get { status == .enabled }
        set { change(to: newValue) }
    }

    /// It was turned off in System Settings, and only the person can turn it on again there.
    var needsApproval: Bool { status == .requiresApproval }

    func refresh() { status = SMAppService.mainApp.status }

    func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }

    private func change(to isOn: Bool) {
        hasFailed = false
        do {
            if isOn { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            refresh()
            hasFailed = !needsApproval
        }
        refresh()
    }
}
