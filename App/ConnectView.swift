import AppKit
import CoreImage.CIFilterBuiltins
import HostCore
import SwiftUI

/// Shows the QR code that opens this Mac's screen on an iPhone.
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
            } else if let link = host.link, let code = Self.code(for: link) {
                Text("Scan with your iPhone’s camera").font(.headline)
                Image(nsImage: code)
                    .interpolation(.none)
                    .resizable()
                    .frame(width: 220, height: 220)
                    .padding(12)
                    .background(.white)
                    .accessibilityLabel("QR code for connecting your iPhone")
                Text("Your iPhone and Mac must use the same Wi-Fi. Anyone who scans this code can see your screen until you quit Thumbdesk.")
                    .foregroundStyle(.secondary)
                Button("Copy Link") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(link.absoluteString, forType: .string)
                }
            } else {
                Text("Connect to Wi-Fi").font(.headline)
                Text("Your Mac needs to be on the same network as your iPhone.")
            }
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .frame(width: 340)
        .fixedSize(horizontal: false, vertical: true)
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
