import SwiftUI

struct RouteIdentityBadge: View {
    let shortName: String
    let colorHex: String?
    var compact = false

    private var background: Color {
        guard let colorHex, !colorHex.isEmpty else { return Color.brand }
        return Color(hex: colorHex)
    }

    var body: some View {
        Text(shortName)
            .font(.routeNumber(compact: compact))
            .monospacedDigit()
            .lineLimit(1)
            .foregroundStyle(foregroundColor)
            .padding(.horizontal, compact ? 8 : 10)
            .padding(.vertical, compact ? 4 : 6)
            .background(background, in: RoundedRectangle(cornerRadius: Radius.badge, style: .continuous))
            .accessibilityLabel("Route \(shortName)")
    }

    private var foregroundColor: Color { Color.readableText(onHex: colorHex) }
}

extension Color {
    /// White or black, whichever reads better on a route color given as hex.
    /// White when the hex is missing or invalid (routes default to brand).
    static func readableText(onHex colorHex: String?) -> Color {
        guard let colorHex else { return .white }
        let hex = colorHex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard hex.count == 6, let value = UInt64(hex, radix: 16) else { return .white }
        let red = Double((value >> 16) & 0xff) / 255
        let green = Double((value >> 8) & 0xff) / 255
        let blue = Double(value & 0xff) / 255
        let luminance = 0.2126 * red + 0.7152 * green + 0.0722 * blue
        return luminance > 0.62 ? .black : .white
    }
}
