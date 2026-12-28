import AppKit
import CoreImage.CIFilterBuiltins
import HostCore
import SwiftUI

/// Approves an iPhone: shows the QR code, then asks whether to allow the phone that scanned it.
struct ConnectView: View {
    let host: PhoneHost

    var body: some View {
        VStack(spacing: 14) {
            switch host.pairing.stage {
            case .asking(let request): question(request)
            case .allowed(let request):
                Text("\(request.phoneName) is allowed").font(.headline)
                Text("It connects in a moment.")
            case .showing, .closed:
                if host.isPhoneConnected {
                    Text("iPhone connected").font(.headline)
                    Text("Your screen is showing on the iPhone.")
                    Button("Disconnect iPhone") { host.disconnect() }
                } else if host.state == .failed {
                    Text("Thumbdesk could not start sharing").font(.headline)
                    Text("Quit Thumbdesk and open it again.")
                } else if !host.isReachable {
                    Text("Connect to your home Wi-Fi").font(.headline)
                    Text("Your Mac needs to be on the same private network as your iPhone.")
                } else if let link = host.link, let code = Self.code(for: link) {
                    invitation(link, code)
                } else {
                    Text("Approve an iPhone").font(.headline)
                    Text("Phones you already allowed can connect without a code.")
                    Button("Show QR Code") { host.startPairing() }
                }
            }
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(width: 340)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func question(_ request: PairingDesk.Request) -> some View {
        Text("Allow “\(request.phoneName)” to see this Mac?").font(.headline)
        Text(request.number)
            .font(.system(size: 44, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .accessibilityLabel("Number \(request.number.map(String.init).joined(separator: " "))")
        Text("Click Allow only if your iPhone shows the same number. It can then connect again without a code, until you remove it in Settings.")
        // No default button, so pressing Return by accident allows nothing.
        HStack {
            Button("Deny") { host.pairing.deny(request) }.keyboardShortcut(.cancelAction)
            Button("Allow") { host.pairing.allow(request) }
        }
    }

    @ViewBuilder private func invitation(_ link: URL, _ code: NSImage) -> some View {
        Text("Scan with your iPhone’s camera").font(.headline)
        Image(nsImage: code)
            .interpolation(.none)
            .resizable()
            .frame(width: 220, height: 220)
            .padding(12)
            .background(.white)
            .accessibilityLabel("QR code for connecting your iPhone")
        Text("The code works once and changes after 5 minutes. Use the same Wi-Fi on both, and only Wi-Fi you trust.")
            .foregroundStyle(.secondary)
        Button("Copy Link") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(link.absoluteString, forType: .string)
        }
    }

    private static func code(for link: URL) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(link.absoluteString.utf8)
        guard let output = filter.outputImage,
            let image = CIContext().createCGImage(output, from: output.extent)
        else { return nil }
        return NSImage(cgImage: image, size: output.extent.size)
    }
}
