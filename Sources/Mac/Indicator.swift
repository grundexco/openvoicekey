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

private final class Grip: NSView {
    private var offset = CGPoint.zero
    private var pressedAt = CGPoint.zero
    private var moved = false
    var drop: (NSWindow) -> Void = { _ in }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let mouse = NSEvent.mouseLocation
        moved = false
        pressedAt = mouse
        offset = CGPoint(x: mouse.x - window.frame.minX, y: mouse.y - window.frame.minY)
    }
    override func mouseDragged(with event: NSEvent) {
        let mouse = NSEvent.mouseLocation
        guard moved || hypot(mouse.x - pressedAt.x, mouse.y - pressedAt.y) >= 4 else { return }
        moved = true
        window?.setFrameOrigin(CGPoint(x: mouse.x - offset.x, y: mouse.y - offset.y))
    }
    override func mouseUp(with event: NSEvent) {
        if moved, let window { drop(window) }
        moved = false
    }
}

private struct DragArea: NSViewRepresentable {
    let drop: (NSWindow) -> Void
    func makeNSView(context: Context) -> Grip { Grip() }
    func updateNSView(_ view: Grip, context: Context) {
        view.drop = drop
        view.toolTip = "Drag to reposition"
    }
}

extension NSScreen {
    var identifierNumber: UInt32? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value
    }
}

// Keep the final frame visible until the panel has completely retracted.
// Rendering this model never reads the main window, history or transcript.
@MainActor final class BadgeDisplay: ObservableObject {
    @Published var options = IndicatorOptions()
    @Published var layout = IndicatorLayout(frame: CGRect(x: 0, y: 0, width: 220, height: 38), overlap: 0)
    @Published var preview = false
    @Published var practice = false
    @Published var phase = Phase.idle
    @Published var status = ""
    @Published var elapsed = "0:00"
    @Published private(set) var trace = Array(repeating: 0.0, count: 13)
    @Published var message: BadgeMessage?
    @Published var confirmingCancel = false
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

// The top of the black shape extends behind the physical housing. Only its
// lower corners move, so there is no horizontal seam across the menu bar.
struct BadgeOutline: Shape {
    let docked: Bool
    let layout: IndicatorLayout
    func path(in rect: CGRect) -> Path {
        if !docked { return Capsule(style: .continuous).path(in: rect) }
        // The wider part begins below the menu bar. Only the exact camera
        // footprint may be painted above that edge, even during expansion.
        let strip = CGRect(x: rect.minX, y: rect.minY + layout.overlap, width: rect.width,
                           height: max(0, rect.height - layout.overlap))
        var outline = UnevenRoundedRectangle(bottomLeadingRadius: 18, bottomTrailingRadius: 18,
                                             style: .continuous).path(in: strip)
        if layout.overlap > 0 {
            outline.addRect(CGRect(x: rect.minX + layout.extensionWidth, y: rect.minY,
                                   width: max(0, rect.width - 2 * layout.extensionWidth), height: layout.overlap))
        }
        return outline
    }
}

private struct BadgeMaterial: View {
    let shape: BadgeOutline
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewBuilder private var base: some View {
        if opaque || contrast == .increased {
            shape.fill(Color(white: 0.055))
        } else {
            #if compiler(>=6.2)
            if #available(macOS 26.0, *) {
                Color.clear.glassEffect(.regular.tint(.black.opacity(0.48)), in: shape)
            } else {
                shape.fill(.ultraThinMaterial)
            }
            #else
            shape.fill(.ultraThinMaterial)
            #endif
        }
    }
    var body: some View {
        if shape.docked { shape.fill(Color.black) }
        else { floating }
    }
    private var floating: some View {
        base
            .overlay(shape.fill(LinearGradient(colors: [
                .black.opacity(0.46),
                .black.opacity(opaque ? 0.9 : 0.54), .black.opacity(opaque ? 0.84 : 0.38)
            ], startPoint: .top, endPoint: .bottom)))
            .overlay(shape.fill(LinearGradient(stops: [
                .init(color: .clear, location: 0.12),
                .init(color: .white.opacity(opaque ? 0 : 0.035), location: 0.47),
                .init(color: .white.opacity(opaque ? 0 : 0.095), location: 1)
            ], startPoint: .top, endPoint: .bottom)))
            .overlay(shape.stroke(LinearGradient(colors: [
                .white.opacity(0.35), .white.opacity(0.11),
                .white.opacity(contrast == .increased ? 0.82 : 0.30)
            ], startPoint: .top, endPoint: .bottom), lineWidth: 1.25))
            .clipShape(shape)
    }
}

struct RecordingBadge: View {
    let app: Controller
    @ObservedObject var display: BadgeDisplay
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var isNotch: Bool { display.options.position == .notch }
    private var movable: Bool { display.options.canDrag(preview: display.preview) }

