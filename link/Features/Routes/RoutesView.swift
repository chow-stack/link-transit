import SwiftUI

/// The Routes tab: service news and hours, which routes show on the map,
/// and which are favorites. Service alerts live here, not on the map; the
/// map banner still announces new ones.
///
/// Built from platform controls only (HIG): a grouped list, switches for the
/// bus systems and Favorites Only, a checklist for single routes, and one
/// toolbar button for Show All / Hide All.
///
/// IU Campus Bus is listed first. Most riders are IU students, and campus
/// routes are what they check most.
struct RoutesView: View {
    @Environment(DataSyncService.self) private var dataSyncService
    @Environment(RouteFilterStore.self) private var filterStore
    @Environment(FavoriteStore.self) private var favoriteStore
    @Environment(AlertsService.self) private var alertsService
    @State private var showingServiceHours = false
    @State private var showingAlerts = false
    /// Route order, fixed when the page opens. A heart tap or a bus that
    /// starts running never moves a row under the rider's finger.
    @State private var order: [String: Int] = [:]

    var body: some View {
        NavigationStack {
            Group {
                if dataSyncService.listedRoutes.isEmpty {
                    ContentUnavailableView(
                        "No Routes Yet",
                        systemImage: "bus",
                        description: Text("Routes appear here once the schedule loads.")
                    )
                } else {
                    list
                }
            }
            .navigationTitle("Routes")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(everyRouteShown ? "Hide All" : "Show All") {
                        if everyRouteShown {
                            filterStore.deselectAll()
                        } else {
                            filterStore.selectAll()
                            favoriteStore.showFavoritesOnly = false
                        }
                    }
                    .disabled(dataSyncService.listedRoutes.isEmpty)
                }
            }
            .sensoryFeedback(.selection, trigger: filterStore.enabledRouteIds)
            .onAppear(perform: freezeOrder)
            .onChange(of: dataSyncService.listedRoutes.count) { _, _ in freezeOrder() }
            .sheet(isPresented: $showingServiceHours) {
                ServiceHoursSheet()
            }
            .sheet(isPresented: $showingAlerts) {
                AlertsDetailSheet(alertsService: alertsService)
            }
        }
    }

    // MARK: - List

    private var list: some View {
        let running = dataSyncService.mapRouteIds
        return List {
            serviceSection

            Section {
                ForEach(agencies) { agency in
                    agencyToggle(agency)
                }
                favoritesOnlyToggle
            } header: {
                Text("Show on Map")
            } footer: {
                if favoriteStore.showFavoritesOnly {
                    Text("Only your favorite routes show on the map. Tap the heart on a route to add it.")
                }
            }

            ForEach(agencies) { agency in
                let routes = routes(of: agency, running: running)
                if !routes.isEmpty {
                    Section {
                        ForEach(routes) { route in
                            RouteRow(
                                route: route,
                                isShown: isShownOnMap(route),
                                isFavorite: favoriteStore.isRouteFavorited(route.route_id),
                                isRunning: running.contains(route.route_id),
                                isLockedByFavoritesOnly: favoriteStore.showFavoritesOnly
                                    && !favoriteStore.isRouteFavorited(route.route_id),
                                onToggle: { filterStore.toggleRoute(route.route_id) },
                                onToggleFavorite: { toggleFavorite(route) }
                            )
                            .listRowInsets(EdgeInsets(top: Space.xs, leading: Space.lg, bottom: Space.xs, trailing: Space.sm))
                        }
                    } header: {
                        agencyHeader(agency, routes: routes, running: running)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    /// Detours and closures, then first and last buses. Alerts show the top
    /// severity's icon and color and the count; with none, a quiet check.
    private var serviceSection: some View {
        let count = alertsService.activeAlertCount
        let top = alertsService.alerts.filter(\.isActive).sortedBySeverity().first
        return Section {
            Button {
                showingAlerts = true
            } label: {
                LabeledContent {
                    Text(count == 0 ? "None" : "\(count)")
                        .monospacedDigit()
                } label: {
                    Label {
                        Text("Service Alerts").foregroundStyle(Color.primary)
                    } icon: {
                        Image(systemName: top?.level.icon ?? "checkmark.circle")
                            .foregroundStyle(top?.level.color ?? Color.secondary)
                    }
                }
            }
            .accessibilityLabel(count == 0 ? "Service alerts, none" : "Service alerts, \(count) active")

            Button {
                showingServiceHours = true
            } label: {
                Label {
                    Text("Service Hours").foregroundStyle(Color.primary)
                } icon: {
                    Image(systemName: "clock")
                }
            }
        }
    }

    // MARK: - Show on Map

    /// One switch per bus system. On while any of its routes shows; turning
    /// it on shows all of them, turning it off hides all of them.
    private func agencyToggle(_ agency: TransitAgency) -> some View {
        let routes = dataSyncService.listedRoutes.filter { $0.agency_id == agency.id }
        let shown = routes.filter { filterStore.isRouteEnabled($0.route_id) }.count
        let isOn = Binding(
            get: { shown > 0 },
            set: { on in
                if on {
                    filterStore.selectAllFiltered(filteredRoutes: routes)
                } else {
                    filterStore.deselectAllFiltered(filteredRoutes: routes)
                }
            }
        )
        return Toggle(isOn: isOn) {
            IconRowLabel(systemName: agency.symbolName, color: agency.color) {
                Text(agency.displayName)
                if shown > 0 && shown < routes.count {
                    Text("\(shown) of \(routes.count) routes")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
        }
    }

    private var favoritesOnlyToggle: some View {
        Toggle(isOn: Binding(
            get: { favoriteStore.showFavoritesOnly },
            set: { favoriteStore.showFavoritesOnly = $0 }
        )) {
            IconRowLabel(systemName: "heart.fill", color: Color.favorite) {
                Text("Favorites Only")
            }
        }
    }

    // MARK: - Route sections

    /// Bus systems in display order: IU Campus Bus first.
    private var agencies: [TransitAgency] {
        APIConfig.agencies.sorted { lhs, _ in lhs.id == TransitAgency.iuCampusBus.id }
    }

    /// Routes in the order frozen by ``freezeOrder()``.
    private func routes(of agency: TransitAgency, running: Set<String>) -> [Route] {
        dataSyncService.listedRoutes
            .filter { $0.agency_id == agency.id }
            .sorted { (order[$0.route_id] ?? .max) < (order[$1.route_id] ?? .max) }
    }

    /// Favorites first, then routes running now, then the rest, each by
    /// number ("2" before "10").
    private func freezeOrder() {
        let running = dataSyncService.mapRouteIds
        let sorted = dataSyncService.listedRoutes.sorted { lhs, rhs in
            let lhsFavorite = favoriteStore.isRouteFavorited(lhs.route_id)
            let rhsFavorite = favoriteStore.isRouteFavorited(rhs.route_id)
            if lhsFavorite != rhsFavorite { return lhsFavorite }
            let lhsRunning = running.contains(lhs.route_id)
            let rhsRunning = running.contains(rhs.route_id)
            if lhsRunning != rhsRunning { return lhsRunning }
            return lhs.route_short_name.localizedStandardCompare(rhs.route_short_name) == .orderedAscending
        }
        order = Dictionary(uniqueKeysWithValues: sorted.enumerated().map { ($1.route_id, $0) })
    }

    private func agencyHeader(_ agency: TransitAgency, routes: [Route], running: Set<String>) -> some View {
        VStack(alignment: .leading, spacing: Space.xxs) {
            Text(agency.displayName)
            if let status = agencyStatus(agency, routes: routes, running: running) {
                Text(status)
                    .font(.footnote)
                    .textCase(nil)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    /// Only says something when service is not normal.
    private func agencyStatus(_ agency: TransitAgency, routes: [Route], running: Set<String>) -> String? {
        if dataSyncService.staleAgencyIds.contains(agency.id) {
            return "Live data paused"
        }
        guard !routes.contains(where: { running.contains($0.route_id) }) else { return nil }
        return "No buses now · " + AgencyServiceText.nextService(dataSyncService.nextServiceStart(for: agency))
    }

    // MARK: - State

    private func isShownOnMap(_ route: Route) -> Bool {
        guard filterStore.isRouteEnabled(route.route_id) else { return false }
        return !favoriteStore.showFavoritesOnly || favoriteStore.isRouteFavorited(route.route_id)
    }

    /// Every route is on the map: all switched on and Favorites Only off.
    private var everyRouteShown: Bool {
        filterStore.allRoutesSelected && !favoriteStore.showFavoritesOnly
    }

    private func toggleFavorite(_ route: Route) {
        Task {
            await favoriteStore.toggleRouteFavorite(
                routeId: route.route_id,
                name: "Route \(route.route_short_name)",
                routeColor: route.route_color
            )
        }
    }
}

// MARK: - Route row

/// One route: a check that shows or hides it on the map, its badge and name,
/// and a heart. The check and the heart are separate buttons, so a tap on
/// the heart never hides the route.
private struct RouteRow: View {
    let route: Route
    let isShown: Bool
    let isFavorite: Bool
    let isRunning: Bool
    /// Favorites Only is on and this route is not a favorite, so the check
    /// does nothing. The row dims and only the heart works.
    let isLockedByFavoritesOnly: Bool
    let onToggle: () -> Void
    let onToggleFavorite: () -> Void

    /// A fixed badge column, so names line up whether the badge says "A" or
    /// "2W". Scales with Dynamic Type.
    @ScaledMetric(relativeTo: .headline) private var badgeColumn: CGFloat = 50
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var isLarge: Bool { dynamicTypeSize.isAccessibilitySize }

    private var detailLayout: AnyLayout {
        isLarge
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.xs))
            : AnyLayout(HStackLayout(spacing: Space.md))
    }

    private var title: String {
        route.route_long_name.isEmpty ? "Route \(route.route_short_name)" : route.route_long_name
    }

    var body: some View {
        HStack(spacing: Space.md) {
            Button(action: onToggle) {
                HStack(spacing: Space.md) {
                    Image(systemName: isShown ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isShown ? Color.brand : Color.secondary)
                        .contentTransition(.symbolEffect(.replace))

                    // At accessibility sizes the name goes under the badge, so
                    // it gets the full row width and is never cut short.
                    detailLayout {
                        RouteIdentityBadge(shortName: route.route_short_name, colorHex: route.route_color)
                            .frame(minWidth: isLarge ? nil : badgeColumn, alignment: .leading)

                        VStack(alignment: .leading, spacing: Space.xxs) {
                            Text(title)
                                .font(.body)
                                .foregroundStyle(.primary)
                                // One line keeps the list scannable at normal sizes.
                                .lineLimit(isLarge ? nil : 1)
                            if !isRunning {
                                Text("Not running now")
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                    Spacer(minLength: 0)
                }
                // Stacked rows need room so the badge does not touch the divider.
                .padding(.vertical, isLarge ? Space.sm : 0)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isLockedByFavoritesOnly)
            .opacity(isLockedByFavoritesOnly ? 0.45 : 1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Route \(route.route_short_name), \(title)")
            .accessibilityValue(isShown ? "Shown on map" : "Hidden")
            .accessibilityHint(isRunning ? "" : "Not running now")
            .accessibilityAddTraits(isShown ? [.isButton, .isSelected] : .isButton)

            Button(action: onToggleFavorite) {
                Image(systemName: isFavorite ? "heart.fill" : "heart")
                    .font(.title3)
                    .foregroundStyle(isFavorite ? Color.favorite : Color.secondary)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .sensoryFeedback(.impact(weight: .light), trigger: isFavorite)
            .accessibilityLabel(isFavorite ? "Remove route \(route.route_short_name) from Favorites" : "Add route \(route.route_short_name) to Favorites")
        }
    }
}

// MARK: - Icons

/// A Settings-style row label: icon, then text that wraps beside the icon
/// (not under it) at large text sizes.
private struct IconRowLabel<Content: View>: View {
    let systemName: String
    let color: Color
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: Space.md) {
            SettingsIcon(systemName: systemName, color: color)
            VStack(alignment: .leading, spacing: Space.xxs) {
                content
            }
        }
    }
}

/// The rounded-square icon used in iOS Settings rows.
private struct SettingsIcon: View {
    let systemName: String
    let color: Color
    @ScaledMetric(relativeTo: .body) private var size: CGFloat = 29

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: size * 0.55, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(color, in: RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            .accessibilityHidden(true)
    }
}

extension TransitAgency {
    /// The SF Symbol for this bus system.
    var symbolName: String {
        id == TransitAgency.iuCampusBus.id ? "graduationcap.fill" : "bus.fill"
    }

    /// The bus system's own color: IU Crimson or BT green.
    var color: Color {
        id == TransitAgency.iuCampusBus.id ? Color.agencyIU : Color.agencyBT
    }
}

#Preview {
    RoutesView()
        .environment(DataSyncService())
        .environment(RouteFilterStore())
        .environment(FavoriteStore())
}
