import MapKit
import SwiftUI

/// Search for a stop by name, or for a place such as "Hodge Hall".
///
/// Stops come from the bundled data, so they work offline. Places come from
/// Apple Maps and need a connection.
struct SearchSheet: View {
    /// The rider picked a stop.
    let onPickStop: (Stop) -> Void
    /// The rider picked a place; its coordinate is already resolved.
    let onPickPlace: (SearchedPlace) -> Void

    @Environment(DataSyncService.self) private var dataSyncService
    @Environment(NetworkMonitor.self) private var networkMonitor

    @State private var query = ""
    @State private var placeSearch: PlaceSearch?
    @State private var resolvingPlaceTitle: String?
    @State private var placeResolveFailed = false
    /// Opens the keyboard on appear.
    @FocusState private var fieldFocused: Bool
    @ScaledMetric(relativeTo: .body) private var placeIconColumn: CGFloat = 28

    var body: some View {
        List {
            if trimmedQuery.isEmpty {
                hint
            } else {
                stopSection
                placeSection
                noResultsSection
            }
        }
        .listStyle(.insetGrouped)
        .scrollDismissesKeyboard(.immediately)
        // Our own field, not `.searchable`: `.searchable` adds a second close
        // button next to the field. The sheet closes with a swipe down.
        .safeAreaInset(edge: .top, spacing: 0) {
            searchField
        }
        .background(Color(.systemGroupedBackground))
        .onAppear {
            if placeSearch == nil {
                placeSearch = PlaceSearch(stops: dataSyncService.stops)
            }
        }
        .task {
            // Focusing while the sheet is still sliding in is ignored, so
            // wait for the presentation to settle first.
            try? await Task.sleep(for: .milliseconds(450))
            fieldFocused = true
        }
        .onChange(of: query) { _, newValue in
            placeResolveFailed = false
            if networkMonitor.isConnected {
                placeSearch?.update(query: newValue)
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private var searchField: some View {
        HStack(spacing: Space.sm) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(MapSearchBar.placeholder, text: $query)
                .focused($fieldFocused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            if !query.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { query = "" }
                    .labelStyle(.iconOnly)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, Space.md)
        .frame(minHeight: 44)
        .background(Color(.tertiarySystemFill), in: Capsule())
        .padding(.horizontal, Space.lg)
        .padding(.top, Space.xl)
        .padding(.bottom, Space.sm)
        .background(Color(.systemGroupedBackground))
    }

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var stopMatches: [Stop] {
        physicalStops(StopSearch.search(trimmedQuery, in: dataSyncService.stops))
    }

    /// One result per physical stop. Search runs on every GTFS name, so the
    /// IU name ("Wells Library") and the BT name of the same corner both
    /// find it; the row shows the merged stop.
    private func physicalStops(_ matches: [Stop]) -> [Stop] {
        var seen = Set<Int>()
        return matches.compactMap { match in
            let stop = dataSyncService.unifiedStop(for: match.id)?.stop ?? match
            return seen.insert(stop.id).inserted ? stop : nil
        }
    }

    private func routes(at stop: Stop) -> [Route] {
        if let group = dataSyncService.unifiedStop(for: stop.id) {
            return dataSyncService.routes(for: group)
        }
        return dataSyncService.stopTimesService.getRoutesForStop(stop.id)
    }

    private func agencies(at stop: Stop) -> [TransitAgency] {
        dataSyncService.unifiedStop(for: stop.id)?.agencies
            ?? TransitAgency.agency(forStopID: stop.id).map { [$0] } ?? []
    }

    private var placeResults: [MKLocalSearchCompletion] {
        networkMonitor.isConnected ? (placeSearch?.results ?? []) : []
    }

    // MARK: - Sections

    private var hint: some View {
        Section {
            Label("Search stops by name, like \"Wells Library\".", systemImage: "mappin.and.ellipse")
            Label("Search buildings and addresses, like \"Hodge Hall\", to find the nearest stop.", systemImage: "building.2")
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private var stopSection: some View {
        let stops = stopMatches
        if !stops.isEmpty {
            Section("Stops") {
                ForEach(stops) { stop in
                    Button {
                        onPickStop(stop)
                    } label: {
                        StopResultRow(stop: stop, agencies: agencies(at: stop), routes: routes(at: stop))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder
    private var placeSection: some View {
        if !networkMonitor.isConnected {
            Section("Places") {
                Label("Place search needs a connection. Stop search still works.", systemImage: "wifi.slash")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        } else if placeSearch?.failed == true || placeResolveFailed {
            Section("Places") {
                Label("Places are not available right now. Try again in a moment.", systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        } else if !placeResults.isEmpty {
            Section("Places") {
                ForEach(placeResults, id: \.self) { completion in
                    Button {
                        pick(completion)
                    } label: {
                        HStack(spacing: Space.md) {
                            Image(systemName: "building.2.fill")
                                .foregroundStyle(Color.brand)
                                .frame(width: placeIconColumn)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: Space.xxs) {
                                Text(completion.title)
                                    .foregroundStyle(.primary)
                                if !completion.subtitle.isEmpty {
                                    Text(completion.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer(minLength: 8)
                            if resolvingPlaceTitle == completion.title {
                                ProgressView()
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(resolvingPlaceTitle != nil)
                }
            }
        } else if placeSearch?.isSearching == true {
            Section("Places") {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("Searching places…")
                        .foregroundStyle(.secondary)
                }
                .font(.subheadline)
            }
        }
    }

    /// Shown when nothing matches: the closest stop names instead.
    @ViewBuilder
    private var noResultsSection: some View {
        let placesPending = networkMonitor.isConnected && placeSearch?.isSearching == true
        if stopMatches.isEmpty && placeResults.isEmpty && !placesPending {
            let suggestions = physicalStops(StopSearch.suggestions(trimmedQuery, in: dataSyncService.stops))
            Section {
                if suggestions.isEmpty {
                    Text("No stops or places match \"\(trimmedQuery)\".")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(suggestions) { stop in
                        Button {
                            onPickStop(stop)
                        } label: {
                            StopResultRow(stop: stop, agencies: agencies(at: stop), routes: routes(at: stop))
                        }
                        .buttonStyle(.plain)
                    }
                }
            } header: {
                Text(suggestions.isEmpty ? "No results" : "No exact match. Did you mean")
            }
        }
    }

    private func pick(_ completion: MKLocalSearchCompletion) {
        guard let placeSearch else { return }
        resolvingPlaceTitle = completion.title
        Task {
            let place = await placeSearch.resolve(completion)
            resolvingPlaceTitle = nil
            if let place {
                onPickPlace(place)
            } else {
                placeResolveFailed = true
            }
        }
    }
}

/// A stop in the results: name, agency and the routes that serve it.
private struct StopResultRow: View {
    let stop: Stop
    let agencies: [TransitAgency]
    let routes: [Route]
    @ScaledMetric(relativeTo: .title3) private var iconColumn: CGFloat = 28

    var body: some View {
        HStack(spacing: Space.md) {
            Image(systemName: "mappin.circle.fill")
                .font(.title3)
                .foregroundStyle(Color.brand)
                .frame(width: iconColumn)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.xs) {
                Text(stop.name)
                    .foregroundStyle(.primary)
                // Every route, wrapping onto more lines at large text sizes.
                // A busy stop must not lose routes off the edge.
                FlowLayout(spacing: Space.xs, lineSpacing: Space.xs) {
                    if !agencies.isEmpty {
                        Text(agencies.map(\.shortName).joined(separator: " · "))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    ForEach(sortedRoutes) { route in
                        RouteIdentityBadge(shortName: route.route_short_name, colorHex: route.route_color, compact: true)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
        .accessibilityAddTraits(.isButton)
    }

    /// IU routes first, then by route number, as on the Routes tab.
    private var sortedRoutes: [Route] {
        routes.sorted { lhs, rhs in
            let iu = TransitAgency.iuCampusBus.id
            if (lhs.agency_id == iu) != (rhs.agency_id == iu) { return lhs.agency_id == iu }
            return lhs.route_short_name.localizedStandardCompare(rhs.route_short_name) == .orderedAscending
        }
    }

    private var accessibilityText: String {
        var parts = [stop.name]
        if !agencies.isEmpty { parts.append(agencies.map(\.displayName).joined(separator: " and ")) }
        if !routes.isEmpty { parts.append("routes " + sortedRoutes.map(\.route_short_name).joined(separator: ", ")) }
        return parts.joined(separator: ", ")
    }
}
