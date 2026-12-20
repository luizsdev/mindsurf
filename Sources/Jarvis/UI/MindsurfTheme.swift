import AppKit
import SwiftUI

/// Mindsurf's colors and surfaces. The system draws the glass; this file only tints it.
/// Nothing here paints bevels, outlines or drop shadows. See docs/design-system.md.
enum MindsurfTheme {
    /// Groups and fields are faint fills on the glass, never outlined boxes.
    static let card = dynamic(light: 0xFFFFFF, dark: 0xFFFFFF, lightAlpha: 0.50, darkAlpha: 0.08)
    static let well = dynamic(light: 0x0B3A6B, dark: 0xFFFFFF, lightAlpha: 0.07, darkAlpha: 0.10)
    static let textSecondary = dynamic(light: 0x43536A, dark: 0xDCE8F5)

    static let accent = dynamic(light: 0x0F62C4, dark: 0x9CCFFF)
    static let azure = Color(hex: 0x1B74DE)
    static let ice = Color(hex: 0x9CD2FF)

    static let success = dynamic(light: 0x157553, dark: 0x5FD9AC)
    static let warning = dynamic(light: 0x8F5305, dark: 0xF2BD62)
    static let danger = dynamic(light: 0xB93232, dark: 0xFFA5A2)

    /// Opaque chrome for the reply card and for macOS 14 and 15.
    static let chromeTop = Color(hex: 0x2B5078)
    static let chromeBottom = Color(hex: 0x17304E)

    static let controlRadius: CGFloat = 14
    static let cardRadius: CGFloat = 18

    private static func dynamic(
        light: UInt32, dark: UInt32, lightAlpha: CGFloat = 1, darkAlpha: CGFloat = 1
    ) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                ? NSColor(hex: dark, alpha: darkAlpha)
                : NSColor(hex: light, alpha: lightAlpha)
        })
    }
}

extension NSColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

extension Color {
    init(hex: UInt32) { self.init(nsColor: NSColor(hex: hex)) }
}

// MARK: - Glass

/// Real Liquid Glass on macOS 26 and later, the closest system material before that.
struct GlassFace: View {
    var radius = MindsurfTheme.controlRadius

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if #available(macOS 26.0, *) {
            Color.clear.glassEffect(.regular, in: shape)
        } else {
            shape.fill(.regularMaterial)
        }
    }
}

/// Azure crystal for the main action and the selected option, lit like the cloud. It is drawn
/// because the system turns tinted glass gray, under white text, when the window is not in front.
struct AzureFace: View {
    var body: some View {
        Capsule()
            .fill(LinearGradient(colors: [MindsurfTheme.azure, Color(hex: 0x2C86EE)], startPoint: .top, endPoint: .bottom))
            .overlay(Capsule().strokeBorder(
                LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.05), .white.opacity(0.35)],
                               startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
    }
}

/// A light azure wash. The popover supplies its own glass; a plain window asks for it here.
struct SkyBackdrop: View {
    var ownGlass = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            if ownGlass {
                if #available(macOS 26.0, *) {
                    Color.clear.glassEffect(.regular, in: Rectangle())
                } else {
                    Rectangle().fill(.regularMaterial)
                }
            }
            LinearGradient(
                colors: scheme == .dark
                    ? [Color(hex: 0x1A5A9C).opacity(0.66), Color(hex: 0x14437C).opacity(0.68)]
                    : [Color(hex: 0xC4E4FF).opacity(0.50), Color.white.opacity(0.46)],
                startPoint: .top, endPoint: .bottom
            )
        }
        .ignoresSafeArea()
    }
}

extension View {
    func mindsurfCard(radius: CGFloat = MindsurfTheme.cardRadius) -> some View {
        background(MindsurfTheme.card, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    /// Replaces the system rounded-border field.
    func mindsurfField() -> some View {
        textFieldStyle(.plain)
            .padding(.horizontal, 12)
            .frame(minHeight: 28)
            .background(MindsurfTheme.well, in: Capsule())
    }
}

// MARK: - Controls

struct MindsurfButton: ButtonStyle {
    var primary = false

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, primary: primary)
    }

    private struct Face: View {
        let configuration: Configuration
        let primary: Bool
        @Environment(\.isEnabled) private var enabled
        @Environment(\.controlSize) private var size

        var body: some View {
            let compact = size == .mini || size == .small
            configuration.label
                .font(.system(size: compact ? 12 : 13, weight: primary ? .semibold : .medium))
                .lineLimit(1)
                .foregroundStyle(primary ? Color.white : (configuration.role == .destructive ? MindsurfTheme.danger : Color.primary))
                .padding(.horizontal, compact ? 11 : 16)
                .frame(minHeight: compact ? 24 : 32)
                .background { if primary { AzureFace() } else { GlassFace(radius: 99) } }
                .contentShape(Capsule())
                .pressable(configuration.isPressed)
                .opacity(enabled ? 1 : 0.45)
        }
    }
}

/// The system switch, with its label filling the row.
struct MindsurfSwitch: ToggleStyle {
    var showsLabel = true

    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .top, spacing: 12) {
            if showsLabel {
                configuration.label
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { configuration.isOn.toggle() }
                    .accessibilityHidden(true)
            }
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
                .tint(MindsurfTheme.azure)
        }
    }
}

struct MindsurfSegments<Value: Hashable>: View {
    let label: String
    @Binding var selection: Value
    let options: [(value: Value, title: String)]

    init(_ label: String, selection: Binding<Value>, options: [(value: Value, title: String)]) {
        self.label = label
        self._selection = selection
        self.options = options
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                let selected = option.value == selection
                Button { selection = option.value } label: {
                    Text(option.title)
                        .font(.system(size: 12, weight: selected ? .semibold : .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .foregroundStyle(selected ? Color.white : MindsurfTheme.textSecondary)
                        .padding(.horizontal, 4)
                        .frame(maxWidth: .infinity)
                        .frame(height: 26)
                        .animation(MindsurfMotion.soft, value: selected)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .background {
            if let index = options.firstIndex(where: { $0.value == selection }) {
                SlidingHighlight(index: index, count: options.count) { AzureFace() }
            }
        }
        .padding(2)
        .background(MindsurfTheme.well, in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}
