import AppKit
import SwiftUI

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
    @Published var preview = false
    @Published var phase = Phase.idle
    @Published var status = ""
    @Published var elapsed = "0:00"
    @Published var level: Double = 0
    @Published var message: BadgeMessage?
    @Published var confirmingCancel = false
    func update(_ app: Controller) {
        guard !app.idle || app.previewing || app.badgeMessage != nil else { return }
        if options != app.settings.badge { options = app.settings.badge }
        preview = app.previewing
        phase = app.phase
        status = app.statusText
        message = app.badgeMessage
        confirmingCancel = app.confirmingCancel
        meter(app.time, app.level)
    }
    func meter(_ time: String, _ amplitude: Double) {
        if time != elapsed { elapsed = time }
        level = amplitude
    }
}

// The top edge meets the camera housing. Smooth shoulders flare out below it.
struct BadgeOutline: Shape {
    let docked: Bool
    func path(in rect: CGRect) -> Path {
        if !docked { return Capsule(style: .continuous).path(in: rect) }
        let shoulder: CGFloat = 16
        let radius: CGFloat = 23
        let x = rect.minX, y = rect.minY, w = rect.width, h = rect.height
        func p(_ a: CGFloat, _ b: CGFloat) -> CGPoint { CGPoint(x: x + a, y: y + b) }
        var path = Path()
        path.move(to: p(shoulder, 0))
        path.addLine(to: p(w - shoulder, 0))
        path.addCurve(to: p(w, 22), control1: p(w - shoulder, 10), control2: p(w, 7))
        path.addCurve(to: p(w - radius, h), control1: p(w, h - 9), control2: p(w - 8, h))
        path.addLine(to: p(radius, h))
        path.addCurve(to: p(0, 22), control1: p(8, h), control2: p(0, h - 9))
        path.addCurve(to: p(shoulder, 0), control1: p(0, 7), control2: p(shoulder, 10))
        path.closeSubpath()
        return path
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
        base
            .overlay(shape.fill(LinearGradient(colors: [
                .black.opacity(shape.docked ? 1 : 0.46),
                .black.opacity(opaque ? 0.9 : 0.54), .black.opacity(opaque ? 0.84 : 0.38)
            ], startPoint: .top, endPoint: .bottom)))
            .overlay(shape.fill(LinearGradient(stops: [
                .init(color: .clear, location: 0.12),
                .init(color: .white.opacity(opaque ? 0 : 0.035), location: 0.47),
                .init(color: .white.opacity(opaque ? 0 : 0.095), location: 1)
            ], startPoint: .top, endPoint: .bottom)))
            .overlay(shape.stroke(LinearGradient(colors: [
                .white.opacity(shape.docked ? 0 : 0.35), .white.opacity(0.11),
                .white.opacity(contrast == .increased ? 0.82 : 0.30)
            ], startPoint: .top, endPoint: .bottom), lineWidth: 1.25))
            .clipShape(shape)
    }
}

struct RecordingBadge: View {
    let app: Controller
    @ObservedObject var display: BadgeDisplay
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var style: BadgeStyle { display.options.style }
    private var isNotch: Bool { display.options.position == .notch }
    private var movable: Bool { display.options.canDrag(preview: display.preview) }
    static func size(for options: IndicatorOptions, message: Bool = false) -> CGSize {
        let notch = options.position == .notch
        let width: CGFloat = notch ? 252 : (options.style == .minimal && !message ? 190 : 250)
        return CGSize(width: width, height: notch ? 50 : 46)
    }

    var body: some View {
        let rect = Self.size(for: display.options, message: display.message != nil)
        HStack(spacing: 10) {
            if display.confirmingCancel {
                Circle().fill(OVKTheme.amber).frame(width: 7, height: 7).accessibilityHidden(true)
                Text("Esc again to cancel").font(.system(size: 12, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.85).accessibilityLabel("Press Escape again to cancel dictation")
                Spacer(minLength: 0)
                close("Discard dictation") { app.cancel() }
            } else if let message = display.message, message.isTrial {
                Image(systemName: message == .keyPassed ? "checkmark.circle.fill" : "keyboard")
                    .foregroundStyle(OVKTheme.amber)
                Text(message.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                close("Dismiss test status") { app.dismissMessage() }
            } else if let message = display.message {
                Image(systemName: message == .copied ? "checkmark.circle.fill" : (message == .failed ? "exclamationmark.circle" : "doc.text"))
                    .foregroundStyle(OVKTheme.amber)
                Text(message.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                Spacer(minLength: 0)
                if message == .copy || message == .access {
                    Button("Copy") { app.badgeCopy() }.foregroundStyle(OVKTheme.ivory)
                }
                if message != .copied && message != .copy {
                    Button(message == .access ? "Setup" : "View") { app.badgeReview() }.foregroundStyle(OVKTheme.ivory)
                }
                close("Dismiss") { app.dismissMessage() }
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
                        if style != .minimal {
                            TimelineView(.animation(minimumInterval: 1 / 60, paused: reduceMotion)) { context in
                                let t = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
                                let energy = display.preview ? (reduceMotion ? 0.55 : 0.5 + sin(t * 3) * 0.30) : display.level
                                visual(time: t, level: energy)
                            }
                        }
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
                    if display.phase == .listening {
                        Button { app.toggle() } label: {
                            Circle().fill(OVKTheme.amber.gradient).frame(width: 25, height: 25)
                                .overlay(RoundedRectangle(cornerRadius: 2.3).fill(OVKTheme.charcoal).frame(width: 9, height: 9))
                        }.help("Stop and transcribe").accessibilityLabel("Stop and transcribe")
                    }
                    close(app.escapeAcrossApps ? "Discard dictation · Esc twice" : "Discard dictation") { app.cancel() }
                }
            }
        }.buttonStyle(.plain).font(.callout.bold()).foregroundStyle(OVKTheme(scheme: .dark).ink)
            .padding(.horizontal, isNotch ? 21 : 14).padding(.top, isNotch ? 4 : 0)
            .frame(width: rect.width, height: rect.height)
            .background(BadgeMaterial(shape: BadgeOutline(docked: isNotch))).colorScheme(.dark)
    }

    private func close(_ name: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                .frame(width: 24, height: 24).background(.white.opacity(0.095), in: Circle())
        }.help(name).accessibilityLabel(name)
    }

    private func visual(time: Double, level: Double) -> some View {
        HStack(spacing: 2) {
            ForEach(0..<12, id: \.self) { n in
                let wave = 0.45 + 0.55 * abs(sin(Double(n) * 0.77 + time * 7))
                let height = style == .waveform ? 4 + 20 * wave * level : Double(n + 5)
                Capsule().fill(style == .meter && level * 12 < Double(n + 1) ? Color.white.opacity(0.19) : (display.preview ? OVKTheme.ivory : OVKTheme.amber))
                    .frame(width: 3, height: height)
            }
        }.frame(width: 60, height: 25)
            .animation(reduceMotion ? nil : .linear(duration: 0.105), value: display.level)
            .accessibilityHidden(true)
    }
}

// AppKit owns an unflipped clipping view and an independent motion layer.
// SwiftUI can redraw or replace its glass without resetting the transform.
@MainActor final class BadgeMotion {
    private var surface: NSView?
    private var retirement: Task<Void, Never>?
    private let motionKey = "reveal"
    private(set) var shown = false
    private var lastAnimated = false

