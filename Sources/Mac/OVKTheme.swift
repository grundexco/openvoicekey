import SwiftUI

/// Local sRGB roles, scoped to the OpenVoiceKey window. Leave system focus and alert colors intact.
struct OVKTheme {
    let scheme: ColorScheme
    private var dark: Bool { scheme == .dark }
    private func pair(_ darkValue: UInt32, _ lightValue: UInt32) -> Color {
        Self.rgb(dark ? darkValue : lightValue)
    }
    private static func rgb(_ value: UInt32) -> Color {
        Color(.sRGB, red: Double(value >> 16) / 255,
              green: Double((value >> 8) & 255) / 255,
              blue: Double(value & 255) / 255, opacity: 1)
    }

    var canvas: Color    { pair(0x161616, 0xF8F7F4) }
    var rail: Color      { pair(0x1C1C1B, 0xEFEDE9) }
    var panel: Color     { pair(0x232321, 0xFFFFFF) }
    var control: Color   { pair(0x323230, 0xEAE8E3) }
    var rule: Color      { pair(0x3C3B38, 0xD9D5CE) }
    var ink: Color       { pair(0xF8F4EB, 0x23201C) }
    var secondary: Color { pair(0xB8B5AC, 0x615D56) }
    var accent: Color    { pair(0xFFAD55, 0x964000) }
    var selected: Color  { pair(0x382C20, 0xF9E7D3) }
    var danger: Color    { pair(0xFF938A, 0xAB2626) }
    // For a white label on a natively tinted prominent button in either mode.
    static let prominent = rgb(0xAA4700)
    static let amber = rgb(0xFF941F)
    static let ivory = rgb(0xFFECD2)
    static let charcoal = rgb(0x191918)
    static let radius: CGFloat = 12
    static let gutter: CGFloat = 28
    static let inset: CGFloat = 16
    static let rowRadius: CGFloat = 8
}

struct OVKRecordKey: View {
    enum Mode: CaseIterable {
        case setup, ready, listening, working, test
        var actionLabel: String {
            switch self {
            case .setup: return "Finish setup"
            case .ready: return "Start dictation"
            case .listening: return "Stop and transcribe"
            case .working: return "Cancel dictation"
            case .test: return "End shortcut test"
            }
        }
    }

    let mode: Mode
    let action: () -> Void
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(LinearGradient(colors: [Color(white: 0.20), Color(white: 0.055)],
                                         startPoint: .top, endPoint: .bottom))
                    .overlay {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.white.opacity(contrast == .increased ? 0.78 : 0.25))
                    }
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(OVKTheme.charcoal).padding(4).offset(y: -1)
                symbol.offset(y: -1)
            }
            .frame(width: 65, height: 65)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .opacity(enabled ? 1 : 0.55)
        }
        .buttonStyle(OVKKeyPress())
        .accessibilityLabel(Text(mode.actionLabel))
        .help(mode.actionLabel)
        .padding(5)
    }

    @ViewBuilder private var symbol: some View {
        switch mode {
        case .ready:
            // The idle capsule is unlit. Reserve illumination inside the app for capture.
            ZStack {
                Capsule().strokeBorder(OVKTheme.amber, lineWidth: 2.8)
                    .frame(width: 16, height: 27).offset(y: -6)
                Path { p in
                    p.move(to: CGPoint(x: 3, y: 20))
                    p.addCurve(to: CGPoint(x: 31, y: 20), control1: CGPoint(x: 3, y: 38),
                               control2: CGPoint(x: 31, y: 38))
                    p.move(to: CGPoint(x: 17, y: 33.5))
                    p.addLine(to: CGPoint(x: 17, y: 40))
                    p.move(to: CGPoint(x: 11, y: 40))
                    p.addLine(to: CGPoint(x: 23, y: 40))
                }.stroke(OVKTheme.ivory, style: StrokeStyle(lineWidth: 3.6, lineCap: .round))
            }.frame(width: 34, height: 44)
        case .listening:
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(RadialGradient(colors: [Color(red: 1, green: 0.78, blue: 0.22), OVKTheme.amber],
                                     center: .center, startRadius: 0, endRadius: 15))
                .frame(width: 25, height: 25)
                .shadow(color: OVKTheme.amber.opacity(contrast == .increased ? 0 : 0.32), radius: 6)
        case .working, .setup, .test:
            Image(systemName: mode == .working ? "xmark" : (mode == .setup ? "checklist" : "keyboard"))
                .font(.system(size: 23, weight: .medium)).foregroundStyle(OVKTheme.ivory)
        }
    }
}

private struct OVKKeyPress: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(configuration.isPressed ? -0.08 : 0)
            .offset(y: configuration.isPressed && !reduceMotion ? 1 : 0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: configuration.isPressed)
    }
}
