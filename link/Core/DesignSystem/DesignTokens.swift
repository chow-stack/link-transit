import SwiftUI

// Link's design tokens. DESIGN.md at the repository root explains when to
// use each one.
//
// The idea in one line: the chrome is quiet and native, and the route colors
// are the loudest thing on screen, like transit signs.

// MARK: - Color

extension Color {
    /// The one tint. Use it only for things you can tap and for selection.
    /// The app root sets it as `.tint`, so most controls pick it up without
    /// naming it.
    static let brand = Color("PrimaryAccent")

    // Surfaces. System colors, so light, dark and Increase Contrast work.

    /// Behind grouped content: sheets, settings, lists.
    static let canvas = Color(uiColor: .systemGroupedBackground)
    /// A grouped row or card on `canvas`.
    static let surface = Color(uiColor: .secondarySystemGroupedBackground)
    /// A field or a quiet block inside a `surface`.
    static let surfaceInset = Color(uiColor: .tertiarySystemGroupedBackground)
    /// Hairlines between rows and around floating controls.
    static let hairline = Color(uiColor: .separator)

    // Status. Each color means one thing everywhere in the app.

    /// Severe disruption, errors, destructive actions.
    static let statusSevere = Color(uiColor: .systemRed)
    /// Detours, delays, data that is paused.
    static let statusWarning = Color(uiColor: .systemOrange)
    /// Live data, service running normally.
    static let statusLive = Color(uiColor: .systemGreen)
    /// Saved items: the favorite heart. Pink, as in Apple's own apps, so a
    /// heart is never confused with an error.
    static let favorite = Color(uiColor: .systemPink)
    /// Informational notices. Neutral on purpose: info is not an alarm.
    static let statusInfo = Color(uiColor: .secondaryLabel)

    // Bus systems. Used only for the bus-system icons on the Routes tab, so a
    // rider can tell the two systems apart at a glance. Never for chrome.

    /// IU Campus Bus: IU Crimson (#990000, brand.iu.edu). A little lighter
    /// in dark mode so the tile does not sink into the black background.
    static let agencyIU = Color(light: 0x990000, dark: 0xB31B1B)
    /// Bloomington Transit: BT green (#176E42, bloomingtontransit.com).
    static let agencyBT = Color(light: 0x176E42, dark: 0x1F8A54)

    /// A color with separate light and dark values, given as 0xRRGGBB.
    private init(light: UInt32, dark: UInt32) {
        func rgb(_ hex: UInt32) -> UIColor {
            UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
        }
        self.init(uiColor: UIColor { $0.userInterfaceStyle == .dark ? rgb(dark) : rgb(light) })
    }
}

// MARK: - Spacing and shape

/// A 4-point spacing scale. Use these instead of one-off numbers.
enum Space {
    static let xxs: CGFloat = 2
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 20
    static let xxl: CGFloat = 24
    static let xxxl: CGFloat = 32
}

/// Corner radii. Always `.continuous` corners.
enum Radius {
    /// Route badges, small tags.
    static let badge: CGFloat = 8
    /// Buttons and fields inside a card.
    static let control: CGFloat = 10
    /// Cards and grouped blocks.
    static let card: CGFloat = 16
}

// MARK: - Typography

// Text uses the system text styles (Large Title … Caption 2) so it follows
// Dynamic Type. The roles below are the only additions. Never use a fixed
// `.system(size:)` for text; use `scaledFont` when a size has no style.

extension Font {
    /// Route numbers ("2S", "B"): SF Pro Bold at its normal width, with
    /// fixed-width digits so "1" and "10" sit evenly in a column.
    static func routeNumber(compact: Bool = false) -> Font {
        (compact ? Font.caption : Font.headline).weight(.bold).monospacedDigit()
    }

    /// Countdown numbers ("4 min"). Rounded, so times read as friendly and
    /// distinct from labels. Pair with `.monospacedDigit()`.
    static let countdown = Font.system(.title2, design: .rounded).weight(.bold)

    /// Small countdowns inside a row.
    static let countdownSmall = Font.system(.subheadline, design: .rounded).weight(.semibold)
}

/// A fixed design size that still scales with Dynamic Type.
private struct ScaledFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    private let weight: Font.Weight
    private let design: Font.Design

    init(size: CGFloat, weight: Font.Weight, design: Font.Design, relativeTo style: Font.TextStyle) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
        self.weight = weight
        self.design = design
    }

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: weight, design: design))
    }
}

extension View {
    /// Use for hero numbers and large symbols that have no text style.
    func scaledFont(
        size: CGFloat,
        weight: Font.Weight = .regular,
        design: Font.Design = .default,
        relativeTo style: Font.TextStyle = .body
    ) -> some View {
        modifier(ScaledFont(size: size, weight: weight, design: design, relativeTo: style))
    }
}

// MARK: - Surfaces

extension View {
    /// A grouped card: a solid system surface with continuous corners.
    /// No border and no tint; separation comes from the canvas behind it.
    func cardSurface(cornerRadius: CGFloat = Radius.card) -> some View {
        background(Color.surface, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    /// A control that floats over the map (filter, alerts, search).
    /// Liquid Glass on iOS 26; a thick material with a soft shadow before it.
    @ViewBuilder
    func floatingControl<S: SwiftUI.Shape>(in shape: S) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular.interactive(), in: shape)
        } else {
            background(.regularMaterial, in: shape)
                .overlay(shape.stroke(Color.hairline.opacity(0.5), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
        }
    }

    /// A panel that floats over the map but is not a control (banners).
    /// Standard material on every version: Apple keeps Liquid Glass for
    /// controls and navigation.
    func floatingPanel(cornerRadius: CGFloat = Radius.card) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return background(.regularMaterial, in: shape)
            .overlay(shape.stroke(Color.hairline.opacity(0.5), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
    }
}
