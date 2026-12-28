import AppKit
import HostCore
import SwiftUI

/// Shows the address and the 4-digit code that let a new iPhone in.
struct ConnectView: View {
    let host: PhoneHost
    /// Without the choice, only Tailscale counts, also as a connection.
    var canChoose = true
    @State var isForHome = false

    private var isConnected: Bool {
        host.isPhoneConnected && (canChoose || host.isConnectedThroughTailscale)
    }

    var body: some View {
        VStack(spacing: 14) {
            if isConnected {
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
        .frame(width: 312)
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

    @ViewBuilder private func invitation(_ code: String) -> some View {
        if canChoose, host.address != nil, host.tailscaleAddress != nil {
            Picker("Where you use it", selection: $isForHome) {
                Text("Anywhere").tag(false)
                Text("This Wi-Fi only").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
        }
        let usesHome = host.tailscaleAddress == nil || (isForHome && host.address != nil)
        if let address = usesHome ? host.address : host.tailscaleAddress {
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
            Text(
                usesHome
                    ? "Your iPhone must be on the same Wi-Fi as this Mac."
                    : "Turn on Tailscale on your iPhone and this Mac."
            )
            .foregroundStyle(.secondary)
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
