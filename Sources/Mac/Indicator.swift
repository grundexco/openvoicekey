import AppKit
import SwiftUI

extension MenuIcon {
    private static let images: [MenuIcon: NSImage] = {
        var images = [MenuIcon: NSImage]()
        for icon in MenuIcon.allCases {
            let image: NSImage
            switch icon {
            case .waveform: image = waveIcon
            case .key: image = keyIcon
            case .microphone, .bubble:
                let name = icon == .microphone ? "mic.fill" : "text.bubble.fill"
                image = NSImage(systemSymbolName: name, accessibilityDescription: icon.rawValue)?
                    .withSymbolConfiguration(.init(pointSize: 15, weight: .medium)) ?? waveIcon
            }
            image.isTemplate = true
            images[icon] = image
        }
        return images
    }()
    var image: NSImage { Self.images[self] ?? Self.waveIcon }

    private static let keyIcon = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
        NSColor.black.setStroke()
        let edge = NSBezierPath(roundedRect: NSRect(x: 0.9, y: 1.9, width: 16.2, height: 14.2),
                                xRadius: 3.6, yRadius: 3.6)
        edge.lineWidth = 1.6
        edge.stroke()
        NSColor.black.setFill()
        for (i, h) in [4, 8, 5].enumerated() {
            let bar = NSRect(x: 4.75 + 3.25 * CGFloat(i), y: (18 - CGFloat(h)) / 2, width: 1.9, height: CGFloat(h))
            NSBezierPath(roundedRect: bar, xRadius: 0.95, yRadius: 0.95).fill()
        }
        return true
    }

    private static let waveIcon = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
        NSColor.black.setFill()
        for (index, h) in [5, 12, 17, 10, 6].enumerated() {
            let bar = NSRect(x: 1 + 3.5 * CGFloat(index), y: (18 - CGFloat(h)) / 2, width: 2, height: CGFloat(h))
            NSBezierPath(roundedRect: bar, xRadius: 1, yRadius: 1).fill()
        }
        return true
    }

}

final class Grip: NSView {
    private var offset = CGPoint.zero
    private var pressedAt = CGPoint.zero
    private var moved = false
    var begin: () -> Bool = { false }
    var finish: (NSWindow?) -> Void = { _ in }
    private var tracking = false
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func mouseDown(with event: NSEvent) {
        guard !tracking, let window, begin() else { return }
        tracking = true
        let mouse = window.convertPoint(toScreen: event.locationInWindow)
        moved = false
        pressedAt = mouse
        offset = CGPoint(x: mouse.x - window.frame.minX, y: mouse.y - window.frame.minY)
    }
    override func mouseDragged(with event: NSEvent) {
        guard tracking, let window else { return }
        let mouse = window.convertPoint(toScreen: event.locationInWindow)
        guard moved || hypot(mouse.x - pressedAt.x, mouse.y - pressedAt.y) >= 4 else { return }
        moved = true
        window.setFrameOrigin(CGPoint(x: mouse.x - offset.x, y: mouse.y - offset.y))
    }
    override func mouseUp(with event: NSEvent) { endTracking() }

    private func endTracking() {
        guard tracking else { return }
        tracking = false
        finish(moved ? window : nil)
        moved = false
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { endTracking() }
        super.viewWillMove(toWindow: newWindow)
    }
}

private struct DragArea: NSViewRepresentable {
    let app: Controller
    func makeNSView(context: Context) -> Grip { Grip() }
    func updateNSView(_ view: Grip, context: Context) {
        view.begin = app.beginBadgeMove
        view.finish = app.finishBadgeMove
        view.toolTip = "Drag to reposition"
    }
}

// All interactive controls sit at the trailing end. Measure their actual
// bounds so a longer label or another button never gets covered by the grip.
private struct BadgeActions: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        if let bounds = nextValue() { value = bounds }
    }
}

extension NSScreen {
    var indicatorCamera: CGRect? {
        guard safeAreaInsets.top > 0, let left = auxiliaryTopLeftArea,
              let right = auxiliaryTopRightArea, right.minX > left.maxX else { return nil }
        return CGRect(x: left.maxX, y: frame.maxY - safeAreaInsets.top,
                      width: right.minX - left.maxX, height: safeAreaInsets.top)
    }
    func indicatorLayout(_ options: IndicatorOptions, message: Bool) -> IndicatorLayout {
        let top = safeAreaInsets.top > 0 ? frame.maxY - safeAreaInsets.top : visibleFrame.maxY
        return options.layout(visible: visibleFrame, safeTop: top, camera: indicatorCamera,
                              screenCenter: frame.midX, message: message)
    }

