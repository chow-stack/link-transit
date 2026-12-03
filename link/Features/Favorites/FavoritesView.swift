import SwiftUI

/// The Favorites tab: the rider's stops with their next buses, and their
/// routes.
///
/// A student opens it to learn "when is my next bus?" without finding the
/// stop on the map, so each stop shows its next arrivals. A tap opens the
/// stop on the map. A system `List`: swipe or Edit to remove.
struct FavoritesView: View {
    @Environment(FavoriteStore.self) private var favoriteStore
    @Environment(DataSyncService.self) private var dataSyncService
    @Environment(MapNavigationService.self) private var mapNavigationService

    @State private var arrivalsByStop: [Int: [Arrival]] = [:]
    @State private var loadedStops: Set<Int> = []

    var body: some View {
        NavigationStack {
            Group {
                if !favoriteStore.isInitialized {
                    SimpleLoadingView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.canvas)
                } else if favoriteStore.favorites.isEmpty {
                    emptyState
                } else {
                    list
                }
            }
            .navigationTitle("Favorites")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                if !favoriteStore.favorites.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        EditButton()
                    }
                }
            }
        }
        // Refresh the next buses every 30 seconds while the tab is open,
        // and again whenever a stop is added or removed.
        .task(id: favoriteStore.revision) {
            while !Task.isCancelled {
                await loadArrivals()
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    // MARK: - Sections

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No Favorites Yet", systemImage: "heart")
        } description: {
            Text("Tap the heart on a stop to see its next buses here. Tap the heart on a route in the Routes tab to keep it at the top.")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.canvas)
    }

    private var list: some View {
        List {
            if !stopFavorites.isEmpty {
                Section("Stops") {
                    ForEach(stopFavorites) { favorite in
                        stopRow(favorite)
                    }
                    .onDelete { offsets in
                        let ids = offsets.compactMap { Int(stopFavorites[$0].itemId) }
                        Task {
                            for id in ids { await favoriteStore.removeStopFavorite(stopId: id) }
                        }
                    }
                }
            }

            if !routeFavorites.isEmpty {
                Section {
                    ForEach(routeFavorites) { favorite in
                        routeRow(favorite)
                    }
                    .onDelete { offsets in
                        let ids = offsets.map { routeFavorites[$0].itemId }
                        Task {
                            for id in ids { await favoriteStore.removeRouteFavorite(routeId: id) }
                        }
                    }
                } header: {
                    Text("Routes")
                } footer: {
                    Text("Favorite routes come first in the Routes tab and as chips on the map.")
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    // MARK: - Stop row

    private func stopRow(_ favorite: Favorite) -> some View {
        let stopId = Int(favorite.itemId) ?? 0
        // The merged stop, so the name matches search and the stop sheet
        // ("Neal Marshall", not one agency's GTFS name).
        let stop = dataSyncService.unifiedStop(for: stopId)?.stop
            ?? dataSyncService.stops.first { $0.id == stopId }
        return Button {
            if let stop { mapNavigationService.requestNavigation(to: stop) }
        } label: {
            HStack(spacing: Space.md) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(stop?.name ?? favorite.name)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.primary)
                    nextBuses(at: stopId)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color(.tertiaryLabel))
            }
            .padding(.vertical, Space.xxs)
            .contentShape(Rectangle())
        }
        .disabled(stop == nil)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens this stop on the map")
        .contextMenu {
            Button {
                if let stop { mapNavigationService.requestNavigation(to: stop) }
            } label: {
                Label("Show on Map", systemImage: "map")
            }
            Button(role: .destructive) {
                Task { await favoriteStore.removeStopFavorite(stopId: stopId) }
            } label: {
                Label("Remove from Favorites", systemImage: "heart.slash")
            }
        }
    }

    /// The next three buses: badge and countdown, wrapping at large text.
    @ViewBuilder
    private func nextBuses(at stopId: Int) -> some View {
        let arrivals = arrivalsByStop[stopId] ?? []
        if !loadedStops.contains(stopId) {
            Text("Loading buses…")
                .font(.subheadline)
                .foregroundStyle(Color(.secondaryLabel))
        } else if arrivals.isEmpty {
            Text("No more buses today")
                .font(.subheadline)
                .foregroundStyle(Color(.secondaryLabel))
        } else {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                FlowLayout(spacing: Space.md, lineSpacing: Space.xs) {
                    ForEach(arrivals.prefix(3)) { arrival in
                        NextBusChip(arrival: arrival, now: context.date)
                    }
                }
            }
        }
    }

    // MARK: - Route row

    private func routeRow(_ favorite: Favorite) -> some View {
        let route = dataSyncService.routes.first { $0.route_id == favorite.itemId }
        let isRunning = dataSyncService.mapRouteIds.contains(favorite.itemId)
        return FavoriteRouteRow(
            shortName: route?.route_short_name ?? favorite.name,
            colorHex: route?.route_color ?? favorite.routeColor,
            title: route?.route_long_name ?? favorite.name,
            isRunning: isRunning
        )
        .contextMenu {
            Button(role: .destructive) {
                Task { await favoriteStore.removeRouteFavorite(routeId: favorite.itemId) }
            } label: {
                Label("Remove from Favorites", systemImage: "heart.slash")
            }
        }
    }

    // MARK: - Data

    /// Stops in name order, so the list does not reshuffle.
    private var stopFavorites: [Favorite] {
        favoriteStore.stopFavorites.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Routes IU first, then by route number, as on the Routes tab.
    private var routeFavorites: [Favorite] {
        let routes = Dictionary(dataSyncService.routes.map { ($0.route_id, $0) }, uniquingKeysWith: { first, _ in first })
        return favoriteStore.routeFavorites.sorted { lhs, rhs in
            let left = routes[lhs.itemId], right = routes[rhs.itemId]
            let iu = TransitAgency.iuCampusBus.id
            if (left?.agency_id == iu) != (right?.agency_id == iu) { return left?.agency_id == iu }
            return (left?.route_short_name ?? lhs.name)
                .localizedStandardCompare(right?.route_short_name ?? rhs.name) == .orderedAscending
        }
    }

    private func loadArrivals() async {
        for favorite in favoriteStore.stopFavorites {
            guard let stopId = Int(favorite.itemId) else { continue }
            var arrivals: [Arrival]
            if let group = dataSyncService.unifiedStop(for: stopId) {
                arrivals = await dataSyncService.upcomingArrivals(at: group, perMember: 3)
            } else {
                arrivals = await dataSyncService.stopTimesService.getUpcomingArrivals(for: stopId, maxArrivals: 3)
            }
            arrivals.sort { $0.arrivalTime < $1.arrivalTime }
            arrivalsByStop[stopId] = arrivals
            loadedStops.insert(stopId)
        }
    }
}

