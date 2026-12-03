import SwiftUI

/// The sheet for one physical stop. A stop can be served by both agencies;
/// the rider sees one list of arrivals and can narrow it to the routes they
/// care about with the route chips under the title.
struct StopDetailsSheet: View {
    let stop: Stop
    /// Every GTFS stop ID at this place. Favorites and arrival alerts saved
    /// under any of them belong to this sheet.
    let memberIds: [Int]
    /// The agencies that serve this place, in display order.
    let agencies: [TransitAgency]
    let arrivals: [Arrival]
    let servingRoutes: [Route]
    let schedule: [StopScheduleRoute]
    let hasRealtimeFeed: Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(FavoriteStore.self) private var favoriteStore
    @Environment(NotificationService.self) private var notificationService
    @Environment(MapAppPreference.self) private var mapAppPreference
    @State private var showingNotificationConfig = false
    @State private var choosingMapApp = false
    /// Routes the rider picked. Empty means every route.
    @State private var selectedRouteIds: Set<String>

    /// The width of the route badge column, so destinations line up.
    @ScaledMetric(relativeTo: .caption) private var badgeColumn: CGFloat = 36

    /// Rows shown at most. The full schedule has the rest.
    private static let arrivalLimit = 12

    init(
        stop: Stop,
        memberIds: [Int]? = nil,
        agencies: [TransitAgency]? = nil,
        arrivals: [Arrival],
        servingRoutes: [Route],
        schedule: [StopScheduleRoute] = [],
        hasRealtimeFeed: Bool = false
    ) {
        self.stop = stop
        self.memberIds = memberIds ?? [stop.id]
        self.agencies = agencies ?? TransitAgency.agency(forStopID: stop.id).map { [$0] } ?? []
        self.arrivals = arrivals.sorted { $0.arrivalTime < $1.arrivalTime }
        self.servingRoutes = servingRoutes
        self.schedule = schedule
        self.hasRealtimeFeed = hasRealtimeFeed
        let saved = StopRouteFilter.load(stopId: stop.id)
        // Ignore routes that no longer serve the stop after a data update.
        _selectedRouteIds = State(initialValue: saved.intersection(servingRoutes.map(\.route_id)))
    }

    private var isFiltering: Bool { !selectedRouteIds.isEmpty }

    private var visibleArrivals: [Arrival] {
        let shown = isFiltering ? arrivals.filter { selectedRouteIds.contains($0.routeId) } : arrivals
        return Array(shown.prefix(Self.arrivalLimit))
    }

    private var visibleSchedule: [StopScheduleRoute] {
        isFiltering ? schedule.filter { selectedRouteIds.contains($0.id) } : schedule
    }

    /// Name the agency on each row only when two agencies share the stop.
    private var showsAgencyOnRows: Bool { agencies.count > 1 }