    var identifierNumber: UInt32? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}

// Low profile is the live design. Development comparison overrides last
// only until the preview closes and never change an actual recording.
enum SideBalance: String, CaseIterable {
    case low = "Low profile", fine = "Fine bars", narrow = "Narrow", petite = "Petite"

    var letter: String {
        switch self {
        case .low: return "B1"
        case .fine: return "B2"
        case .narrow: return "B3"
        case .petite: return "B4"
        }
    }

    var count: Int { self == .low || self == .fine ? 11 : 9 }
    var barWidth: CGFloat { self == .low ? 2.75 : self == .narrow ? 3 : 2.5 }
    var maxHeight: CGFloat { self == .low ? 14 : self == .petite ? 15 : 17 }
}

// Keep the final frame visible until the panel has completely retracted.
// Rendering this model never reads the main window, history or transcript.
@MainActor final class BadgeDisplay: ObservableObject {
    @Published var options = IndicatorOptions()
    @Published var layout = IndicatorLayout(frame: CGRect(x: 0, y: 0, width: 220, height: 38), overlap: 0)
    @Published var preview = false
    @Published var balance: SideBalance?
    @Published var practice = false
    @Published var phase = Phase.idle
    @Published var status = ""
    @Published var elapsed = "0:00"
    @Published private(set) var trace = Array(repeating: 0.0, count: 13)
    @Published var message: BadgeMessage?
    @Published var confirmingCancel = false
    // Time, sound levels and download percentages must not replay transitions.
    enum Stage: Equatable {
        case waveform, confirming, processing(String), model, message(BadgeMessage)
    }
    var stage: Stage {
        if confirmingCancel { return .confirming }
        if let message { return message.isModel ? .model : .message(message) }
        if preview || phase == .listening || phase == .starting { return .waveform }
        return .processing(status)
    }
    func update(_ app: Controller) {
        guard !app.idle || app.previewing || app.badgeMessage != nil else { return }
        practice = app.practice == .recording
        var next = app.settings.badge
        if practice || app.badgeMessage?.isTrial == true || app.badgeMessage?.isSample == true {
            next.position = .notch
            next.alignment = .center
        }
        if options != next { options = next }
        if app.phase == .starting || (app.phase == .listening && phase != .listening) {
            trace = Array(repeating: 0, count: 13)
        }
        preview = app.previewing
        balance = preview ? app.sideBalance : nil
        phase = app.phase
        status = app.statusText
        message = app.badgeMessage
        confirmingCancel = app.confirmingCancel
        if elapsed != app.time { elapsed = app.time }
    }
    func meter(_ time: String, _ amplitude: Double) {
        if time != elapsed { elapsed = time }
        let value = amplitude.isFinite ? min(1, max(0, amplitude)) : 0
        guard trace.last != value || trace.contains(where: { $0 != value }) else { return }
        trace = Array(trace.dropFirst()) + [value]
    }
}

// Keep the camera band solid in the panel, map and comparison samples.
struct BadgeOutline: Shape {
    let docked: Bool
    let layout: IndicatorLayout
    func path(in rect: CGRect) -> Path {
        if !docked { return Capsule(style: .continuous).path(in: rect) }
        if layout.hasSides { return Path(NotchContour.path(rect, topDown: true)) }
        return UnevenRoundedRectangle(bottomLeadingRadius: layout.radius, bottomTrailingRadius: layout.radius,
                                      style: .continuous).path(in: rect)
    }
}

