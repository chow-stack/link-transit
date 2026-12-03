import SwiftUI

/// The route chips in the map's top row: "All", then one chip per favorite
/// route. One tap shows only that route; "All" goes back to the rider's
/// normal filter. The chips set `MapViewModel.focusedRouteId` only, so the
/// saved route filter never changes.
///
/// Riders with no favorite routes see no row, so new riders see no change.
struct FavoriteRouteChips: View {
    @Bindable var viewModel: MapViewModel
    @Environment(FavoriteStore.self) private var favoriteStore
    @Environment(DataSyncService.self) private var dataSyncService

    var body: some View {
        let routes = favoriteRoutes
        if !routes.isEmpty {
            let focused = viewModel.effectiveFocusedRouteId
            let running = dataSyncService.mapRouteIds
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Space.sm) {
                    chip(
                        title: "All",
                        color: nil,
                        textOnColor: .white,
                        isSelected: focused == nil,
                        isRunning: true,
                        accessibilityLabel: "All routes"
                    ) {
                        viewModel.focusedRouteId = nil
                    }

                    ForEach(routes) { route in
                        let isSelected = focused == route.route_id
                        chip(
                            title: route.route_short_name,
                            color: route.route_color.flatMap { $0.isEmpty ? nil : Color(hex: $0) } ?? Color.brand,
                            textOnColor: Color.readableText(onHex: route.route_color),
                            isSelected: isSelected,
                            isRunning: running.contains(route.route_id),
                            accessibilityLabel: "Only route \(route.route_short_name)"
                                + (running.contains(route.route_id) ? "" : ", no buses now")
                        ) {
                            // Tapping the selected chip again goes back to All.
                            viewModel.focusedRouteId = isSelected ? nil : route.route_id
                        }
                    }
                }
            }
            // Clip at the row's ends so chips never slide under the
            // location button; the vertical room keeps shadows whole.
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .sensoryFeedback(.selection, trigger: viewModel.focusedRouteId)
        }
    }

    /// Favorite routes in a stable, numeric-aware order, so chips do not jump.
    private var favoriteRoutes: [Route] {
        let ids = favoriteStore.favoriteRouteIds
        guard !ids.isEmpty else { return [] }
        return dataSyncService.listedRoutes
            .filter { ids.contains($0.route_id) }
            .sorted { $0.route_short_name.localizedStandardCompare($1.route_short_name) == .orderedAscending }
    }

    /// Unselected: a glass chip with the route number in the primary color
    /// and a dot in the route color, so dark route colors (navy, maroon)
    /// stay readable on a dark map. Selected: filled with the route color,
    /// like the route badge, with the dot in the text color. A route with no buses now is dimmed.
    private func chip(
        title: String,
        color: Color?,
        textOnColor: Color,
        isSelected: Bool,
        isRunning: Bool,
        accessibilityLabel: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: Space.xs + Space.xxs) {
                // The dot stays in both states, so the chip keeps its width
                // and the number never slides when the chip is picked.
                // Selected, it takes the text color on the route-color fill.
                if let color {
                    Circle()
                        .fill(isSelected ? textOnColor : color)
                        .frame(width: 8, height: 8)
                        .overlay(Circle().stroke(.white.opacity(isSelected ? 0 : 0.6), lineWidth: 0.5))
                }
                Text(title)
                    .font(.routeNumber(compact: false))
                    .monospacedDigit()
                    .foregroundStyle(isSelected ? textOnColor : (isRunning ? Color.primary : Color.secondary))
            }
            .padding(.horizontal, Space.md + Space.xxs)
            .frame(minWidth: 44, minHeight: 36)
            // Always present, faded in and out, so the fill cross-fades
            // instead of popping in.
            .background {
                Capsule()
                    .fill(color ?? Color.brand)
                    .opacity(isSelected ? 1 : 0)
            }
            .floatingControl(in: Capsule())
            .opacity(isRunning || isSelected ? 1 : 0.7)
            // Animate this chip only, not the map content the pick changes.
            .animation(.easeInOut(duration: 0.2), value: isSelected)
            // Keep a 44 pt tall tap target around the 36 pt chip.
            .padding(.vertical, Space.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
