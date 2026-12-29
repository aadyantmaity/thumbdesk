import AppKit
import HostCore
import SwiftUI

/// Explains how to set up Tailscale, which encrypts everything and reaches the Mac from anywhere.
struct TailscaleView: View {
    let host: PhoneHost
    @Bindable var awake: KeepAwake
    /// Has not seen how to use Thumbdesk yet.
    let isNew: Bool
    let showGuide: () -> Void
    let close: () -> Void
    @State var step = TailscaleStep.mac

    private var isOnMac: Bool { host.tailscaleAddress != nil }

    var body: some View {
        SetupPage(
            step: step.rawValue + 1, count: TailscaleStep.allCases.count, title: title,
            back: TailscaleStep(rawValue: step.rawValue - 1).map { before in { step = before } }
        ) {
            switch step {
            case .mac: mac
            case .phone: phone
            case .signIn: signIn
            case .connect: connect
            }
        } buttons: {
            switch step {
            case .mac: macButtons
            case .phone, .signIn: next
            case .connect:
                if host.isConnectedThroughTailscale {
                    if isNew {
                        Button("Continue", action: showGuide).keyboardShortcut(.defaultAction)
                    } else {
                        Button("Done", action: close).keyboardShortcut(.defaultAction)
                    }
                } else {
                    Button("Later", action: close)
                }
            }
        }
        .onChange(of: step, initial: true) { old, new in
            if new == .connect {
                if isOnMac, !host.isConnectedThroughTailscale { host.startPairing() }
            } else if old == .connect { host.stopPairing() }
        }
        .onChange(of: isOnMac) {
            if step == .connect { isOnMac ? host.startPairing() : host.stopPairing() }
        }
    }

    private var title: String {
        switch step {
        case .mac: "Turn on Tailscale on this Mac"
        case .phone: "Get Tailscale on your iPhone"
        case .signIn: "Sign in on your iPhone"
        case .connect: "Connect your iPhone"
        }
    }

    private var next: some View {
        Button("Continue") { step = TailscaleStep(rawValue: step.rawValue + 1) ?? step }
            .keyboardShortcut(.defaultAction)
    }

    // MARK: Mac

    @ViewBuilder private var mac: some View {
        Text("Tailscale is a separate app that links your iPhone and this Mac privately, at home and away. It encrypts everything between them. It is free for personal use and needs an account.")
        if isOnMac {
            DoneLabel(text: "Tailscale is on")
        } else {
            Text("Install Tailscale, open it and sign in. When macOS asks about a VPN, click Allow.")
            Text("If you clicked Don’t Allow, quit Tailscale and open it again. It asks once more.")
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var macButtons: some View {
        if isOnMac {
            next
        } else if let app = Self.tailscaleApp {
            Button("Open Tailscale") { NSWorkspace.shared.open(app) }
                .keyboardShortcut(.defaultAction)
        } else {
            Button("Download Tailscale") {
                if let page = URL(string: "https://tailscale.com/download/mac") { NSWorkspace.shared.open(page) }
            }
            .keyboardShortcut(.defaultAction)
        }
    }

    /// From its website, or from the App Store.
    private static var tailscaleApp: URL? {
        ["io.tailscale.ipn.macsys", "io.tailscale.ipn.macos"].lazy
            .compactMap(NSWorkspace.shared.urlForApplication(withBundleIdentifier:)).first
    }

    // MARK: iPhone

    @ViewBuilder private var phone: some View {
        Text("Scan this with your iPhone’s camera to open Tailscale in the App Store, then install it.")
        QRCode(
            text: "https://apps.apple.com/app/tailscale/id1470499037",
            label: "QR code for Tailscale in the App Store"
        )
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var signIn: some View {
        Text("Open Tailscale on your iPhone and sign in with the same account as on this Mac.")
        Text("When your iPhone asks to add a VPN, tap Allow. Then check that Tailscale is on.")
        Text("If you tapped Don’t Allow, turn Tailscale on in its app. Your iPhone asks once more. An iPhone uses one VPN at a time, so another VPN turns Tailscale off.")
            .foregroundStyle(.secondary)
    }

    // MARK: Connect

    @ViewBuilder private var connect: some View {
        if isOnMac {
            ConnectView(host: host).frame(maxWidth: .infinity)
        } else {
            Text("Tailscale is off on this Mac. Go back to step 1 to turn it on.")
        }
        if host.isConnectedThroughTailscale {
            Text("Bookmark this page on your iPhone. It works at home and away.")
            Text("Before you leave, plug in your Mac and leave the lid open. Your iPhone can’t wake a sleeping Mac.")
            Toggle("Keep Mac awake while plugged in", isOn: $awake.isOn)
        }
    }
}