    var body: some View {
        NavigationStack {
            ScrollView {
                // Arrivals come right after the stop: they are why the
                // rider opened the sheet. Directions sits by the title and
                // the full schedule closes the list.
                VStack(alignment: .leading, spacing: Space.lg) {
                    stopHeader
                    VStack(alignment: .leading, spacing: Space.sm) {
                        arrivalsHeader
                        arrivalsList
                    }
                    scheduleLink
                }
                .padding(.horizontal, Space.lg)
                .padding(.top, Space.xs)
                .padding(.bottom, Space.xl)
            }
            .background(Color.canvas)
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    HStack(spacing: Space.lg) {
                        favoriteButton
                        Button {
                            showingNotificationConfig = true
                        } label: {
                            Image(systemName: hasAlert ? "bell.fill" : "bell")
                                .foregroundStyle(hasAlert ? Color.brand : Color.primary)
                        }
                        .accessibilityLabel(hasAlert ? "Edit arrival alert" : "Create arrival alert")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    directionsButton
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                        .labelStyle(.iconOnly)
                        .tint(Color.primary)
                        .accessibilityLabel("Close stop details")
                }
            }
            .navigationDestination(for: StopScheduleDestinationLink.self) { _ in
                TodayStopScheduleView(stopName: stop.name, routes: visibleSchedule)
            }
            .sheet(isPresented: $showingNotificationConfig) {
                StopNotificationConfigSheet(stop: stop, servingRoutes: servingRoutes)
            }
            .confirmationDialog("Choose a map app", isPresented: $choosingMapApp, titleVisibility: .visible) {
                Button("Apple Maps") { openDirections(in: .appleMaps) }
                Button("Google Maps") { openDirections(in: .googleMaps) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Your choice becomes the preferred app. You can change it in Settings.")
            }
            .onChange(of: selectedRouteIds) { _, newValue in
                StopRouteFilter.save(newValue, stopId: stop.id)
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    // MARK: - Header

    private var stopHeader: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            HStack(alignment: .top, spacing: Space.md) {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(stop.name)
                        .font(.title2.weight(.bold))
                        .fixedSize(horizontal: false, vertical: true)

                    if !agencies.isEmpty {
                        Text(agencies.map(\.displayName).joined(separator: " · "))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 0)
            }

            if servingRoutes.count > 1 {
                StopRoutePicker(
                    routes: servingRoutes,
                    agencies: agencies,
                    selection: $selectedRouteIds
                )
            } else if let route = servingRoutes.first {
                RouteIdentityBadge(shortName: route.route_short_name, colorHex: route.route_color, compact: true)
            }
        }
    }

    // MARK: - Actions

    /// Directions to this stop in the rider's map app. A word, not only an
    /// icon: a bare walking figure did not read as "directions". It sits in
    /// the top bar, so it costs no room above the arrivals.
    private var directionsButton: some View {
        Button {
            if mapAppPreference.selectedApp == .ask {
                choosingMapApp = true
            } else {
                TransitDirectionsService.open(stop: stop, in: mapAppPreference.selectedApp)
            }
        } label: {
            // Text and icon in a plain HStack: a toolbar drops a Label's
            // title on iOS 26, and the word is the point.
            HStack(spacing: Space.xs) {
                Image(systemName: "figure.walk")
                Text("Directions")
            }
            .fontWeight(.semibold)
        }
        .buttonStyle(.borderedProminent)
        .tint(Color.brand)
        .accessibilityHint("Opens directions to this stop in your map app")
    }

    /// The whole day's published times, after the next arrivals.
    private var scheduleLink: some View {
        NavigationLink(value: StopScheduleDestinationLink()) {
            HStack(spacing: Space.md) {
                Image(systemName: "calendar")
                    .foregroundStyle(Color.brand)
                Text("Full Schedule")
                    .foregroundStyle(Color.primary)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .font(.body)
            .padding(.horizontal, Space.lg)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
            .cardSurface()
        }
        .buttonStyle(.plain)
    }

    // MARK: - Arrivals

    private var arrivalsHeader: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("Arrivals Today")
                .font(.headline)
            Spacer()
            if isFiltering {
                // Clears the route pick. Shown only while a pick is active,
                // so an unfiltered sheet has no extra control.
                Button("Show All") {
                    withAnimation(.snappy) { selectedRouteIds = [] }
                }
                .font(.subheadline)
                .tint(Color.brand)
                .accessibilityHint("Shows arrivals for every route at this stop")
            } else if !hasRealtimeFeed {
                // Live rows carry their own live mark, so say it only when
                // nothing here can be live.
                Text("Schedule only")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var arrivalsList: some View {
        let rows = visibleArrivals
        if rows.isEmpty {
            if isFiltering && !arrivals.isEmpty {
                filteredEmptyState
            } else {
                emptyState
            }
        } else {
            LazyVStack(spacing: 0) {
                ForEach(rows) { arrival in
                    StopArrivalRow(
                        arrival: arrival,
                        badgeColumn: badgeColumn,
                        agencyShortName: showsAgencyOnRows ? TransitAgency.agency(forStopID: arrival.stopId)?.shortName : nil
                    )
                    if arrival.id != rows.last?.id {
                        Divider()
                            .padding(.leading, badgeColumn + Space.md)
                    }
                }
            }
            .padding(.horizontal, Space.lg)
            .cardSurface()
        }
    }

    private var emptyState: some View {
        ContentUnavailableView(
            "No More Arrivals Today",
            systemImage: "moon.stars",
            description: Text("The full schedule below has every published time for today.")
        )
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
    }

    /// Buses come here, just not on the routes the rider picked.
    private var filteredEmptyState: some View {
        ContentUnavailableView {
            Label("No Arrivals on Your Routes", systemImage: "line.3.horizontal.decrease.circle")
        } description: {
            Text("Other routes still stop here today.")
        } actions: {
            Button("Show All Routes") {
                withAnimation(.snappy) { selectedRouteIds = [] }
            }
            .buttonStyle(.bordered)
            .tint(Color.brand)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
    }

    // MARK: - Favorite and alert

    /// A favorite saved under any member ID counts, so favorites from
    /// earlier versions still show as filled.
    private var favoritedMemberIds: [Int] {
        memberIds.filter { favoriteStore.isStopFavorited($0) }
    }

    private var hasAlert: Bool {
        memberIds.contains { notificationService.hasNotification(for: $0) }
    }

    private var favoriteButton: some View {
        let isFavorite = !favoritedMemberIds.isEmpty
        return Button {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            let favorited = favoritedMemberIds
            Task {
                if favorited.isEmpty {
                    await favoriteStore.addStopFavorite(stopId: stop.id, name: stop.name)
                } else {
                    for id in favorited { await favoriteStore.removeStopFavorite(stopId: id) }
                }
            }
        } label: {
            Image(systemName: isFavorite ? "heart.fill" : "heart")
                .foregroundStyle(isFavorite ? Color.favorite : Color.primary)
        }
        .accessibilityLabel(isFavorite ? "Remove stop from favorites" : "Add stop to favorites")
    }

    private func openDirections(in app: PreferredMapApp) {
        mapAppPreference.selectedApp = app
        TransitDirectionsService.open(stop: stop, in: app)
    }
}

// MARK: - Route picker

/// The routes that stop here, as chips the rider taps to filter arrivals.
///
/// - With nothing picked, every route shows and every chip is in full color.
/// - Tapping a chip shows only that route; tapping more adds them. Picked
///   chips get a ring; the others fade. Tapping a picked chip removes it.
///   "Show All" in the arrivals header clears the pick.
/// - At a stop both agencies serve, each agency gets its own row with a short
///   label ("BT", "IU"), because both use some of the same route numbers.
/// - Chips wrap to a new line instead of scrolling, so no route is hidden.
private struct StopRoutePicker: View {
    let routes: [Route]
    let agencies: [TransitAgency]
    @Binding var selection: Set<String>

    /// Matches a compact `RouteIdentityBadge`, so the row label lines up with
    /// the middle of the first line of chips.
    @ScaledMetric(relativeTo: .caption) private var chipHeight = 28

    private struct RouteGroup: Identifiable {
        let agency: TransitAgency
        let routes: [Route]
        var id: String { agency.id }
    }

    private var groups: [RouteGroup] {
        agencies.compactMap { agency in
            let own = routes.filter { $0.agency_id == agency.id }
            return own.isEmpty ? nil : RouteGroup(agency: agency, routes: own)
        }
    }

    var body: some View {
        Group {
            if groups.count > 1 {
                Grid(alignment: .leading, horizontalSpacing: Space.md, verticalSpacing: Space.md) {
                    ForEach(groups) { group in
                        GridRow(alignment: .top) {
                            Text(group.agency.shortName)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .frame(minHeight: chipHeight)
                                .accessibilityHidden(true)
                            chips(group.routes, agency: group.agency)
                                .accessibilityElement(children: .contain)
                                .accessibilityLabel(group.agency.displayName)
                        }
                    }
                }
            } else {
                chips(routes, agency: nil)
            }
        }
        .sensoryFeedback(.selection, trigger: selection)
    }

    private func chips(_ routes: [Route], agency: TransitAgency?) -> some View {
        FlowLayout(spacing: Space.sm, lineSpacing: Space.md) {
            ForEach(routes) { route in
                routeChip(route, agency: agency)
            }
        }
    }

    private func routeChip(_ route: Route, agency: TransitAgency?) -> some View {
        let isOn = selection.contains(route.route_id)
        let isDimmed = !selection.isEmpty && !isOn
        return Button {
            withAnimation(.snappy) {
                if isOn { selection.remove(route.route_id) } else { selection.insert(route.route_id) }
            }
        } label: {
            RouteIdentityBadge(shortName: route.route_short_name, colorHex: route.route_color, compact: true)
                .overlay {
                    // Outside the badge, so picking never shifts the layout.
                    RoundedRectangle(cornerRadius: Radius.badge + 3, style: .continuous)
                        .strokeBorder(Color.primary, lineWidth: 2)
                        .padding(-3)
                        .opacity(isOn ? 1 : 0)
                }
                .opacity(isDimmed ? 0.35 : 1)
                // A taller tap area without wider visual gaps. It grows only
                // to half of each gap, so neighbors never overlap.
                .contentShape(ExpandedRect(dx: 4, dy: 6))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityName(route, agency: agency))
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityHint(isOn ? "Removes this route from the list" : "Shows this route's arrivals")
    }

    private func accessibilityName(_ route: Route, agency: TransitAgency?) -> String {
        let name = "Route \(route.route_short_name)"
        return agency.map { "\($0.shortName) \(name)" } ?? name
    }
}

/// A rectangle grown by `dx` and `dy` on each side, for tap areas.
private struct ExpandedRect: SwiftUI.Shape {
    let dx: CGFloat
    let dy: CGFloat
    func path(in rect: CGRect) -> Path { Path(rect.insetBy(dx: -dx, dy: -dy)) }
}

/// Places views left to right and starts a new line when the next one does
/// not fit, like words in a paragraph.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(subviews, maxWidth: proposal.width ?? .infinity)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, maxWidth: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(
                    at: CGPoint(x: x, y: y + (row.height - size.height) / 2),
                    proposal: ProposedViewSize(size)
                )
                x += size.width + spacing
            }
            y += row.height + lineSpacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(_ subviews: Subviews, maxWidth: CGFloat) -> [Row] {
        var rows: [Row] = []
        var current = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            if needed > maxWidth, !current.indices.isEmpty {
                rows.append(current)
                current = Row()
            }
            current.width = current.indices.isEmpty ? size.width : current.width + spacing + size.width
            current.height = max(current.height, size.height)
            current.indices.append(index)
        }
        if !current.indices.isEmpty { rows.append(current) }
        return rows
    }
}