struct RecordingBadge: View {
    let app: Controller
    var miniature = false
    @ObservedObject var display: BadgeDisplay
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var isNotch: Bool { display.options.position == .notch }
    var body: some View {
        let rect = display.layout.controls
        HStack(spacing: 7) {
            if display.layout.hasSides {
                sideControls
            } else if display.confirmingCancel {
                Circle().fill(OVKTheme.amber).frame(width: 7, height: 7).accessibilityHidden(true)
                // A first Escape must not move Stop under the pointer.
                Text(rect.width < 170 ? "Esc to cancel" : "Esc again to cancel").font(.system(size: 12, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.85).accessibilityLabel("Press Escape again to cancel dictation")
                Spacer(minLength: 0)
                if display.phase == .listening { stopControl }
            } else if let message = display.message, message.isModel {
                Image(systemName: "arrow.down.circle").foregroundStyle(OVKTheme.amber)
                Text(message.title).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.85)
                Spacer(minLength: 0)
                Button("Models") { app.badgeReview() }.foregroundStyle(OVKTheme.amber)
                    .anchorPreference(key: BadgeActions.self, value: .bounds) { $0 }
            } else if let message = display.message, message.isTrial {
                let success = message == .keyPassed
                Image(systemName: success ? "checkmark.circle.fill" : (message == .sampleArmed ? "mic" : "keyboard"))
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(success ? Color.mint : OVKTheme.amber)
                    .accessibilityHidden(true)
                Text(message.title).font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    .accessibilityAddTraits(.isStaticText)
            } else if let message = display.message, message.isSample {
                Image(systemName: message == .sampleReady ? "checkmark.circle.fill" : "exclamationmark.circle")
                    .foregroundStyle(message == .sampleReady ? Color.mint : OVKTheme.amber)
                Text(message.title).font(.system(size: 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Button("View") { app.badgeReview() }.foregroundStyle(OVKTheme.amber)
            } else if display.practice {
                Text("Test").font(.system(size: 12, weight: .bold)).foregroundStyle(OVKTheme.amber)
                if display.phase == .listening {
                    liveLevels.frame(maxWidth: 70)
                    Text(display.elapsed).font(.caption.monospacedDigit())
                    Spacer(minLength: 0)
                    stopControl
                } else {
                    processingRing
                    Text(display.status).lineLimit(1).minimumScaleFactor(0.8)
                }
            } else if let message = display.message {
                if message != .access || !isNotch {
                    Image(systemName: message == .copied ? "checkmark.circle.fill" : (message == .failed ? "exclamationmark.circle" : "doc.text"))
                        .foregroundStyle(.white)
                }
                Text(message.title).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                HStack(spacing: 7) {
                    if message == .copy || message == .access {
                        Button("Copy") { app.badgeCopy() }.foregroundStyle(OVKTheme.ivory)
                    }
                    if message != .copied && message != .copy {
                        Button(message.isModel ? "Models" : message == .access ? "Setup" : "View") { app.badgeReview() }.foregroundStyle(OVKTheme.ivory)
                    }
                    close("Dismiss") { app.dismissMessage() }
                }.anchorPreference(key: BadgeActions.self, value: .bounds) { $0 }
            } else {
                rowControls
            }
        }.buttonStyle(.plain).font(.callout.bold()).foregroundStyle(OVKTheme(scheme: .dark).ink)
            .padding(.horizontal, display.layout.hasSides ? 0 : 10)
            .frame(width: rect.width, height: rect.height)
            .padding(.top, display.layout.overlap)
            .background(BadgeOutline(docked: isNotch, layout: display.layout).fill(.black).allowsHitTesting(false))
            .overlayPreferenceValue(BadgeActions.self) { actions in
                if !miniature && display.options.canDrag {
                    GeometryReader { proxy in
                        let width = actions.map { max(0, proxy[$0].minX - 2) } ?? proxy.size.width
                        DragArea(app: app)
                            .frame(width: width, height: proxy.size.height)
                            .accessibilityHidden(true)
                    }
                }
            }
            .colorScheme(.dark)
    }

    // The empty center must stay empty at every phase, including Escape,
    // recovery and transcribing. The stop target stays fixed on the right.
    private var sideControls: some View {
        let w = display.layout.extensionWidth
        let recording = display.preview || display.phase == .listening
        let trailing: CGFloat = recording ? 15 : (display.message == nil ? 0 : 10)
        return HStack(spacing: 0) {
            Group {
                if display.confirmingCancel {
                    Text("Esc again").accessibilityLabel("Press Escape again to cancel dictation")
                } else if let message = display.message {
                    if message.isModel, message.title.hasPrefix("Downloading · ") {
                        Label(String(message.title.dropFirst("Downloading · ".count)), systemImage: "arrow.down.circle")
                            .accessibilityLabel(message.title)
                    } else {
                        Text(message.title)
                    }
                } else if recording || display.phase == .starting {
                    liveLevels
                } else if display.phase == .decoding && display.status == Phase.decoding.rawValue {
                    HStack(spacing: 5) {
                        Image(systemName: "waveform")
                        Image(systemName: "arrow.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(.white.opacity(0.76))
                        Image(systemName: "text.alignleft")
                    }
                    .font(.system(size: 12, weight: .medium))
                    .accessibilityElement(children: .ignore).accessibilityLabel(display.status)
                    .help(display.status)
                } else {
                    Text(display.status)
                }
            }
            .font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
            .frame(width: w - 14).padding(.leading, 8).padding(.trailing, 6)
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                if let message = display.message {
                    if message == .copy || message == .access {
                        Button("Copy") { app.badgeCopy() }
                    }
                    if message != .copied && message != .copy {
                        Button(message.isModel ? "Models" : message == .access ? "Setup" : "View") { app.badgeReview() }
                    }
                    close("Dismiss") { app.dismissMessage() }
                } else if recording || display.phase == .starting || display.confirmingCancel {
                    if display.confirmingCancel {
                        Text("to cancel").font(.system(size: 10, weight: .medium))
                            .accessibilityHidden(true)
                    } else {
                        sideTime.padding(.trailing, 2)
                    }
                    if recording { stopControl }
                } else {
                    processingRing
                }
            }
            .font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.85)
            .frame(width: w - trailing, alignment: recording ? .trailing : .center)
            .padding(.trailing, trailing)
        }.foregroundStyle(.white)
    }

    // The system mini spinner dims with an inactive NSPanel. A white arc
    // remains readable against the notch even when another editor has focus.
    private var processingRing: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { clock in
            let cycle = clock.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.9) / 0.9
            ZStack {
                Circle().stroke(.white.opacity(0.32), lineWidth: 1.6)
                Circle().trim(from: 0, to: 0.34)
                    .stroke(.white, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                    .rotationEffect(.degrees(reduceMotion ? -90 : cycle * 360))
            }
        }.frame(width: 11, height: 11).padding(1).accessibilityHidden(true)
    }

