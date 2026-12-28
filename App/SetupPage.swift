import AppKit
import CoreImage.CIFilterBuiltins
import SwiftUI

/// One step of a guide: where it is, what to do, and the buttons at the bottom.
struct SetupPage<Content: View, Buttons: View>: View {
    let step: Int
    let count: Int
    let title: String
    let back: (() -> Void)?
    @ViewBuilder let content: Content
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Step \(step) of \(count)").foregroundStyle(.secondary)
            Text(title).font(.title2.bold())
            content
            HStack {
                if let back { Button("Back", action: back) }
                Spacer()
                buttons
            }
            .padding(.top, 8)
        }
        .padding(24)
        .frame(width: 480, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Says that a step is done.
struct DoneLabel: View {
    let text: String

    var body: some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        }
        .font(.headline)
    }
}

struct QRCode: View {
    let text: String
    let label: String

    var body: some View {
        if let picture = Self.picture(of: text) {
            Image(nsImage: picture)
                .interpolation(.none)
                .resizable()
                .frame(width: 170, height: 170)
                .padding(10)
                .background(.white, in: .rect(cornerRadius: 10))
                .accessibilityLabel(label)
        }
    }

    private static func picture(of text: String) -> NSImage? {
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
