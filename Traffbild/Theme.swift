import SwiftUI
import TraffbildCore
import UIKit

/// The web page's design tokens (web/page.html), light and dark.
enum Palette {
    /// Firing-line concrete.
    static let ground = Color(light: 0xE6E4DF, dark: 0x121311)
    /// The score sheet.
    static let surface = Color(light: 0xF4F3EF, dark: 0x1B1C19)
    static let raised = Color(light: 0xFFFFFF, dark: 0x23241F)
    static let line = Color(light: 0xCBC7BE, dark: 0x36372F)
    /// Matte target black.
    static let foreground = Color(light: 0x1B1A19, dark: 0xECE9E2)
    /// A shade darker than the web's #67635C / #A09B90, so small grey text keeps its
    /// contrast once antialiased (Xcode's accessibility audit measures the rendered text).
    static let muted = Color(light: 0x55524C, dark: 0xB3AEA3)
    /// Range-flag red: live shots and the group centre.
    static let fire = Color(light: 0xC8361C, dark: 0xFF6E4E)
    /// Blue for regions and charts.
    static let data = Color(light: 0x2A61CF, dark: 0x78A6FF)
    static let good = Color(light: 0x2E7A4C, dark: 0x63C08A)
    /// The primary control: the black aiming disk with card-coloured figures.
    static let primaryBackground = Color(light: 0x1B1A19, dark: 0xEED3A2)
    static let primaryForeground = Color(light: 0xEED3A2, dark: 0x141412)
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
    /// SF Pro, condensed and bold: the score sheet's numbers.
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

/// A sheet of the score card: the surface with a thin line round it.
struct SheetStyle: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 10))
            .overlay {
                RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.line, lineWidth: 1)
            }
    }
}

extension View {
    func sheetStyle() -> some View {
        modifier(SheetStyle())
    }
}

/// The primary button: black with buff text in light, buff with black text in dark.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.display(.title2))
            .textCase(.uppercase)
            .frame(maxWidth: .infinity, minHeight: 50)
            .foregroundStyle(Palette.primaryForeground)
            .background(Palette.primaryBackground, in: RoundedRectangle(cornerRadius: 8))
            .opacity(configuration.isPressed ? 0.8 : isEnabled ? 1 : 0.45)
    }
}

/// The secondary button: raised, with a thin line round it.
struct SecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .padding(.horizontal, 14)
            .frame(minHeight: 50)
            .foregroundStyle(Palette.foreground)
            .background(Palette.raised, in: RoundedRectangle(cornerRadius: 8))
            .overlay {
                RoundedRectangle(cornerRadius: 8).strokeBorder(Palette.line, lineWidth: 1)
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

/// A small heading over a sheet's content.
struct SheetHeading: View {
    let title: LocalizedStringKey

    var body: some View {
        Text(title)
            .font(.footnote.weight(.semibold))
            .textCase(.uppercase)
            .foregroundStyle(Palette.muted)
            .accessibilityAddTraits(.isHeader)
    }
}

#Preview("Buttons and headings") {
    VStack(spacing: 12) {
        SheetHeading(title: "Den här serien")
        Button("Skjut") {}.buttonStyle(PrimaryButtonStyle())
        Button("Ångra") {}.buttonStyle(SecondaryButtonStyle())
        IconButton(title: "Ny profil", symbol: "plus") {}
    }
    .sheetStyle()
    .padding()
    .background(Palette.ground)
}
