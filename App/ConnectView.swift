import AppKit
import HostCore
import SwiftUI

/// Shows the address and the 4-digit code that let a new iPhone in. Leads with Tailscale, because it
/// encrypts everything.
struct ConnectView: View {
    let host: PhoneHost
    /// Without it, this is part of the Tailscale guide, and only Tailscale counts.
    var setUpTailscale: (() -> Void)?
    @State private var wantsWiFi: Bool?

    private var isConnected: Bool {
        host.isPhoneConnected && (setUpTailscale != nil || host.isConnectedThroughTailscale)
    }
    /// Someone who already allowed this Wi-Fi and has no Tailscale does not have to choose again.
    private var usesWiFi: Bool {
        setUpTailscale != nil
            && (wantsWiFi ?? (host.tailscaleAddress == nil && host.networks.state == .on))
    }

    /// What the person opens on the iPhone. Without it, no code is on screen.
    private var address: String? { usesWiFi ? host.address : host.tailscaleAddress }
    private var hidesCode: Bool {
        guard case .showing = host.pairing.stage else { return false }
        return address == nil
    }

    var body: some View {
        VStack(spacing: 14) {
            if isConnected, host.pairing.stage == .closed {
                Text("iPhone connected").font(.headline)
                Text("Your screen is showing on the iPhone.")
                Button("Disconnect iPhone") { host.disconnect() }
            } else if host.state == .failed {
                Text("Thumbdesk could not start sharing").font(.headline)
                Text("Quit Thumbdesk and open it again.")
            } else {
                if host.phones.needsPhonesAgain, host.phones.phones.isEmpty {
                    Text("Thumbdesk now connects more safely. Please add your iPhone once more.")
                }
                if usesWiFi {
                    wifi
                } else if let address = host.tailscaleAddress {
                    stage(address, hint: "Turn on Tailscale on your iPhone and this Mac.")
                } else if let setUpTailscale {
                    Text("Connect with Tailscale").font(.headline)
                    Text("Tailscale is a separate, free app for your iPhone and this Mac. It encrypts everything between them, at home and away.")
                    Button("Set Up Tailscale…", action: setUpTailscale).controlSize(.large)
                }
                if setUpTailscale != nil {
                    Button(usesWiFi ? "Use Tailscale instead" : "Use my Wi-Fi instead") { wantsWiFi = !usesWiFi }
                        .buttonStyle(.link)
                }
            }
        }
        // A code only works while someone can see it.
        .onChange(of: hidesCode, initial: true) { if hidesCode { host.stopPairing() } }
        .onChange(of: address != nil) {
            if address != nil, !isConnected, host.pairing.stage == .closed { host.startPairing() }
        }
        .multilineTextAlignment(.center)
        .frame(width: 312)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var wifi: some View {
        switch host.networks.state {
        case .on:
            if let address = host.address {
                stage(address, hint: "Your iPhone must be on the same Wi-Fi as this Mac. If macOS asks about your local network, click Allow.")
            }
        case .off:
            Text("Only on Wi-Fi you trust").font(.headline)
            Text("The page is not encrypted here. Someone on this Wi-Fi with the right skills could change it and control your Mac. Don’t use this on shared, campus or public Wi-Fi.")
            Button("Allow on This Wi-Fi") { host.allowNetwork(true) }
        case .unknown:
            Text("This network can’t be allowed").font(.headline)
            Text("Your Mac can’t recognize it again later. Use Tailscale here.")
        case .none:
            Text("Your Mac is not on Wi-Fi").font(.headline)
            Text("It needs to be on the same private network as your iPhone.")
        }
    }

    @ViewBuilder private func stage(_ address: String, hint: String) -> some View {
        switch host.pairing.stage {
        case .showing(let code, _): invitation(code, address, hint)
        case .added(let name):
            Text("\(name) was added").font(.headline)
            Text("It connects in a moment.")
            Button("Show New Code") { host.startPairing() }
        case .blocked:
            Text("Too many wrong codes").font(.headline)
            Text("If that was not you, someone else on your network may be trying to connect.")
            Button("Show New Code") { host.startPairing() }
        case .closed:
            Text("Add an iPhone").font(.headline)
            Text("iPhones you already added connect without a code.")
            Button("Show Code") { host.startPairing() }
        }
    }

    @ViewBuilder private func invitation(_ code: String, _ address: String, _ hint: String) -> some View {
        Text("Scan this with your iPhone’s camera").font(.headline)
        // Holds only the address. The code is typed, so a photo of this lets nobody in.
        QRCode(text: address, label: "QR code with the address")
        Text("Or open this address in Safari").foregroundStyle(.secondary)
        HStack {
            Text(verbatim: address).textSelection(.enabled)
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(address, forType: .string)
            }
            .accessibilityLabel("Copy address")
        }
        Text(hint).foregroundStyle(.secondary)
        Text("Then enter this code").font(.headline).padding(.top, 8)
        Text(code)
            .font(.system(size: 52, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .kerning(6)
            .accessibilityLabel("Code \(code.map(String.init).joined(separator: " "))")
        Text("Anyone who enters this code can see and control your Mac. It works once and changes after 5 minutes.")
            .foregroundStyle(.secondary)
    }
}