    private var sideTime: some View {
        Text(display.preview ? (display.balance == nil ? "0:00" : "0:24") : display.elapsed)
            .font(.system(size: 11, weight: .medium)).monospacedDigit().accessibilityLabel("Elapsed time")
            .accessibilityValue(display.preview ? (display.balance == nil ? "0:00" : "0:24") : display.elapsed)
    }

    private var stopSymbol: some View {
        let diameter: CGFloat = display.layout.hasSides ? 18 : 20
        let square: CGFloat = display.layout.hasSides ? 7 : 8
        return Circle().fill(Color(red: 0.95, green: 0.235, blue: 0.25)).frame(width: diameter, height: diameter)
            .overlay(RoundedRectangle(cornerRadius: 1.8).fill(.white).frame(width: square, height: square))
            .frame(width: 26, height: 30).contentShape(Rectangle())
    }

    @ViewBuilder private var stopControl: some View {
        if miniature {
            stopSymbol
        } else {
            Button {
                if display.preview { app.preview(false) } else { app.toggle() }
            } label: { stopSymbol }
            .anchorPreference(key: BadgeActions.self, value: .bounds) { $0 }
            .help(display.preview ? "End preview" : "Stop and transcribe")
            .accessibilityLabel(display.preview ? "End preview" : "Stop and transcribe")
        }
    }

