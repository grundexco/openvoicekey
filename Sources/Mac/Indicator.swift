import AppKit
import SwiftUI

private final class Grip: NSView {
    private var offset = CGPoint.zero
    var drop: (NSWindow) -> Void = { _ in }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let mouse = NSEvent.mouseLocation
        offset = CGPoint(x: mouse.x - window.frame.minX, y: mouse.y - window.frame.minY)
    }
    override func mouseDragged(with event: NSEvent) {
        let mouse = NSEvent.mouseLocation
        window?.setFrameOrigin(CGPoint(x: mouse.x - offset.x, y: mouse.y - offset.y))
    }
    override func mouseUp(with event: NSEvent) {
        if let window { drop(window) }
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
    private var style: BadgeStyle { app.settings.badge.style }
    private var isNotch: Bool { app.settings.badge.position == .notch }
    private var recording: Bool { app.previewing || app.phase == .listening }
    static func size(for options: IndicatorOptions) -> CGSize {
        CGSize(width: options.style == .minimal ? 180 : 250, height: options.position == .notch ? 44 : 46)
    }

    var body: some View {
        let rect = Self.size(for: app.settings.badge)
        HStack(spacing: 10) {
            HStack(spacing: 9) {
                Image(systemName: "line.3.horizontal").font(.system(size: 10)).opacity(0.55)
                if recording {
                    Circle().fill(app.previewing ? Color.cyan : .red).frame(width: 9, height: 9)
                    Text(app.previewing ? "Preview" : app.time).font(.system(size: 12, weight: .medium)).monospacedDigit()
                    if style != .minimal {
                        TimelineView(.animation(minimumInterval: 0.08, paused: !app.previewing)) { context in
                            let time = app.previewing ? context.date.timeIntervalSinceReferenceDate : app.seconds
                            let level = app.previewing ? 0.5 + sin(time * 3) * 0.35 : app.level
                            visual(time: time, level: level)
                        }
                    }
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
                Button("Done") { app.preview(false) }.font(.callout.bold()).buttonStyle(.plain).foregroundStyle(.cyan)
            } else {
                if app.phase == .listening {
                    Button { app.toggle() } label: {
                        Image(systemName: "stop.circle.fill").font(.system(size: 23)).foregroundStyle(.red)
                    }.buttonStyle(.plain).help("Stop and transcribe").accessibilityLabel("Stop and transcribe")
                }
                Button { app.cancel() } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 19)).foregroundStyle(.white.opacity(0.7))
                }.buttonStyle(.plain).help("Discard dictation").accessibilityLabel("Discard dictation")
            }
        }.foregroundStyle(.white).padding(.horizontal, 14)
            .frame(width: rect.width, height: rect.height)
            .background(.black, in: UnevenRoundedRectangle(topLeadingRadius: isNotch ? 0 : 22,
                        bottomLeadingRadius: 22, bottomTrailingRadius: 22, topTrailingRadius: isNotch ? 0 : 22))
            .colorScheme(.dark)
    }

    private func visual(time: Double, level: Double) -> some View {
        HStack(spacing: 2) {
            ForEach(0..<12, id: \.self) { n in
                let wave = 0.45 + 0.55 * abs(sin(Double(n) * 0.77 + time * 7))
                let height = style == .waveform ? 4 + 20 * wave * level : Double(n + 5)
                Capsule().fill(style == .meter && level * 12 < Double(n + 1) ? Color.white.opacity(0.19) : .cyan)
                    .frame(width: 3, height: height)
            }
        }.frame(width: 60, height: 25).accessibilityHidden(true)
    }
}
