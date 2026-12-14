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

struct RecordingBadge: View {
    @ObservedObject var app: Controller
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var style: BadgeStyle { app.settings.badge.style }
    private var isNotch: Bool { app.settings.badge.position == .notch }
    private var recording: Bool { app.previewing || app.phase == .listening }
    static func size(for options: IndicatorOptions) -> CGSize {
        let width: CGFloat = options.style == .minimal ? 180 : 250
        return CGSize(width: width - (options.showsDragHandle ? 0 : 18), height: options.position == .notch ? 44 : 46)
    }

    var body: some View {
        let rect = Self.size(for: app.settings.badge)
        HStack(spacing: 10) {
            HStack(spacing: 9) {
                if app.settings.badge.showsDragHandle {
                    Image(systemName: "line.3.horizontal").font(.system(size: 10)).opacity(0.55)
                }
                if recording {
                    Circle().fill(app.previewing ? OVKTheme.ivory : OVKTheme.amber).frame(width: 9, height: 9)
                        .shadow(color: app.previewing ? .clear : OVKTheme.amber.opacity(0.45), radius: 3)
                        .accessibilityHidden(true)
                    Text(app.previewing ? "Preview" : app.time).font(.system(size: 12, weight: .medium)).monospacedDigit()
                    if style != .minimal {
                        TimelineView(.animation(minimumInterval: 0.08, paused: !app.previewing || reduceMotion)) { context in
                            let time = app.previewing ? context.date.timeIntervalSinceReferenceDate : app.seconds
                            let level = app.previewing ? (reduceMotion ? 0.58 : 0.5 + sin(time * 3) * 0.35) : app.level
                            visual(time: reduceMotion ? 0 : time, level: level)
                        }
                    }
                } else if app.idle {
                    Image(systemName: "waveform").foregroundStyle(.secondary)
                } else {
                    ProgressView().controlSize(.small).colorScheme(.dark)
                    Text(app.statusText).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(DragArea { window in
                    guard let screen = window.screen ?? NSScreen.main else { return }
                    app.moveBadge(frame: window.frame, visible: screen.visibleFrame, display: screen.identifierNumber)
                })
            if app.previewing {
                Button("Done") { app.preview(false) }.font(.callout.bold()).buttonStyle(.plain).foregroundStyle(OVKTheme.ivory)
            } else if !app.idle {
                if app.phase == .listening {
                    Button { app.toggle() } label: {
                        Circle().fill(OVKTheme.amber).frame(width: 23, height: 23)
                            .overlay(RoundedRectangle(cornerRadius: 2).fill(OVKTheme.charcoal).frame(width: 9, height: 9))
                    }.buttonStyle(.plain).help("Stop and transcribe").accessibilityLabel("Stop and transcribe")
                }
                Button { app.cancel() } label: {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .medium)).frame(width: 19, height: 20).contentShape(Rectangle())
                }.buttonStyle(.plain).help("Discard dictation").accessibilityLabel("Discard dictation")
            }
        }.foregroundStyle(OVKTheme(scheme: .dark).ink).padding(.horizontal, 14)
            .frame(width: rect.width, height: rect.height)
            .background(Color(white: 0.032), in: UnevenRoundedRectangle(topLeadingRadius: isNotch ? 0 : 22,
                        bottomLeadingRadius: 22, bottomTrailingRadius: 22, topTrailingRadius: isNotch ? 0 : 22))
            .colorScheme(.dark)
    }

    private func visual(time: Double, level: Double) -> some View {
        HStack(spacing: 2) {
            ForEach(0..<12, id: \.self) { n in
                let wave = 0.45 + 0.55 * abs(sin(Double(n) * 0.77 + time * 7))
                let height = style == .waveform ? 4 + 20 * wave * level : Double(n + 5)
                Capsule().fill(style == .meter && level * 12 < Double(n + 1) ? Color.white.opacity(0.19) : (app.previewing ? OVKTheme.ivory : OVKTheme.amber))
                    .frame(width: 3, height: height)
            }
        }.frame(width: 60, height: 25).accessibilityHidden(true)
    }
}

// The panel stays put. Move only its contents inside a clipped surface, so
// the menu bar remains clear and a fast Starting → Listening cannot snap it.
@MainActor final class BadgeMotion {
    private var surface: NSView?
    private var retirement: Task<Void, Never>?
    private let motionKey = "reveal"
    private(set) var shown = false

    func host(_ badge: RecordingBadge) -> NSView {
        let crop = NSView(frame: NSRect(x: 0, y: 0, width: 250, height: 44))
        crop.wantsLayer = true
        crop.layer?.masksToBounds = true
        let view = NSHostingView(rootView: badge)
        view.sizingOptions = []
        view.frame = crop.bounds
        view.autoresizingMask = [.width, .height]
        view.wantsLayer = true
        crop.addSubview(view)
        surface = view
        return crop
    }

    private func slide(_ panel: NSPanel, entering: Bool, reversing: Bool) {
        guard let layer = surface?.layer else { return }
        let distance = panel.frame.height
        let shift = CABasicAnimation(keyPath: "transform.translation.y")
        let previous = reversing ? layer.presentation()?.transform.m42 : nil
        shift.fromValue = previous ?? (entering ? distance : 0)
        shift.toValue = entering ? 0 : distance
        shift.duration = entering ? 0.31 : 0.19
        shift.timingFunction = entering ? CAMediaTimingFunction(controlPoints: 0.16, 0.9, 0.28, 1) :
            CAMediaTimingFunction(controlPoints: 0.45, 0, 0.82, 0.42)
        shift.fillMode = .forwards
        shift.isRemovedOnCompletion = entering
        layer.add(shift, forKey: motionKey)
    }

    var animating: Bool { surface?.layer?.animation(forKey: motionKey) != nil }

    func show(_ panel: NSPanel, at frame: CGRect, animated: Bool, present: Bool = true) {
        let returning = retirement != nil
        retirement?.cancel()
        retirement = nil
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        panel.ignoresMouseEvents = false
        guard !shown || (present && !panel.isVisible) else { return }
        shown = true
        panel.contentView?.layoutSubtreeIfNeeded()
        if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            slide(panel, entering: true, reversing: returning)
        } else { surface?.layer?.removeAnimation(forKey: motionKey) }
        if present && !panel.isVisible { panel.orderFrontRegardless() }
        // Commit before microphone or Accessibility setup can occupy the main run loop.
        CATransaction.flush()
    }

    func hide(_ panel: NSPanel, animated: Bool) {
        guard shown else { return }
        shown = false
        panel.ignoresMouseEvents = true
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            panel.orderOut(nil)
            surface?.layer?.removeAnimation(forKey: motionKey)
            return
        }
        slide(panel, entering: false, reversing: true)
        retirement = Task { [weak self, weak panel] in
            do { try await Task.sleep(for: .milliseconds(195)) } catch { return }
            guard let self, !self.shown else { return }
            panel?.orderOut(nil)
            self.surface?.layer?.removeAnimation(forKey: self.motionKey)
            self.retirement = nil
        }
    }
}