    // The timer and stop control never move when a level changes.
    private var rowControls: some View {
        let recording = display.preview || display.phase == .listening
        return ZStack {
            if recording || display.phase == .starting {
                liveLevels
            } else {
                HStack(spacing: 7) {
                    processingRing
                    Text(display.status).font(.system(size: 11, weight: .medium)).lineLimit(1)
                }
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(display.preview ? "Recording preview" : display.status)
        .accessibilityValue(display.elapsed)
        .overlay(alignment: .leading) {
            if recording || display.phase == .starting {
                Text(display.preview ? "0:00" : display.elapsed)
                    .font(.system(size: 12, weight: .medium)).monospacedDigit()
                    .foregroundStyle(.white.opacity(0.9)).padding(.leading, 5)
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .trailing) {
            if recording { stopControl }
        }
    }

    @ViewBuilder private var liveLevels: some View {
        if display.preview {
            // Only the microphone-off preview generates an artificial signal.
            TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { clock in
                let t = reduceMotion ? 0 : clock.date.timeIntervalSinceReferenceDate
                levels((0..<13).map { n in
                    let sample = t + 0.04 * Double(n)
                    return 0.08 + 0.77 * abs(sin(5 * sample) * cos(12 * sample))
                })
            }
        } else {
            levels(display.trace)
                .animation(reduceMotion ? nil : .linear(duration: 0.042), value: display.trace)
        }
    }

    private func levels(_ values: [Double]) -> some View {
        let sides: SideBalance? = display.layout.hasSides ? (display.balance ?? .low) : nil
        let count = sides?.count ?? (display.layout.controls.width < 190 ? 9 : 13)
        let width = sides?.barWidth ?? 3
        let minimum = width + 0.5
        let span = (sides?.maxHeight ?? 19.5) - minimum
        // Comparison waves share the same center sample. A recording always
        // includes the most recent amplitude in the trailing bar.
        let offset = display.preview && sides != nil ? (values.count - count) / 2 : values.count - count
        return HStack(spacing: 2) {
            ForEach(0..<count, id: \.self) { index in
                let amplitude = CGFloat(values[offset + index])
                Capsule().fill(Color.white).frame(width: width, height: minimum + amplitude * span)
            }
        }
        .frame(height: 22)
        .accessibilityHidden(true)
    }

    private func close(_ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                .frame(width: 24, height: 24).background(.white.opacity(0.095), in: Circle())
        }.help(name).accessibilityLabel(name)
    }

}

// Expand a mask from the top edge of the window. The controls stay in their
// final positions. Core Animation owns the reveal independently of meter updates.
@MainActor final class BadgeMotion {
    private let aperture = CAShapeLayer()
    private let reflection = CAGradientLayer()
    private let outline = CAShapeLayer()
    private var sideways = false
    private let backing = CAShapeLayer()
    private var closedSize = CGSize.zero
    private var surface: NSView?
    private weak var content: NSView?
    private var retirement: Task<Void, Never>?
    private let reveal = "reveal"
    private let controls = "controls"
    private(set) var shown = false
    private var lastAnimated = false
    private var floating = false
    private var signaling = false
    private let rim = CAShapeLayer()
    private let pop = "float"
    private let pulse = "pulse"
    private var overlap: CGFloat = 0

    func host(_ badge: RecordingBadge) -> NSView {
        let crop = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 38))
        crop.wantsLayer = true
        crop.layer?.masksToBounds = true
        let stage = NSView(frame: crop.bounds)
        stage.wantsLayer = true
        stage.autoresizingMask = [.width, .height]
        let view = NSHostingView(rootView: badge)
        view.sizingOptions = []
        view.safeAreaRegions = [] // The layout accounts for the cutout exactly once.
        view.frame = stage.bounds
        view.autoresizingMask = [.width, .height]
        view.wantsLayer = true
        stage.addSubview(view)
        crop.addSubview(stage)
        surface = stage
        content = view
        aperture.backgroundColor = NSColor.black.cgColor
        aperture.cornerRadius = 18
        aperture.cornerCurve = .continuous
        aperture.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        aperture.anchorPoint = CGPoint(x: 0.5, y: 1)
        return crop
    }

