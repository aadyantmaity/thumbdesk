import AppKit
import CoreImage.CIFilterBuiltins
import HostCore
import SwiftUI

/// Shows the address and the 4-digit code that let a new iPhone in.
struct ConnectView: View {
    let host: PhoneHost
    @State private var isForHome = false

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

    @ViewBuilder private func invitation(_ code: String) -> some View {
        if host.address != nil, host.tailscaleAddress != nil {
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
            if let picture = Self.qrCode(for: address) {
                Image(nsImage: picture)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 170, height: 170)
                    .padding(10)
                    .background(.white, in: .rect(cornerRadius: 10))
                    .accessibilityLabel("QR code with the address")
            }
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

    private static func qrCode(for text: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        // One pixel per square would be drawn with soft edges.
        guard let image = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
            let picture = CIContext().createCGImage(image, from: image.extent)
        else { return nil }
        return NSImage(cgImage: picture, size: image.extent.size)
    }
}
