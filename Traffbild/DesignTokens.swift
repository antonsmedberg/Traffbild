import SwiftUI
import TraffbildCore
import UIKit

// The app's design tokens, designed dark first: a near-black range, solid cards, warm text
// and one signal-orange accent. Glass is only for controls; the target and the score are
// solid. Contrast ratios are WCAG, against the ground unless said otherwise; text and lines
// get stronger values with Increase Contrast.

enum Palette {
    /// The page behind everything.
    static let ground = Color(light: 0xF4F3EF, dark: 0x0F100E)
    /// Cards, the scoreboard and the strip: solid, never glass.
    static let surface = Color(light: 0xFFFFFF, dark: 0x1A1B18)
    /// A control or a quiet fill on a card.
    static let raised = Color(light: 0xECEAE4, dark: 0x262722)
    /// Hairlines between boxes, never text. With Increase Contrast 3.1:1 light and 3.6:1 dark,
    /// as the edge of a control needs.
    static let line = Color(light: 0xD9D6CF, dark: 0x2E2F2A, increased: (light: 0x8F8B83, dark: 0x6B6C64))
    /// Text: 16.4:1 light, 16.9:1 dark.
    static let foreground = Color(light: 0x161513, dark: 0xF3F1EC)
    /// Secondary text: 6.4:1 light, 7.8:1 dark (7.1:1 and 7.0:1 on a card); with Increase
    /// Contrast 8.8:1 and 11.0:1.
    static let muted = Color(light: 0x5B5852, dark: 0xA9A59C, increased: (light: 0x46443F, dark: 0xC8C4BB))
    /// The one accent, signal orange: fills, marks and large numbers (5.3:1 on the dark
    /// ground, only 3.2:1 on the light one, so small orange text uses `accentText`).
    static let accent = Color(hex: 0xE8590C)
    /// The accent as small text: 5.7:1 light, 7.4:1 dark; with Increase Contrast 7.5:1 and 9.2:1.
    static let accentText = Color(light: 0xA83C04, dark: 0xFF7A3D, increased: (light: 0x8A3103, dark: 0xFF9B6A))
    /// Text and symbols on an accent fill: near-black, 5.1:1 (white would be 3.6:1).
    static let onAccent = Color(hex: 0x161513)
    /// Blue for regions, charts and holes not yet confirmed.
    static let data = Color(light: 0x2A61CF, dark: 0x78A6FF)
    static let good = Color(light: 0x2E7A4C, dark: 0x63C08A)
}

/// The 8-point spacing grid, with a half step for tight pairs.
enum Space {
    static let half = 4.0
    static let one = 8.0
    static let two = 16.0
    static let three = 24.0
    static let four = 32.0
}

/// Corner radii, all continuous: one card shape, as round as the system's grouped lists (about
/// 26 pt, measured on the iPhone 18 Pro simulator), and boxes inside a card concentric with it
/// at the card's padding. Buttons and glass controls keep the system's capsules and circles.
enum Radius {
    static let card = 26.0
    static let inner = card - Space.two
}

/// Colours printed on the target and its markers: the same in light and dark (web/draw.js).
enum Ink {
    static let print = Color(hex: 0x1C1B1B)
    /// The lane behind the card.
    static let backdrop = Color(hex: 0x1E1C19)
    /// Buff target card.
    static let card = Color(hex: 0xEED3A2)
    static let hole = Color(hex: 0xF4F1EA)
    static let holeEdge = Color(hex: 0x121110)
    static let centre = Color(hex: 0xE8590C)
    static let region = Color(hex: 0x3B82C4)
}

extension Font {
    /// SF Pro, condensed and bold: the numbers.
    static func display(_ style: Font.TextStyle) -> Font {
        .system(style, weight: .bold).width(.condensed)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    /// One colour for light and one for dark, and stronger ones where Increase Contrast is on.
    init(light: UInt32, dark: UInt32, increased: (light: UInt32, dark: UInt32)? = nil) {
        self.init(uiColor: UIColor { traits in
            let strong = traits.accessibilityContrast == .high ? increased : nil
            let hex = traits.userInterfaceStyle == .dark ? strong?.dark ?? dark : strong?.light ?? light
            return UIColor(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, alpha: 1)
        })
    }
}

/// A card: the solid surface, set off from the ground by its colour alone; with Increase
/// Contrast, a line round it too.
struct SheetStyle: ViewModifier {
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content
            .padding(Space.two)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.surface, in: .rect(cornerRadius: Radius.card))
            .overlay {
                if contrast == .increased {
                    RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Palette.line, lineWidth: 1)
                }
            }
    }
}

extension View {
    func sheetStyle() -> some View {
        modifier(SheetStyle())
    }
}

/// The main content button: the accent with a near-black label, in sentence case, a capsule
/// like the system's buttons.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(Palette.onAccent)
            .background(Palette.accent, in: .capsule)
            .opacity(configuration.isPressed ? 0.8 : isEnabled ? 1 : 0.45)
    }
}

/// A quieter content button: a raised capsule with a thin line round it.
struct SecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, Space.two)
            .frame(minHeight: 44)
            .foregroundStyle(Palette.foreground)
            .background(Palette.raised, in: .capsule)
            .overlay { Capsule().strokeBorder(Palette.line, lineWidth: 1) }
            .opacity(configuration.isPressed ? 0.7 : isEnabled ? 1 : 0.45)
    }
}

/// A button that shows only its symbol, with a hit area of at least 44 points.
struct IconButton: View {
    let title: LocalizedStringKey
    let symbol: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
    }
}

#Preview("Knappar") {
    VStack(spacing: Space.two) {
        Button("Välj foto") {}.buttonStyle(PrimaryButtonStyle())
        Button("Från Filer") {}.buttonStyle(SecondaryButtonStyle())
        IconButton(title: "Ny tavla", symbol: "plus") {}
    }
    .sheetStyle()
    .padding()
    .background(Palette.ground)
}
