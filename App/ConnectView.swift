import AppKit
import HostCore
import SwiftUI

/// Shows the address and the 4-digit code that let a new iPhone in.
struct ConnectView: View {
    let host: PhoneHost

    var body: some View {
        VStack(spacing: 14) {
            if host.isPhoneConnected {
                Text("iPhone connected").font(.headline)
                Text("Your screen is showing on the iPhone.")
                Button("Disconnect iPhone") { host.disconnect() }
            } else if host.state == .failed {
                Text("Thumbdesk could not start sharing").font(.headline)
                Text("Quit Thumbdesk and open it again.")
            } else if host.address != nil || host.tailscaleAddress != nil {
                stage
            } else {
                Text("Connect to your home Wi-Fi").font(.headline)
                Text("Your Mac needs to be on the same private network as your iPhone.")
            }
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(width: 360)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var stage: some View {
        switch host.pairing.stage {
        case .showing(let code, _): invitation(code)
        case .added(let name):
            Text("\(name) was added").font(.headline)
            Text("It connects in a moment.")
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

    private func row(_ title: String, _ address: String) -> some View {
        VStack(spacing: 6) {
            Text(title).foregroundStyle(.secondary)
            HStack {
                Text(verbatim: address).font(.title3).textSelection(.enabled)
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(address, forType: .string)
                }
                .accessibilityLabel("Copy address: \(title)")
            }
        }
    }

    @ViewBuilder private func invitation(_ code: String) -> some View {
        if let home = host.address, let anywhere = host.tailscaleAddress {
            Text("Open one of these in Safari on your iPhone").font(.headline)
            row("Anywhere, with Tailscale on", anywhere)
            row("On this Wi-Fi only", home)
        } else if let address = host.address ?? host.tailscaleAddress {
            Text("Open this address in Safari on your iPhone").font(.headline)
            row(host.address == nil ? "With Tailscale on" : "On this Wi-Fi", address)
        }
        Text("Then enter this code").font(.headline).padding(.top, 8)
        Text(code)
            .font(.system(size: 52, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .kerning(6)
            .accessibilityLabel("Code \(code.map(String.init).joined(separator: " "))")
        Text("Anyone who enters this code can see and control your Mac. It works once and changes after 5 minutes. Use only Wi-Fi you trust.")
            .foregroundStyle(.secondary)
    }
}
