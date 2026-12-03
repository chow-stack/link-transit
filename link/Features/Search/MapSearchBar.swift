import SwiftUI

/// The search pill at the bottom center of the map, above the tab bar, where
/// a thumb reaches it. It is short ("Search") so it hides little of the map.
///
/// It is a button styled as a field: tapping it opens `SearchSheet`, which
/// holds the real, focused search field. After a place search, the bar shows
/// the place name and a clear button instead of the placeholder.
struct MapSearchBar: View {
    let place: SearchedPlace?
    let onSearch: () -> Void
    /// Shows the pinned place and its nearest stop again.
    let onShowPlace: () -> Void
    /// Removes the pin. The map camera does not move.
    let onClearPlace: () -> Void

    @ScaledMetric(relativeTo: .body) private var minHeight = 48
    @ScaledMetric(relativeTo: .body) private var maxPlaceWidth = 260

    var body: some View {
        HStack(spacing: 0) {
            if let place {
                Button(action: onShowPlace) {
                    label(icon: "building.2.fill", text: place.name, isPlaceholder: false)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(place.name)
                .accessibilityHint("Shows the nearest stop")

                Button(action: onClearPlace) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.body)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear \(place.name)")
            } else {
                Button(action: onSearch) {
                    label(icon: "magnifyingglass", text: "Search", isPlaceholder: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Search")
                .accessibilityValue(Self.placeholder)
                .accessibilityHint("Opens search")
            }
        }
        .frame(minHeight: minHeight)
        // Hugs its content instead of filling the row.
        .fixedSize()
        // Same surface as every control over the map. The map is muted, so
        // route lines no longer fight the text behind the glass.
        .floatingControl(in: Capsule())
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .animation(.snappy, value: place)
    }

    /// Shared with the search sheet's field, so both read the same.
    static let placeholder = "Search stops and places"

    private func label(icon: String, text: String, isPlaceholder: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.body.weight(.medium))
                .foregroundStyle(isPlaceholder ? Color.secondary : Color.brand)
                .accessibilityHidden(true)
            Text(text)
                .font(.body.weight(isPlaceholder ? .medium : .regular))
                .foregroundStyle(.primary)
                .lineLimit(1)
                // A long place name stops here and ends in "…".
                .frame(maxWidth: maxPlaceWidth, alignment: .leading)
        }
        .padding(.leading, 18)
        .padding(.trailing, isPlaceholder ? 20 : 4)
        .frame(minHeight: minHeight)
        .contentShape(Capsule())
    }
}
