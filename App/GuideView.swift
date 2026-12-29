import SwiftUI

/// Shows how to use Thumbdesk on the iPhone, one gesture at a time.
struct GuideView: View {
    let close: () -> Void
    @State var slide = GuideSlide.move

    private var before: GuideSlide? { GuideSlide(rawValue: slide.rawValue - 1) }
    private var after: GuideSlide? { GuideSlide(rawValue: slide.rawValue + 1) }

    var body: some View {
        VStack(spacing: 18) {
            HStack(alignment: .top, spacing: 28) {
                GuidePicture(slide: slide)
                VStack(alignment: .leading, spacing: 10) {
                    Text("\(slide.rawValue + 1) of \(GuideSlide.allCases.count)").foregroundStyle(.secondary)
                    Text(slide.title).font(.title2.bold())
                    ForEach(slide.text, id: \.self) { Text(LocalizedStringKey($0)) }
                    Text(LocalizedStringKey(slide.note)).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                if let before { Button("Back") { slide = before } }
                Spacer()
                if let after {
                    Button("Skip", action: close)
                    Button("Continue") { slide = after }.keyboardShortcut(.defaultAction)
                } else {
                    Button("Done", action: close).keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(24)
        .frame(width: 560)
    }
}

enum GuideSlide: Int, CaseIterable {
    case move, click, drag, scroll, desktops, type, direct

    var title: String {
        switch self {
        case .move: "Slide to move the pointer"
        case .click: "Tap to click, hold to right\u{2011}click"
        case .drag: "Drag: double-tap and keep holding"
        case .scroll: "Two fingers to scroll and zoom"
        case .desktops: "Three fingers to switch desktops"
        case .type: "Type with the iPhone keyboard"
        case .direct: "Prefer to tap things directly?"
        }
    }

    var text: [String] {
        switch self {
        case .move:
            ["Your whole iPhone screen works like a trackpad. Slide anywhere to move the Mac’s pointer."]
        case .click:
            ["A tap clicks where the **pointer** is, not where your finger is.", "Tap twice for a double-click. Hold for half a second to right-click."]
        case .drag:
            ["Double-tap, but keep your finger down the second time. Then slide."]
        case .scroll:
            ["Slide two fingers to scroll on the Mac.", "Pinch to zoom the picture on your iPhone, for small text and buttons."]
        case .desktops:
            ["Swipe left or right with three fingers to go to the next or previous desktop.", "Swipe up to open Mission Control."]
        case .type:
            ["Click where the text should go. Then tap the keyboard button at the bottom right.",
             "⌘ ⌥ ⌃ ⇧ and the arrow keys are above the keyboard. Tap ⌘, then C, to copy."]
        case .direct:
            ["In **Direct** mode, a tap clicks right under your finger, and one finger moves the zoomed picture.",
             "To switch, tap ••• on your iPhone, then Settings, then **Direct**."]
        }
    }

    var note: String {
        switch self {
        case .move: "Slide slowly to be exact, quickly to go far."
        case .click: "Can’t find the pointer? Slide a little and it moves."
        case .drag: "Do it in one quick move. If you wait after the first tap, it only clicks."
        case .scroll: "**Zoom Out** is in the ••• menu."
        case .desktops: "It works like the trackpad on a MacBook."
        case .type: "Hold your iPhone upright to type."
        case .direct: "You can see this again: click the Thumbdesk icon, then How to Use."
        }
    }

    /// How long the picture takes before it starts again.
    var seconds: Double {
        switch self {
        case .move, .desktops, .direct: 4
        case .drag: 4.6
        case .click, .type: 5
        case .scroll: 6
        }
    }

    /// The moment that explains the most, for people who turned off motion.
    var stillMoment: Double {
        switch self {
        case .move: 0.6
        case .scroll: 0.35
        case .desktops: 0.4
        case .click: 0.7
        case .drag, .type, .direct: 0.66
        }
    }

    /// What the picture shows at `time`, from 0 to 1.
    func scene(at time: Double) -> GuideScene {
        func part(_ from: Double, _ to: Double) -> Double { min(1, max(0, (time - from) / (to - from))) }
        func smooth(_ from: Double, _ to: Double) -> Double {
            let done = part(from, to)
            return done * done * (3 - 2 * done)
        }
        func finger(_ from: Double, _ to: Double, _ x: Double, _ y: Double) -> GuideScene.Finger {
            .init(x: x, y: y, press: min(part(from - 0.03, from), 1 - part(to, to + 0.05)))
        }
        var scene = GuideScene()
        switch self {
        case .move:
            let done = smooth(0.15, 0.7)
            scene.fingers = [finger(0.1, 0.8, 60 + 80 * done, 280 - 50 * done)]
            scene.pointer = CGPoint(x: 45 + 105 * done, y: 150 - 50 * done)
        case .click:
            scene.fingers = [time < 0.5 ? finger(0.15, 0.2, 110, 260) : finger(0.55, 0.72, 110, 260)]
            scene.pointer = CGPoint(x: 52, y: 101)
            scene.isFileSelected = time > 0.18
            scene.showsMenu = time > 0.68
        case .drag:
            let done = smooth(0.38, 0.78)
            scene.fingers = [
                time < 0.24 ? finger(0.14, 0.19, 70, 270) : finger(0.26, 0.84, 70 + 70 * done, 270 - 10 * done)
            ]
            scene.pointer = CGPoint(x: 52 + 78 * done, y: 101 + 26 * done)
            scene.file = CGSize(width: 78 * done, height: 26 * done)
            scene.isFileSelected = time > 0.16
            scene.label = time > 0.12 && time < 0.38 ? "tap, tap" : nil
        case .scroll:
            scene.pointer = CGPoint(x: 100, y: 120)
            if time < 0.5 {
                let done = smooth(0.1, 0.42)
                scene.fingers = [finger(0.06, 0.45, 80, 290 - 60 * done), finger(0.06, 0.45, 120, 286 - 60 * done)]
                scene.content = .page(scrolled: done)
            } else {
                let done = smooth(0.58, 0.8)
                scene.fingers = [
                    finger(0.55, 0.84, 90 - 26 * done, 265 + 20 * done),
                    finger(0.55, 0.84, 110 + 26 * done, 255 - 20 * done),
                ]
                scene.content = .page(scrolled: 1 - part(0.92, 1))
                scene.zoom = 1 + 0.7 * done * (1 - part(0.92, 1))
            }
        case .desktops:
            let done = smooth(0.2, 0.5)
            scene.pointer = CGPoint(x: 100, y: 150)
            scene.fingers = [(62, 272), (94, 262), (126, 270)].map { finger(0.12, 0.52, $0.0 + 30 - 60 * done, $0.1) }
            scene.content = .desktops(moved: smooth(0.3, 0.55) - smooth(0.92, 1))
        case .type:
            scene.fingers = [finger(0.12, 0.18, 176, 326)]
            scene.pointer = CGPoint(x: 120, y: 128)
            scene.keyboard = smooth(0.2, 0.32)
            scene.content = .note(String("Hello Mac".prefix(Int(part(0.4, 0.85) * 9.99))))
        case .direct:
            scene.fingers = [time < 0.5 ? finger(0.2, 0.26, 52, 101) : finger(0.62, 0.68, 130, 148)]
            scene.pointer =
                time > 0.64 ? CGPoint(x: 130, y: 148) : time > 0.22 ? CGPoint(x: 52, y: 101) : CGPoint(x: 165, y: 85)
            scene.isFileSelected = time > 0.22 && time < 0.64
            scene.content = .button(isPressed: time > 0.65)
        }
        return scene
    }
}

/// One moment of a picture, in points of a 200 × 346 iPhone.
struct GuideScene {
    struct Finger {
        var x, y: Double
        /// 0 is lifted, 1 is down.
        var press: Double
    }
    enum Content {
        case desktop
        case button(isPressed: Bool)
        case page(scrolled: Double)
        case note(String)
        /// 0 is the first desktop, 1 is the second.
        case desktops(moved: Double)
    }

    var fingers: [Finger] = []
    var pointer = CGPoint.zero
    var content = Content.desktop
    var file = CGSize.zero
    var isFileSelected = false
    var showsMenu = false
    var zoom = 1.0
    var keyboard = 0.0
    var label: String?
}

/// Plays a finger on an iPhone and what it does on the Mac.
private struct GuidePicture: View {
    let slide: GuideSlide
    @Environment(\.accessibilityReduceMotion) private var isStill
    @State private var start = Date.now

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: isStill)) { timeline in
            let passed = max(0, timeline.date.timeIntervalSince(start)) / slide.seconds
            GuideDrawing(scene: slide.scene(at: isStill ? slide.stillMoment : passed.truncatingRemainder(dividingBy: 1)))
        }
        .onChange(of: slide) { start = .now }
        // The text beside it says the same.
        .accessibilityHidden(true)
    }
}

struct GuideDrawing: View {
    let scene: GuideScene
    private static let blue = Color(red: 0.04, green: 0.42, blue: 1)