    func host(_ badge: RecordingBadge) -> NSView {
        let crop = NSView(frame: NSRect(x: 0, y: 0, width: 252, height: 50))
        crop.wantsLayer = true
        crop.layer?.masksToBounds = true
        let stage = NSView(frame: crop.bounds)
        stage.wantsLayer = true
        stage.autoresizingMask = [.width, .height]
        let view = NSHostingView(rootView: badge)
        view.sizingOptions = []
        view.frame = stage.bounds
        view.autoresizingMask = [.width, .height]
        view.wantsLayer = true
        stage.addSubview(view)
        crop.addSubview(stage)
        surface = stage
        return crop
    }

    static func hiddenTransform(_ height: CGFloat) -> CATransform3D {
        // Start inside the camera housing. The top stays behind the clip edge.
        let above = CATransform3DMakeTranslation(0, height + 1, 0)
        return CATransform3DScale(above, 0.84, 0.94, 1)
    }

    private func slide(_ panel: NSPanel, entering: Bool, reversing: Bool) {
        guard let layer = surface?.layer else { return }
        let hidden = Self.hiddenTransform(panel.frame.height)
        let from = (reversing ? layer.presentation()?.transform : nil) ?? (entering ? hidden : CATransform3DIdentity)
        let end = entering ? CATransform3DIdentity : hidden
        let glide = CABasicAnimation(keyPath: "transform")
        glide.fromValue = NSValue(caTransform3D: from)
        glide.toValue = NSValue(caTransform3D: end)
        glide.duration = entering ? 0.385 : 0.225
        glide.timingFunction = entering ? CAMediaTimingFunction(controlPoints: 0.20, 0.80, 0.18, 1) :
            CAMediaTimingFunction(controlPoints: 0.36, 0, 0.7, 0.55)
        glide.fillMode = .both
        glide.isRemovedOnCompletion = entering
        layer.add(glide, forKey: motionKey)
    }

    var visibleOffset: CGFloat? { surface?.layer?.presentation()?.transform.m42 }
    var animating: Bool { surface?.layer?.animation(forKey: motionKey) != nil }

    func show(_ panel: NSPanel, at frame: CGRect, animated: Bool, present: Bool = true) {
        let returning = retirement != nil
        retirement?.cancel()
        retirement = nil
        if panel.frame != frame { panel.setFrame(frame, display: false) }
        panel.ignoresMouseEvents = false
        let animate = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        if shown && (!present || panel.isVisible) {
            if !animate { surface?.layer?.removeAnimation(forKey: motionKey) }
            lastAnimated = animate
            return
        }
        shown = true
        lastAnimated = animate
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.displayIfNeeded()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if animate { slide(panel, entering: true, reversing: returning) }
        else { surface?.layer?.removeAnimation(forKey: motionKey) }
        if present && !panel.isVisible { panel.orderFrontRegardless() }
        CATransaction.commit()
        CATransaction.flush()
    }

    func hide(_ panel: NSPanel, animated: Bool) {
        guard shown else { return }
        shown = false
        panel.ignoresMouseEvents = true
        guard animated, lastAnimated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            panel.orderOut(nil)
            surface?.layer?.removeAnimation(forKey: motionKey)
            return
        }
        slide(panel, entering: false, reversing: true)
        retirement = Task { [weak self, weak panel] in
            do { try await Task.sleep(for: .milliseconds(235)) } catch { return }
            guard let self, !self.shown else { return }
            panel?.orderOut(nil)
            self.surface?.layer?.removeAnimation(forKey: self.motionKey)
            self.retirement = nil
        }
    }
}