    var body: some View {
        let rect = display.layout.controls
        HStack(spacing: isNotch ? 7 : 10) {
            if display.confirmingCancel {
                Circle().fill(OVKTheme.amber).frame(width: 7, height: 7).accessibilityHidden(true)
                // A first Escape must not move Stop under the pointer.
                Text(rect.width < 170 ? "Esc to cancel" : "Esc again to cancel").font(.system(size: 12, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.85).accessibilityLabel("Press Escape again to cancel dictation")
                Spacer(minLength: 0)
                if display.phase == .listening { stopControl }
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
                    ProgressView().controlSize(.mini)
                    Text(display.status).lineLimit(1).minimumScaleFactor(0.8)
                }
            } else if let message = display.message {
                if message != .access || !isNotch {
                    Image(systemName: message == .copied ? "checkmark.circle.fill" : (message == .failed ? "exclamationmark.circle" : "doc.text"))
                        .foregroundStyle(.white)
                }
                Text(message.title).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                if message == .copy || message == .access {
                    Button("Copy") { app.badgeCopy() }.foregroundStyle(OVKTheme.ivory)
                }
                if message != .copied && message != .copy {
                    Button(message == .access ? "Setup" : "View") { app.badgeReview() }.foregroundStyle(OVKTheme.ivory)
                }
                close("Dismiss") { app.dismissMessage() }
            } else if isNotch {
                dockedControls
            } else {
                HStack(spacing: 9) {
                    if movable {
                        Image(systemName: "line.3.horizontal").font(.system(size: 10)).opacity(0.7)
                    }
                    if display.preview || display.phase == .listening {
                        Circle().fill(display.preview ? OVKTheme.ivory : OVKTheme.amber).frame(width: 8, height: 8)
                            .shadow(color: display.preview ? .clear : OVKTheme.amber.opacity(0.45), radius: 3)
                            .accessibilityHidden(true)
                        Text(display.preview ? "Preview" : display.elapsed).font(.system(size: 12, weight: .medium)).monospacedDigit().fixedSize()
                        liveLevels
                    } else {
                        ProgressView().controlSize(.small)
                        Text(display.status).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay {
                        if movable {
                            DragArea { window in
                                guard let screen = window.screen ?? NSScreen.main else { return }
                                app.moveBadge(frame: window.frame, visible: screen.visibleFrame, display: screen.identifierNumber)
                            }
                        }
                    }
                if display.preview {
                    Button("Done") { app.preview(false) }.foregroundStyle(OVKTheme.ivory)
                } else {
                    if display.phase == .listening { stopControl }
                }
            }
        }.buttonStyle(.plain).font(.callout.bold()).foregroundStyle(OVKTheme(scheme: .dark).ink)
            .padding(.horizontal, isNotch ? 10 : 14)
            .frame(width: rect.width, height: rect.height)
            .padding(.top, display.layout.overlap)
            .background(BadgeMaterial(shape: BadgeOutline(docked: isNotch, layout: display.layout))).colorScheme(.dark)
    }

    private var stopControl: some View {
        Button {
            if display.preview { app.preview(false) } else { app.toggle() }
        } label: {
            Circle().fill(Color(red: 0.95, green: 0.235, blue: 0.25)).frame(width: 20, height: 20)
                .overlay(RoundedRectangle(cornerRadius: 1.9).fill(.white).frame(width: 8, height: 8))
                .frame(width: 26, height: 30).contentShape(Rectangle())
        }
        .help(display.preview ? "End preview" : "Stop and transcribe")
        .accessibilityLabel(display.preview ? "End preview" : "Stop and transcribe")
    }

    // The timer and stop control never move when a level changes.
    private var dockedControls: some View {
        let recording = display.preview || display.phase == .listening
        return ZStack {
            if recording || display.phase == .starting {
                liveLevels
            } else {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.mini)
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
        // Preserve the center of the waveform on unusually narrow cutouts.
        let count = isNotch && display.layout.controls.width < 190 ? 9 : 13
        return HStack(spacing: 2) {
            ForEach(0..<count, id: \.self) { index in
                let amplitude = values[values.count - count + index]
                Capsule().fill(Color.white).frame(width: 3, height: 3.5 + amplitude * 16)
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
    private let aperture = CALayer()
    private let backing = CAShapeLayer()
    private var extensionWidth: CGFloat = 0
    private var surface: NSView?
    private var retirement: Task<Void, Never>?
    private let reveal = "reveal"
    private let controls = "controls"
    private(set) var shown = false
    private var lastAnimated = false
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
        aperture.backgroundColor = NSColor.black.cgColor
        aperture.cornerRadius = 18
        aperture.cornerCurve = .continuous
        aperture.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        aperture.anchorPoint = CGPoint(x: 0.5, y: 1)
        return crop
    }

    private func reset() {
        backing.removeFromSuperlayer()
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
        aperture.bounds = CGRect(x: 0, y: 0, width: closed ? frame.width - 2 * extensionWidth : frame.width, height: closed ? overlap : frame.height)
        crop.mask = aperture
        let cameraWidth = frame.width - 2 * extensionWidth
        let row = frame.height - overlap
        let path = CGMutablePath()
        path.addRect(CGRect(x: 0, y: 0, width: frame.width, height: row))
        if overlap > 0 {
            path.addRect(CGRect(x: extensionWidth, y: row, width: cameraWidth, height: overlap))
        }
        backing.frame = crop.bounds
        backing.path = path
        backing.fillColor = NSColor.black.cgColor
        crop.insertSublayer(backing, at: 0)
        surface?.layer?.opacity = closed ? 0 : 1
    }

    @discardableResult private func animate(height: CGFloat, entering: Bool) -> CABasicAnimation? {
        guard let layer = surface?.layer, height > overlap else { return nil }
        let current = aperture.presentation()?.bounds ?? aperture.bounds
        let alpha = layer.presentation()?.opacity ?? layer.opacity
        let end: CGFloat = entering ? height : overlap
        let fraction = min(1, abs(end - current.height) / (height - overlap))
        let duration = (entering ? 0.39 : 0.22) * max(0.35, sqrt(fraction))
        // An implicit start time is resolved separately at each commit. A
        // first-display recommit can replay the opening from the closed mask.
        // Pin both animations to one instant in their respective layer clocks.
        let start = CACurrentMediaTime()
        let growth = CABasicAnimation(keyPath: "bounds")
        growth.beginTime = aperture.convertTime(start, from: nil)
        growth.fromValue = NSValue(rect: current)
        let width = layer.bounds.width - (entering ? 0 : 2 * extensionWidth)
        let finalBounds = CGRect(x: 0, y: 0, width: width, height: end)
        growth.toValue = NSValue(rect: finalBounds)
        growth.duration = duration
        growth.timingFunction = entering ? CAMediaTimingFunction(controlPoints: 0.22, 0.49, 0.22, 1) :
            CAMediaTimingFunction(controlPoints: 0.44, 0, 0.68, 0.8)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = alpha
        fade.toValue = entering ? 1 : 0
        fade.beginTime = layer.convertTime(start, from: nil) + (entering ? duration * 0.17 : 0)
        fade.duration = duration * (entering ? 0.62 : 0.46)
        fade.fillMode = .backwards
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        aperture.bounds = finalBounds
        layer.opacity = entering ? 1 : 0
        aperture.add(growth, forKey: reveal)
        layer.add(fade, forKey: controls)
        CATransaction.commit()
        CATransaction.flush()
        return growth
    }

    // Measure only the part visible below the camera, including when reversing.
    var visibleWidth: CGFloat? { aperture.presentation()?.bounds.width }
    var visibleHeight: CGFloat? { aperture.presentation().map { $0.bounds.height - overlap } }
    var anchored: Bool {
        guard let crop = surface?.superview, !crop.isFlipped, crop.layer?.mask === aperture else { return false }
        return aperture.anchorPoint.y == 1 && aperture.position.y == crop.bounds.height
    }
    var animating: Bool { aperture.animation(forKey: reveal) != nil }

    @discardableResult func show(_ panel: NSPanel, at layout: IndicatorLayout, animated: Bool, present: Bool = true) -> CABasicAnimation? {
        let frame = layout.frame
        let returning = retirement != nil
        retirement?.cancel()
        retirement = nil
        let moved = panel.frame != frame || overlap != layout.overlap || extensionWidth != layout.extensionWidth
        overlap = layout.overlap
        extensionWidth = layout.extensionWidth
        if moved { panel.setFrame(frame, display: false) }
        let shouldAnimate = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        panel.ignoresMouseEvents = false
        if shown && (!present || panel.isVisible) && !moved && lastAnimated == shouldAnimate { return nil }
        let starting = !shown || (present && !panel.isVisible)
        shown = true
        lastAnimated = shouldAnimate
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if !returning || !shouldAnimate || moved {
            reset()
            if shouldAnimate { prepare(frame, closed: starting) }
        }
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
        if present && !panel.isVisible { panel.orderFrontRegardless() }
        CATransaction.commit()
        // Commit a closed mask before starting the clock. Ordering a cold
        // window can take an unpredictable amount of time on its first frame.
        CATransaction.flush()
        if starting && shouldAnimate { return animate(height: frame.height, entering: true) }
        return nil
    }

    func hide(_ panel: NSPanel, animated: Bool) {
        guard shown else { return }
        shown = false
        panel.ignoresMouseEvents = true
        guard animated, lastAnimated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            panel.orderOut(nil)
            reset()
            return
        }
        animate(height: panel.frame.height, entering: false)
        retirement = Task { [weak self, weak panel] in
            do { try await Task.sleep(for: .milliseconds(245)) } catch { return }
            guard let self, !self.shown else { return }
            panel?.orderOut(nil)
            self.reset()
            self.retirement = nil
        }
    }
}