    var body: some View {
        Canvas { context, _ in
            let body = Self.box(1, 1, 198, 344, 29)
            context.fill(body, with: .color(Color(white: 0.09)))
            context.stroke(body, with: .color(Color(white: 0.55)), lineWidth: 1.5)
            context.clip(to: Self.box(6, 6, 188, 334, 24))
            context.fill(Self.box(0, 0, 200, 346, 0), with: .color(.black))
            context.drawLayer(content: drawMac)
            drawButtons(context)
            if scene.keyboard > 0 { drawKeyboard(context) }
            for finger in scene.fingers where finger.press > 0 {
                let size = 17 - 3 * finger.press
                let dot = Path(ellipseIn: CGRect(x: finger.x - size, y: finger.y - size, width: 2 * size, height: 2 * size))
                context.fill(dot, with: .color(.white.opacity(0.75 * finger.press)))
                context.stroke(dot, with: .color(Self.blue.opacity(finger.press)), lineWidth: 2)
            }
            if let label = scene.label {
                context.draw(Text(label).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white), at: CGPoint(x: 70, y: 236))
            }
        }
        .frame(width: 200, height: 346)
    }

    private static func box(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ radius: Double) -> Path {
        Path(roundedRect: CGRect(x: x, y: y, width: width, height: height), cornerRadius: radius)
    }