    // Crossfade only the live controls. SwiftUI immediately owns the new
    // controls and hit targets. No duplicate views or delayed actions.
    var changingStage: Bool { content?.layer?.animation(forKey: "transition") != nil }
    func transition(from old: BadgeDisplay.Stage, to new: BadgeDisplay.Stage, animated: Bool) {
        guard let layer = content?.layer else { return }
        guard animated, shown, lastAnimated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            layer.removeAnimation(forKey: "transition")
            return
        }
        guard old != new else { return }
        let fade = CATransition()
        fade.type = .fade
        fade.duration = new == .confirming ? 0.115 : 0.165
        fade.timingFunction = CAMediaTimingFunction(controlPoints: 0.25, 0.08, 0.24, 1)
        layer.add(fade, forKey: "transition")
    }

    // A result needs more room than the waveform. Set the final hit areas
    // immediately, then reveal the extra space from the last visible edge.
    private func growForResult(from current: CGRect, to frame: CGRect) {
        let target = CGRect(origin: .zero, size: frame.size)
        let growth = CABasicAnimation(keyPath: "bounds")
        let start = CACurrentMediaTime()
        growth.beginTime = aperture.convertTime(start, from: nil)
        growth.fromValue = NSValue(rect: current)
        growth.toValue = NSValue(rect: target)
        growth.timingFunction = CAMediaTimingFunction(controlPoints: 0.24, 0.14, 0.22, 1)
        growth.duration = 0.22
        if sideways { shapeReveal(from: current, to: target, clock: growth, start: start, entering: false) }
        aperture.add(growth, forKey: reveal)
    }

    private func reset() {
        backing.removeFromSuperlayer()
        reflection.removeAllAnimations()
        reflection.removeFromSuperlayer()
        outline.removeAllAnimations()
        aperture.removeAnimation(forKey: "contour")
        aperture.path = nil
        rim.removeAllAnimations()
        rim.removeFromSuperlayer()
        surface?.layer?.removeAnimation(forKey: pop)
        aperture.removeAnimation(forKey: reveal)
        surface?.layer?.removeAnimation(forKey: controls)
        surface?.layer?.opacity = 1
        surface?.superview?.layer?.mask = nil
        surface?.superview?.layer?.backgroundColor = nil
    }

    private func prepare(_ frame: CGRect, closed: Bool) {
        guard let crop = surface?.superview?.layer else { return }
        aperture.contentsScale = crop.contentsScale
        aperture.position = CGPoint(x: frame.width / 2, y: frame.height)
        aperture.bounds = CGRect(origin: .zero, size: closed ? closedSize : frame.size)
        aperture.cornerRadius = sideways ? 0 : aperture.cornerRadius
        aperture.backgroundColor = sideways ? nil : NSColor.black.cgColor
        aperture.fillColor = NSColor.black.cgColor
        aperture.path = sideways ? NotchContour.path(aperture.bounds, topDown: false) : nil
        crop.mask = aperture
        backing.frame = crop.bounds
        backing.path = CGPath(rect: crop.bounds, transform: nil)
        backing.fillColor = NSColor.black.cgColor
        crop.insertSublayer(backing, at: 0)
        surface?.layer?.opacity = closed ? 0 : 1
    }

    // The side silhouette and a hairline reflection follow the same
    // presentation clock as the aperture. Only the shoulder curvature flexes.
    // No overshoot into neighboring menu items or downward movement.
    private func shapeReveal(from current: CGRect, to target: CGRect,
                             clock: CABasicAnimation, start: CFTimeInterval, entering: Bool) {
        guard let crop = surface?.superview?.layer else { return }
        let times: [CGFloat] = [0, 0.52, 0.86, 1]
        let flex: [CGFloat] = entering ? [0, 1, 0.23, 0] : [0, 0.5, 0.14, 0]
        let bounds = times.map { t in
            CGRect(x: 0, y: 0, width: current.width + (target.width - current.width) * t, height: target.height)
        }
        func follow(_ layer: CAShapeLayer, paths: [CGPath]) {
            let morph = CAKeyframeAnimation(keyPath: "path")
            morph.values = paths
            morph.keyTimes = times.map { NSNumber(value: Double($0)) }
            morph.beginTime = layer.convertTime(start, from: nil)
            morph.duration = clock.duration
            morph.timingFunction = clock.timingFunction
            layer.path = paths.last
            layer.add(morph, forKey: "contour")
        }
        var masks = zip(bounds, flex).map { NotchContour.path($0.0, topDown: false, pull: $0.1) }
        if let live = aperture.presentation()?.path { masks[0] = live }
        follow(aperture, paths: masks)
        reflection.removeAllAnimations()
        reflection.removeFromSuperlayer()
        guard entering else { return }
        // The highlight lives only on the exposed sides, never across the
        // camera or behind the panel. It fades completely once settled.
        let cool = NSColor(srgbRed: 0.77, green: 0.89, blue: 1, alpha: 1).cgColor
        let warm = NSColor(srgbRed: 1, green: 0.89, blue: 0.77, alpha: 1).cgColor
        let clear = NSColor.clear.cgColor
        let wing = Double((target.width - closedSize.width) / (2 * target.width))
        reflection.frame = crop.bounds
        reflection.contentsScale = crop.contentsScale
        reflection.startPoint = CGPoint(x: 0, y: 0.5)
        reflection.endPoint = CGPoint(x: 1, y: 0.5)
        reflection.colors = [cool, NSColor.white.cgColor, clear, clear, NSColor.white.cgColor, warm]
        reflection.locations = [0.0, wing * 0.23, wing, 1 - wing, 1 - wing * 0.23, 1.0].map { NSNumber(value: $0) }
        reflection.opacity = 0
        outline.frame = reflection.bounds
        outline.contentsScale = crop.contentsScale
        outline.strokeColor = NSColor.white.cgColor
        outline.fillColor = nil
        outline.lineWidth = 1.0
        reflection.mask = outline
        crop.addSublayer(reflection)
        let edges = zip(bounds, flex).map { rect, pull in
            let box = rect.offsetBy(dx: (target.width - rect.width) / 2, dy: 0).insetBy(dx: 0.7, dy: 0.7)
            return NotchContour.path(box, topDown: false, pull: pull, openEdge: true)
        }
        follow(outline, paths: edges)
        let light = CAKeyframeAnimation(keyPath: "opacity")
        light.values = [0, 0.15, 0.42, 0.13, 0]
        light.keyTimes = [0, 0.17, 0.39, 0.68, 1]
        light.duration = clock.duration * 1.28
        light.beginTime = reflection.convertTime(start, from: nil)
        reflection.add(light, forKey: pulse)
    }

    @discardableResult private func animate(height: CGFloat, entering: Bool) -> CABasicAnimation? {
        guard let layer = surface?.layer else { return nil }
        let current = aperture.presentation()?.bounds ?? aperture.bounds
        let alpha = layer.presentation()?.opacity ?? layer.opacity
        let opened = CGSize(width: layer.bounds.width, height: height)
        let target = entering ? opened : closedSize
        let travel = max(opened.width - closedSize.width, opened.height - closedSize.height)
        guard travel > 0 else { return nil }
        let remaining = max(abs(target.width - current.width), abs(target.height - current.height))
        let fraction = min(1, remaining / travel)
        let duration = (entering ? (sideways ? 0.46 : 0.39) : 0.22) * max(0.35, sqrt(fraction))
        // An implicit start time is resolved separately at each commit. A
        // first-display recommit can replay the opening from the closed mask.
        // Pin both animations to one instant in their respective layer clocks.
        let start = CACurrentMediaTime()
        let growth = CABasicAnimation(keyPath: "bounds")
        growth.beginTime = aperture.convertTime(start, from: nil)
        growth.fromValue = NSValue(rect: current)
        let finalBounds = CGRect(origin: .zero, size: target)
        growth.toValue = NSValue(rect: finalBounds)
        growth.duration = duration
        if entering {
            growth.timingFunction = sideways ? CAMediaTimingFunction(controlPoints: 0.24, 0.06, 0.15, 1)
                                              : CAMediaTimingFunction(controlPoints: 0.22, 0.34, 0.19, 1)
        } else {
            growth.timingFunction = CAMediaTimingFunction(controlPoints: 0.44, 0, 0.68, 0.8)
        }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = alpha
        fade.toValue = entering ? 1 : 0
        fade.beginTime = layer.convertTime(start, from: nil) + (entering ? duration * 0.17 : 0)
        fade.duration = duration * (entering ? 0.62 : 0.46)
        fade.fillMode = .backwards
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if sideways { shapeReveal(from: current, to: finalBounds, clock: growth, start: start, entering: entering) }
        aperture.bounds = finalBounds
        layer.opacity = entering ? 1 : 0
        aperture.add(growth, forKey: reveal)
        layer.add(fade, forKey: controls)
        CATransaction.commit()
        CATransaction.flush()
        return growth
    }

    // Scale around the center without moving the NSPanel or the Stop target.
    private func floatIn(_ entering: Bool, reversing: Bool) {
        guard let layer = surface?.layer else { return }
        let duration = entering ? 0.31 : 0.17
        func centered(_ x: CGFloat, _ y: CGFloat) -> CATransform3D {
            let tx = (0.5 - layer.anchorPoint.x) * layer.bounds.width * (1 - x)
            let ty = (0.5 - layer.anchorPoint.y) * layer.bounds.height * (1 - y)
            return CATransform3DScale(CATransform3DMakeTranslation(tx, ty, 0), x, y, 1)
        }
        let small = centered(0.895, 0.95)
        let current = layer.presentation()
        let zoom = CAKeyframeAnimation(keyPath: "transform")
        let initial = (reversing ? current?.transform : nil) ?? (entering ? small : CATransform3DIdentity)
        let finish = entering ? CATransform3DIdentity : small
        if entering && !reversing {
            zoom.values = [initial, centered(0.971, 0.989), centered(0.996, 0.981), finish].map { NSValue(caTransform3D: $0) }
            zoom.keyTimes = [0, 0.55, 0.83, 1]
            zoom.calculationMode = .cubic
        } else {
            zoom.values = [NSValue(caTransform3D: initial), NSValue(caTransform3D: finish)]
        }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = (reversing ? current?.opacity : nil) ?? (entering ? Float(0) : Float(1))
        fade.toValue = entering ? 1 : 0
        let group = CAAnimationGroup()
        group.animations = [zoom, fade]
        group.duration = duration
        zoom.duration = duration
        fade.duration = duration
        group.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil)
        group.timingFunction = CAMediaTimingFunction(controlPoints: 0.21, 0.48, 0.18, 1)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.opacity = entering ? 1 : 0
        layer.add(group, forKey: pop)
        CATransaction.commit()
        CATransaction.flush()
    }

    // A single short outline follows the start cue. Meter and timer updates
    // never restart it, and Reduce Motion suppresses it completely.
    private func glow(_ layout: IndicatorLayout) {
        guard !layout.hasSides, let layer = surface?.layer else { return }
        var rect = layer.bounds.insetBy(dx: 0.8, dy: 0.8)
        if !floating { rect.size.height += layout.radius }
        let path = CGPath(roundedRect: rect, cornerWidth: layout.radius, cornerHeight: layout.radius, transform: nil)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        rim.path = path
        rim.frame = layer.bounds
        rim.opacity = 0
        rim.fillColor = nil
        rim.strokeColor = NSColor(srgbRed: 1, green: 0.82, blue: 0.63, alpha: 1).cgColor
        rim.lineWidth = 1.4
        rim.shadowColor = rim.strokeColor
        rim.shadowRadius = 3
        rim.shadowOpacity = 0.85
        rim.shadowOffset = .zero
        rim.contentsScale = layer.contentsScale
        layer.addSublayer(rim)
        let light = CAKeyframeAnimation(keyPath: "opacity")
        light.values = [0, 0.46, 0.15, 0]
        light.keyTimes = [0, 0.32, 0.65, 1]
        light.duration = 0.54
        light.beginTime = rim.convertTime(CACurrentMediaTime(), from: nil)
        rim.add(light, forKey: pulse)
        CATransaction.commit()
    }
    var floatOpacity: Float? { surface?.layer?.presentation()?.opacity }
    var glowing: Bool { rim.animation(forKey: pulse) != nil }

    // Measure the active control area, including when reversing.
    var contourWidth: CGFloat? { aperture.presentation()?.path?.boundingBoxOfPath.width }
    var edgeOpacity: Float { reflection.presentation()?.opacity ?? 0 }
    var visibleWidth: CGFloat? { aperture.presentation()?.bounds.width }
    var visibleHeight: CGFloat? { aperture.presentation().map { $0.bounds.height - overlap } }
    var anchored: Bool {
        guard let crop = surface?.superview, !crop.isFlipped, crop.layer?.mask === aperture else { return false }
        return aperture.anchorPoint.y == 1 && aperture.position.y == crop.bounds.height
    }
    var animating: Bool { aperture.animation(forKey: reveal) != nil || surface?.layer?.animation(forKey: pop) != nil }

    @discardableResult func show(_ panel: NSPanel, at layout: IndicatorLayout, animated: Bool, present: Bool = true,
        floating isFloating: Bool = false, signal: Bool = false) -> CABasicAnimation? {
        let frame = layout.frame
        let returning = retirement != nil
        retirement?.cancel()
        retirement = nil
        let prior = panel.frame
        let oldBounds = aperture.presentation()?.bounds ?? aperture.bounds
        let sameAnchor = prior.midX == frame.midX && prior.maxY == frame.maxY &&
                         closedSize == layout.closedSize && sideways == layout.hasSides && overlap == layout.overlap
        let growing = shown && !returning && lastAnimated && !isFloating && !floating && sameAnchor &&
                      (frame.width > prior.width || frame.height > prior.height)
        let moved = prior != frame || overlap != layout.overlap || closedSize != layout.closedSize || floating != isFloating
        floating = isFloating
        let firstSignal = signal && !signaling
        signaling = signal
        sideways = layout.hasSides
        overlap = layout.overlap
        closedSize = layout.closedSize
        if moved { panel.setFrame(frame, display: false) }
        let shouldAnimate = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.ignoresMouseEvents = false
        if shown && (!present || panel.isVisible) && !moved && lastAnimated == shouldAnimate {
            if firstSignal && shouldAnimate { glow(layout) }
            return nil
        }
        let starting = !shown || (present && !panel.isVisible) || (moved && lastAnimated != shouldAnimate)
        shown = true
        lastAnimated = shouldAnimate
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if !returning || !shouldAnimate || moved {
            reset()
            if floating && shouldAnimate && starting { surface?.layer?.opacity = 0 }
            if !floating && shouldAnimate {
                aperture.cornerRadius = layout.radius
                prepare(frame, closed: starting)
                if growing && !starting { growForResult(from: oldBounds, to: frame) }
            }
        }
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
        if present && !panel.isVisible { panel.orderFrontRegardless() }
        CATransaction.commit()
        // Commit a closed mask before starting the clock. Ordering a cold
        // window can take an unpredictable amount of time on its first frame.
        CATransaction.flush()
        if shouldAnimate && firstSignal { glow(layout) }
        if starting && shouldAnimate {
            if floating { floatIn(true, reversing: returning && !moved) }
            else { return animate(height: frame.height, entering: true) }
        }
        return nil
    }

    func hide(_ panel: NSPanel, animated: Bool) {
        guard shown else { return }
        shown = false
        content?.layer?.removeAnimation(forKey: "transition")
        signaling = false
        panel.ignoresMouseEvents = true
        guard animated, lastAnimated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            panel.orderOut(nil)
            reset()
            return
        }
        if floating { floatIn(false, reversing: true) }
        else { animate(height: panel.frame.height, entering: false) }
        retirement = Task { [weak self, weak panel] in
            do { try await Task.sleep(for: .milliseconds(245)) } catch { return }
            guard let self, !self.shown else { return }
            panel?.orderOut(nil)
            self.reset()
            self.retirement = nil
        }
    }
}