/// Remembers the routes a rider picked at each stop, on this device only.
enum StopRouteFilter {
    private static func key(_ stopId: Int) -> String { "stopRouteFilter.\(stopId)" }

    static func load(stopId: Int) -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: key(stopId)) ?? [])
    }

    static func save(_ routeIds: Set<String>, stopId: Int) {
        if routeIds.isEmpty {
            UserDefaults.standard.removeObject(forKey: key(stopId))
        } else {
            UserDefaults.standard.set(routeIds.sorted(), forKey: key(stopId))
        }
    }
}

private struct StopScheduleDestinationLink: Hashable {}

private struct StopArrivalRow: View {
    let arrival: Arrival
    let badgeColumn: CGFloat
    /// "IU" or "BT", shown only at stops that both agencies serve.
    let agencyShortName: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    /// At accessibility text sizes the time goes under the destination,
    /// so neither has to break mid-word.
    private var detailLayout: AnyLayout {
        typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.xs))
            : AnyLayout(HStackLayout(spacing: Space.sm))
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            HStack(spacing: Space.md) {
                RouteIdentityBadge(
                    shortName: arrival.routeShortName,
                    colorHex: arrival.routeColor,
                    compact: true
                )
                .frame(minWidth: badgeColumn, alignment: .leading)

                detailLayout {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(arrival.destinationDisplayName)
                        .font(.body.weight(.semibold))
                        .lineLimit(2)

                    if let subtitle {
                        Text(subtitle)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }

                if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }

                // The countdown is the answer ("2 min"); the clock time
                // backs it up. Live predictions get the live mark.
                VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 0) {
                    HStack(spacing: Space.xs) {
                        if arrival.isRealtime {
                            Image(systemName: "dot.radiowaves.up.forward")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(Color.statusLive)
                        }
                        Text(relativeETA(now: context.date))
                            .font(.countdownSmall)
                            .monospacedDigit()
                    }
                    Text(arrival.arrivalTime, format: .dateTime.hour().minute())
                        .font(.footnote)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .fixedSize()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, Space.md)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(accessibilityText(now: context.date))
        }
    }

    /// "IU · Bus 673", "Bus 673" or "IU". A loop row's title is already the
    /// bus, so its subtitle names the route: "IU · W Route".
    private var subtitle: String? {
        var parts: [String] = []
        if let agencyShortName { parts.append(agencyShortName) }
        if arrival.isLoop {
            if arrival.busLabel != nil { parts.append(arrival.routeTitle) }
        } else if let busLabel = arrival.busLabel {
            parts.append(busLabel)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// "Due" also covers a bus up to five minutes late: the list keeps it
    /// (see `StopTimesService`), and it may still be at the stop.
    private func relativeETA(now: Date) -> String {
        let seconds = arrival.arrivalTime.timeIntervalSince(now)
        if seconds < 60 { return "Due" }
        return "\(max(1, Int(ceil(seconds / 60)))) min"
    }

    private func accessibilityText(now: Date) -> String {
        let agency = agencyShortName.map { "\($0) " } ?? ""
        let bus = arrival.vehicleId.map { ", bus \(TransitAgency.displayID($0))" } ?? ""
        let source = arrival.isRealtime ? ", live" : ", scheduled"
        return "\(agency)Route \(arrival.routeShortName), \(arrival.spokenDirection)\(bus)\(source), arriving at \(arrival.arrivalTime.formatted(date: .omitted, time: .shortened)), \(relativeETA(now: now))"
    }
}

private struct TodayStopScheduleView: View {
    let stopName: String
    let routes: [StopScheduleRoute]
    @State private var selectedRouteId: String
    /// Grows with Dynamic Type, so "10:11 PM" never breaks inside a cell.
    @ScaledMetric(relativeTo: .subheadline) private var timeCellWidth: CGFloat = 76

    init(stopName: String, routes: [StopScheduleRoute]) {
        self.stopName = stopName
        self.routes = routes
        _selectedRouteId = State(initialValue: routes.first?.id ?? "")
    }

    private var selectedRoute: StopScheduleRoute? {
        routes.first(where: { $0.id == selectedRouteId }) ?? routes.first
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            ScrollViewReader { proxy in
            ScrollView {
                if routes.isEmpty {
                    ContentUnavailableView(
                        "No Service Today",
                        systemImage: "calendar.badge.exclamationmark",
                        description: Text("There are no published trips at this stop for today's service calendar.")
                    )
                    .padding(.top, 48)
                } else {
                    VStack(alignment: .leading, spacing: Space.lg) {
                        Text(context.date, format: .dateTime.weekday(.wide).month(.wide).day())
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        routeSelector
                        if let route = selectedRoute {
                            ForEach(route.destinations) { destination in
                                destinationSection(destination, route: route, now: context.date)
                            }
                        }
                    }
                    .padding(Space.lg)
                }
            }
            // Late in the day most times are past. Open on the next bus,
            // so the rider does not scroll through the morning.
            .onAppear { scrollToNext(proxy, now: context.date) }
            .onChange(of: selectedRouteId) { scrollToNext(proxy, now: context.date) }
            }
        }
        .background(Color.canvas)
        .navigationTitle("Today's Schedule")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func scrollToNext(_ proxy: ScrollViewProxy, now: Date) {
        guard let next = selectedRoute?.destinations.first?.times.first(where: { $0.date >= now }) else { return }
        // Wait one run loop so the grid has laid out its cells.
        DispatchQueue.main.async {
            proxy.scrollTo(next.id, anchor: .center)
        }
    }

    private var routeSelector: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            if routes.count > 1 {
                Text("Select a route")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Space.md) {
                    ForEach(routes) { route in
                        routeSelectorChip(for: route)
                    }
                }
                .padding(.horizontal, 4)
                .padding(.vertical, 8)
            }
            .padding(.horizontal, -4)
        }
    }

    private func routeSelectorChip(for route: StopScheduleRoute) -> some View {
        let isSelected = selectedRouteId == route.id

        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
                selectedRouteId = route.id
            }
        } label: {
            VStack(spacing: 0) {
                RouteIdentityBadge(shortName: route.shortName, colorHex: route.colorHex, compact: true)
                    .overlay {
                        RoundedRectangle(cornerRadius: Radius.badge + 3, style: .continuous)
                            .strokeBorder(Color.primary, lineWidth: 2)
                            .padding(-3)
                            .opacity(isSelected ? 1 : 0)
                    }
                    .opacity(isSelected ? 1 : 0.35)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Route \(route.shortName)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint(isSelected ? "" : "Double tap to show this route's schedule")
    }

    private func destinationSection(
        _ destination: StopScheduleDestination,
        route: StopScheduleRoute,
        now: Date
    ) -> some View {
        let nextId = destination.times.first(where: { $0.date >= now })?.id
        return VStack(alignment: .leading, spacing: Space.md) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(destination.name)
                    .font(.headline)
                Text("\(destination.times.count) published times")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: timeCellWidth), spacing: Space.sm)], spacing: Space.sm) {
                ForEach(destination.times) { time in
                    ScheduleTimeCell(
                        time: time,
                        isNext: time.id == nextId,
                        tint: route.colorHex.map(Color.init(hex:)) ?? Color.brand,
                        now: now
                    )
                    .id(time.id)
                }
            }
        }
        .padding(Space.lg)
        .cardSurface()
    }
}