    private func drawMac(_ context: inout GraphicsContext) {
        context.clip(to: Self.box(8, 64, 184, 118, 0))
        context.translateBy(x: 100, y: 123)
        context.scaleBy(x: scene.zoom, y: scene.zoom)
        context.translateBy(x: -100, y: -123)
        context.fill(
            Self.box(8, 64, 184, 118, 0),
            with: .linearGradient(
                Gradient(colors: [Color(red: 0.96, green: 0.74, blue: 0.55), Color(red: 0.31, green: 0.48, blue: 0.92)]),
                startPoint: CGPoint(x: 8, y: 64), endPoint: CGPoint(x: 160, y: 182)))
        context.fill(Self.box(8, 64, 184, 7, 0), with: .color(.black.opacity(0.4)))
        switch scene.content {
        case .desktop: drawFile(context)
        case .button(let isPressed):
            drawFile(context)
            context.fill(Self.box(108, 140, 44, 16, 5), with: .color(isPressed ? Self.blue : .white))
            context.draw(
                Text("Open").font(.system(size: 8)).foregroundStyle(isPressed ? .white : .black), at: CGPoint(x: 130, y: 148))
        case .page(let scrolled):
            context.fill(Self.box(24, 80, 152, 86, 4), with: .color(.white))
            context.drawLayer { page in
                page.clip(to: Self.box(24, 84, 152, 82, 0))
                for line in 0..<12 {
                    page.fill(
                        Self.box(34, 90 + Double(line) * 12 - 60 * scrolled, [120, 96, 130, 70][line % 4], 5, 2),
                        with: .color(line % 4 == 0 ? Self.blue.opacity(0.6) : Color(white: 0.8)))
                }
            }
        case .desktops(let moved):
            context.drawLayer { desktops in
                desktops.translateBy(x: -184 * moved, y: 0)
                drawFile(desktops)
                desktops.fill(
                    Self.box(192, 64, 184, 118, 0),
                    with: .linearGradient(
                        Gradient(colors: [Color(red: 0.16, green: 0.55, blue: 0.5), Color(red: 0.75, green: 0.87, blue: 0.6)]),
                        startPoint: CGPoint(x: 192, y: 64), endPoint: CGPoint(x: 350, y: 182)))
                desktops.fill(Self.box(222, 88, 120, 72, 5), with: .color(.white))
                for line in 0..<4 {
                    desktops.fill(
                        Self.box(232, 100 + Double(line) * 13, [92, 74, 98, 50][line], 5, 2), with: .color(Color(white: 0.8)))
                }
            }
            context.fill(Self.box(8, 64, 184, 7, 0), with: .color(.black.opacity(0.4)))
        case .note(let text):
            context.fill(Self.box(24, 84, 152, 80, 4), with: .color(.white))
            context.draw(
                Text("\(Text(text).foregroundStyle(.black))\(Text("|").foregroundStyle(Self.blue))").font(.system(size: 11)),
                at: CGPoint(x: 32, y: 100), anchor: .leading)
        }
        if scene.showsMenu {
            context.fill(Self.box(58, 103, 62, 46, 5), with: .color(.white))
            for line in 0..<3 {
                context.fill(Self.box(65, 111 + Double(line) * 12, [34, 44, 28][line], 5, 2), with: .color(Color(white: 0.62)))
            }
        }
        var arrow = Path()
        arrow.addLines([
            CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 14), CGPoint(x: 3.5, y: 11), CGPoint(x: 5.8, y: 16),
            CGPoint(x: 8.2, y: 15), CGPoint(x: 5.9, y: 10), CGPoint(x: 10, y: 10),
        ])
        arrow.closeSubpath()
        let placed = arrow.offsetBy(dx: scene.pointer.x, dy: scene.pointer.y)
        context.fill(placed, with: .color(.black))
        context.stroke(placed, with: .color(.white), lineWidth: 1)
    }

    private func drawFile(_ context: GraphicsContext) {
        var context = context
        context.translateBy(x: scene.file.width, y: scene.file.height)
        if scene.isFileSelected { context.fill(Self.box(36, 86, 32, 40, 4), with: .color(Self.blue.opacity(0.35))) }
        var page = Path()
        page.addLines([
            CGPoint(x: 43, y: 90), CGPoint(x: 55, y: 90), CGPoint(x: 61, y: 96), CGPoint(x: 61, y: 114), CGPoint(x: 43, y: 114),
        ])
        page.closeSubpath()
        context.fill(page, with: .color(.white))
        context.stroke(page, with: .color(Color(white: 0.55)), lineWidth: 1)
        context.draw(Text("Notes").font(.system(size: 6.5)).foregroundStyle(.white), at: CGPoint(x: 52, y: 120))
    }

    private func drawButtons(_ context: GraphicsContext) {
        for x in [20.0, 26, 32] {
            context.fill(Path(ellipseIn: CGRect(x: x - 1.7, y: 324.3, width: 3.4, height: 3.4)), with: .color(.white))
        }
        context.stroke(Self.box(167, 320, 18, 12, 2.5), with: .color(.white), lineWidth: 1)
        context.fill(Self.box(171, 323.5, 10, 1, 0), with: .color(.white))
        context.fill(Self.box(172, 327.5, 8, 1, 0), with: .color(.white))
    }

    private func drawKeyboard(_ context: GraphicsContext) {
        var context = context
        context.translateBy(x: 0, y: 346 - 134 * scene.keyboard)
        context.fill(Self.box(0, 0, 200, 150, 0), with: .color(Color(white: 0.17)))
        for (place, key) in ["⌘", "⌥", "⌃", "⇧", "←", "↑", "↓", "→"].enumerated() {
            context.draw(
                Text(key).font(.system(size: 10)).foregroundStyle(.white), at: CGPoint(x: 24 + Double(place) * 21.5, y: 12))
        }
        for (row, count) in [10, 9, 7].enumerated() {
            for key in 0..<count {
                context.fill(
                    Self.box(101 - Double(count) * 9 + Double(key) * 18, 26 + Double(row) * 26, 16, 20, 3.5),
                    with: .color(Color(white: 0.36)))
            }
        }
        context.fill(Self.box(50, 104, 100, 20, 3.5), with: .color(Color(white: 0.36)))
    }
}