// MARK: - Pieces

/// One upcoming bus: its badge, the live mark, and the countdown.
private struct NextBusChip: View {
    let arrival: Arrival
    let now: Date

    private var seconds: TimeInterval { arrival.arrivalTime.timeIntervalSince(now) }

    /// Same rule as the stop sheet: under a minute (or a little late) is "Due".
    private var countdown: String {
        seconds < 60 ? "Due" : "\(max(1, Int(ceil(seconds / 60)))) min"
    }

    var body: some View {
        HStack(spacing: Space.xs) {
            RouteIdentityBadge(shortName: arrival.routeShortName, colorHex: arrival.routeColor, compact: true)
            if arrival.isRealtime {
                Image(systemName: "dot.radiowaves.up.forward")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.statusLive)
            }
            Text(countdown)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(Color.primary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Route \(arrival.routeShortName), \(countdown == "Due" ? "due now" : "in \(countdown)"), \(arrival.isRealtime ? "live" : "scheduled")")
    }
}

/// A favorite route: badge, name, and "Not running now" when that is true.
private struct FavoriteRouteRow: View {
    let shortName: String
    let colorHex: String?
    let title: String
    let isRunning: Bool

    /// The same 50pt column as the Routes tab, so names line up.
    @ScaledMetric(relativeTo: .headline) private var badgeColumn: CGFloat = 50
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.xs))
            : AnyLayout(HStackLayout(spacing: Space.md))
        layout {
            RouteIdentityBadge(shortName: shortName, colorHex: colorHex)
                .frame(minWidth: typeSize.isAccessibilitySize ? nil : badgeColumn, alignment: .leading)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(title)
                    .font(.body)
                    .foregroundStyle(Color.primary)
                if !isRunning {
                    Text("Not running now")
                        .font(.footnote)
                        .foregroundStyle(Color(.secondaryLabel))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Space.xxs)
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    FavoritesView()
        .environment(FavoriteStore())
        .environment(DataSyncService())
}