private struct ScheduleTimeCell: View {
    let time: StopScheduleTime
    let isNext: Bool
    let tint: Color
    let now: Date

    var body: some View {
        VStack(spacing: 2) {
            Text(time.date, format: .dateTime.hour().minute())
                .font(.subheadline.weight(isNext ? .bold : .medium))
                .monospacedDigit()
            if time.isNextCalendarDay {
                Text("Next day")
                    .font(.caption2)
            }
        }
        .foregroundStyle(time.date < now ? .secondary : .primary)
        .frame(maxWidth: .infinity, minHeight: 44)
        .background(isNext ? tint.opacity(0.18) : Color.surfaceInset, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        .overlay {
            if isNext {
                RoundedRectangle(cornerRadius: Radius.control, style: .continuous).strokeBorder(tint, lineWidth: 1.5)
            }
        }
        .accessibilityLabel("\(time.date.formatted(date: .omitted, time: .shortened))\(time.isNextCalendarDay ? ", next day" : "")\(isNext ? ", next departure" : "")")
    }
}

#Preview {
    let stop = Stop(id: 45121, name: "Kirkwood Ave & Indiana Ave", lat: 39.166595, lon: -86.542137)
    let route = Route(route_id: "6", route_short_name: "6", route_long_name: "Campus Loop", route_color: "EC0E0E")
    let now = Date()
    return StopDetailsSheet(
        stop: stop,
        arrivals: [Arrival(
            id: "1",
            stopId: stop.id,
            tripId: "trip1",
            routeId: route.id,
            routeShortName: route.route_short_name,
            routeColor: route.route_color,
            tripHeadsign: "Downtown via Kirkwood",
            arrivalTime: now.addingTimeInterval(420),
            scheduledTime: "20:43:00",
            isRealtime: true,
            vehicleId: "2494"
        )],
        servingRoutes: [route],
        hasRealtimeFeed: true
    )
}
