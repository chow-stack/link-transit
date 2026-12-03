import MapKit

/// Stop names on the map, shown under the dots at close zoom.
enum StopLabel {
    /// Names show when the map is narrower than this. About six blocks:
    /// at this width the names near the IMU and on 10th Street still fit.
    static let maxVisibleWidthMeters = 700.0

    /// True when the region is narrow enough for stop names.
    static func isCloseZoom(_ region: MKCoordinateRegion) -> Bool {
        let metersPerDegree = 111_320.0 * cos(region.center.latitude * .pi / 180)
        return region.span.longitudeDelta * metersPerDegree < maxVisibleWidthMeters
    }

    /// The name without a trailing note in parentheses. IU names end with
    /// "(IN)" or "(OUT)" for the direction; the map has no room for it, and
    /// the stop sheet keeps the full name.
    static func shortName(_ name: String) -> String {
        guard name.hasSuffix(")"), let open = name.lastIndex(of: "(") else { return name }
        let trimmed = name[..<open].trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? name : trimmed
    }
}
