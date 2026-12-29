import HostCore
import SwiftUI

/// Takes a new person from the first launch to their Mac's screen on their iPhone.
struct WelcomeView: View {
    let capturer: ScreenCapturer
    let host: PhoneHost
    @Bindable var login: LoginItem
    let finish: () -> Void
    let setUpTailscale: () -> Void
    let showGuide: () -> Void
    let close: () -> Void
    @State var step: WelcomeStep
    @State private var hasAsked = false
    @State private var couldNotReopen = false

    var body: some View {
        SetupPage(
            step: step.rawValue + 1, count: WelcomeStep.allCases.count, title: title,
            back: WelcomeStep(rawValue: step.rawValue - 1).map { before in { step = before } }
        ) {
            switch step {
            case .screen: screen
            case .control: control
            case .login: atLogin
            case .connect: connect
            }
        } buttons: {
            switch step {
            case .screen: screenButtons
            case .control: controlButtons
            case .login: next
            case .connect: connectButtons
            }
        }
        .alert("Thumbdesk could not reopen itself", isPresented: $couldNotReopen) {
        } message: {
            Text("Quit Thumbdesk from the menu bar, then open it again.")
        }
        .onChange(of: step, initial: true) { old, new in
            hasAsked = false
            if new == .connect {
                // From here on, the menu has everything.
                finish()
                if !host.isPhoneConnected { host.startPairing() }
            } else if old == .connect {
                host.stopPairing()
            }
        }
        // macOS does not say when a permission changes.
        .task {
            while !Task.isCancelled {
                if step == .screen { capturer.refreshPermission() }
                host.controlPermission.refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var title: String {
        switch step {
        case .screen: "Let Thumbdesk see your screen"
        case .control: "Let your iPhone control this Mac"
        case .login: "Open Thumbdesk at login"
        case .connect: "Connect your iPhone"
        }
    }

    private var next: some View {
        Button("Continue") { step = WelcomeStep(rawValue: step.rawValue + 1) ?? step }
            .keyboardShortcut(.defaultAction)
    }

    // MARK: Screen

    @ViewBuilder private var screen: some View {
        switch capturer.state {
        case .needsPermission:
            Text("Your iPhone shows this Mac’s screen, so macOS asks for your permission first.")
            Text("In System Settings, under Privacy & Security, turn on Thumbdesk for Screen Recording. If macOS offers to quit and reopen Thumbdesk, accept.")
            if hasAsked {
                Text("Already turned on? Quit and reopen Thumbdesk.").foregroundStyle(.secondary)
            }
        case .needsRestart:
            DoneLabel(text: "Screen Recording is on")
            Text("It starts working after Thumbdesk reopens. You continue from here.")
        case .stopped, .starting, .running, .paused, .retrying:
            DoneLabel(text: "Screen Recording is on")
        }
    }

    @ViewBuilder private var screenButtons: some View {
        switch capturer.state {
        case .needsPermission:
            if hasAsked {
                Button("Quit and Reopen", action: reopen)
                Button("Open System Settings") { SystemSettings.open(.screenRecording) }
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Allow…") {
                    hasAsked = true
                    capturer.requestPermission()
                }
                .keyboardShortcut(.defaultAction)
            }
        case .needsRestart:
            Button("Quit and Reopen", action: reopen).keyboardShortcut(.defaultAction)
        case .stopped, .starting, .running, .paused, .retrying: next
        }
    }

    private func reopen() {
        do { try Relauncher.relaunch() } catch { couldNotReopen = true }
    }

    // MARK: Control

    @ViewBuilder private var control: some View {
        if host.controlPermission.isAllowed {
            DoneLabel(text: "Accessibility is on")
            Text("iPhones you add can click, scroll and type on this Mac.")
        } else {
            Text("With this permission, iPhones you add can click, scroll and type on this Mac. Without it, they can only see the screen.")
            Text("In System Settings, under Privacy & Security, turn on Thumbdesk for Accessibility.")
        }
    }

    @ViewBuilder private var controlButtons: some View {
        if host.controlPermission.isAllowed {
            next
        } else {
            Button("Not Now") { step = .login }
            if hasAsked {
                Button("Open System Settings") { SystemSettings.open(.accessibility) }
                    .keyboardShortcut(.defaultAction)
            } else {
                Button("Allow…") {
                    hasAsked = true
                    host.controlPermission.request()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    // MARK: Login

    @ViewBuilder private var atLogin: some View {
        Text("Your iPhone can only connect while Thumbdesk is open.")
        Toggle("Open Thumbdesk at login", isOn: $login.isOn)
        if login.needsApproval {
            Text("Thumbdesk is turned off under Login Items in System Settings.")
            Button("Open Login Items…", action: login.openSystemSettings)
        } else if login.hasFailed {
            Text("macOS could not save this. Try again.").foregroundStyle(.red)
        }
    }

    // MARK: Connect

    @ViewBuilder private var connect: some View {
        ConnectView(host: host, setUpTailscale: setUpTailscale).frame(maxWidth: .infinity)
        if host.isPhoneConnected {
            Text("On your iPhone, bookmark the page or add it to your Home Screen. Thumbdesk stays in the menu bar at the top of this Mac’s screen.")
        }
    }

    @ViewBuilder private var connectButtons: some View {
        if host.isPhoneConnected {
            Button("Continue", action: showGuide).keyboardShortcut(.defaultAction)
        } else {
            Button("Later", action: close)
        }
    }
}
