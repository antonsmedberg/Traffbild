import SwiftUI
import TraffbildCore
import UIKit

// The app's design tokens, designed dark first: a near-black range, solid cards, warm text
// and one signal-orange accent. Glass is only for controls; the target and the score are
// solid. Contrast ratios are WCAG, against the ground unless said otherwise.

enum Palette {
    /// The page behind everything.
    static let ground = Color(light: 0xF4F3EF, dark: 0x0F100E)
    /// Cards, the scoreboard and the strip: solid, never glass.
    static let surface = Color(light: 0xFFFFFF, dark: 0x1A1B18)
    /// A control or a quiet fill on a card.
    static let raised = Color(light: 0xECEAE4, dark: 0x262722)
    static let line = Color(light: 0xD9D6CF, dark: 0x2E2F2A)
    /// Text: 16.4:1 light, 16.9:1 dark.
    static let foreground = Color(light: 0x161513, dark: 0xF3F1EC)
    /// Secondary text: 6.4:1 light, 7.8:1 dark (7.1:1 and 7.0:1 on a card).
    static let muted = Color(light: 0x5B5852, dark: 0xA9A59C)
    /// The one accent, signal orange: fills, marks and large numbers (5.3:1 on the dark
    /// ground, only 3.2:1 on the light one, so small orange text uses `accentText`).
    static let accent = Color(hex: 0xE8590C)
    /// The accent as small text: 5.7:1 light, 7.4:1 dark.
    static let accentText = Color(light: 0xA83C04, dark: 0xFF7A3D)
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

/// Corner radii: small for boxes inside a card, card for cards and content buttons. Glass
/// controls keep the system's capsules and circles.
enum Radius {
    static let small = 6.0
    static let card = 12.0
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
    static let doubt = Color(hex: 0xF2A93B)
    static let centre = Color(hex: 0xE8590C)
    static let region = Color(hex: 0x3B82C4)
}

extension Verdict {
    /// Signal orange, amber or neutral grey (SPEC v4), as text and as the pill's tint.
    var text: Color {
        switch self {
        case .sure: Color(light: 0xA83C04, dark: 0xFF9A62)
        // Darker than SPEC's amber text in light: on its pill it measures 6.7:1, where
        // #85560C measured 5.0:1 and failed Xcode's audit of the rendered caption.
        case .likely: Color(light: 0x6B4400, dark: 0xEDBE6A)
        case .nothingSure: Color(light: 0x58544D, dark: 0xB8B3A8)
        }
    }

    var tint: Color {
        switch self {
        case .sure: Color(hex: 0xE8590C)
        case .likely: Color(hex: 0xD99A2B)
        case .nothingSure: Color(hex: 0x8A857B)
        }
    }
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

    init(light: UInt32, dark: UInt32) {
        self.init(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, alpha: 1)
        })
    }
}

/// A card: the surface with a thin line round it.
struct SheetStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(Space.two)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: Radius.card))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Palette.line, lineWidth: 1)
            }
    }
}

extension View {
    func sheetStyle() -> some View {
        modifier(SheetStyle())
    }
}

/// The main content button: the accent with a near-black label, in sentence case.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 44)
            .foregroundStyle(Palette.onAccent)
            .background(Palette.accent, in: RoundedRectangle(cornerRadius: Radius.card))
            .opacity(configuration.isPressed ? 0.8 : isEnabled ? 1 : 0.45)
    }
}

/// A quieter content button: a raised fill with a thin line round it.
struct SecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, Space.two)
            .frame(minHeight: 44)
            .foregroundStyle(Palette.foreground)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: Radius.card))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.card).strokeBorder(Palette.line, lineWidth: 1)
            }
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

/// A small heading over a card's content.
struct SheetHeading: View {
    let title: LocalizedStringKey

    var body: some View {
        Text(title)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Palette.muted)
            .accessibilityAddTraits(.isHeader)
    }
}

#Preview("Knappar och rubriker") {
    VStack(spacing: Space.two) {
        SheetHeading(title: "Den här serien")
        Button("Välj foto") {}.buttonStyle(PrimaryButtonStyle())
        Button("Från Filer") {}.buttonStyle(SecondaryButtonStyle())
        IconButton(title: "Ny tavla", symbol: "plus") {}
    }
    .sheetStyle()
    .padding()
    .background(Palette.ground)
}
