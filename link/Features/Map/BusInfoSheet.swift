import SwiftUI

/// The sheet for one live bus, built around the rider's question: "where is
/// this bus going, and when does it reach my stop?" The destination comes
/// first, then the next stop with a countdown, then the stops after it.
///
/// Times follow the stop sheet: the countdown is the answer ("4 min",
/// "Due"), the clock time backs it up, and live times carry the live mark.
struct BusInfoSheet: View {
    let bus: EnrichedVehicle
    let busInfo: BusInfo
    /// The bus is no longer in the live feed (no report for 3 minutes).
    var isLost: Bool = false
    @Environment(\.dismiss) private var dismiss
    @Environment(FavoriteStore.self) private var favoriteStore
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showsAllStops = false

    /// Stops shown before "Show All Stops".
    private static let stopLimit = 5

    private var visibleStops: [BusInfo.StopInfo] {
        showsAllStops ? busInfo.upcomingStops : Array(busInfo.upcomingStops.prefix(Self.stopLimit))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.lg) {
                    header
                    nextStopCard

                    if !busInfo.upcomingStops.isEmpty {
                        upcomingStops
                    }

                    freshness
                }
                .padding(.horizontal, Space.lg)
                .padding(.top, Space.xs)
                .padding(.bottom, Space.xl)
            }
            .background(Color.canvas)
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { favoriteButton }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close", systemImage: "xmark") { dismiss() }
                        .labelStyle(.iconOnly)
                        .tint(Color.primary)
                        .accessibilityLabel("Close bus details")
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    // MARK: - Header

    private var busNumber: String { "Bus \(TransitAgency.displayID(busInfo.vehicleId))" }

    /// A loop comes back where it started, so it has no destination: the
    /// title is the bus, and the route moves to the line under it.
    private var isLoop: Bool { busInfo.destination.isEmpty }

    private var title: String { isLoop ? busNumber : busInfo.destination }

    /// "IU Campus Bus · Bus 682", or "IU Campus Bus · B Route" for a loop.
    private var metadataLine: String {
        let detail = isLoop ? bus.routeLongName : busNumber
        guard let agency = bus.route?.agency else { return detail }
        return "\(agency.displayName) · \(detail)"
    }

    /// At accessibility sizes the parts of a row stack, so text gets the
    /// full width.
    private func stackedLayout(_ alignment: VerticalAlignment = .top, spacing: CGFloat) -> AnyLayout {
        typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.xs))
            : AnyLayout(HStackLayout(alignment: alignment, spacing: spacing))
    }

    private var headerLayout: AnyLayout { stackedLayout(spacing: Space.md) }
    private var labelLayout: AnyLayout { stackedLayout(.firstTextBaseline, spacing: Space.sm) }

    private var header: some View {
        headerLayout {
            RouteIdentityBadge(
                shortName: bus.routeShortName,
                colorHex: bus.route?.route_color
            )

            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(title)
                    .font(.title2.weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)

                Text(metadataLine)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Route \(bus.routeShortName), \(isLoop ? "loop" : busInfo.destination), \(metadataLine)")
        .accessibilityAddTraits(.isHeader)
    }

    // MARK: - Next stop

    /// At accessibility sizes the clock time goes under the countdown.
    private var timeLayout: AnyLayout {
        typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.xxs))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.sm))
    }

    @ViewBuilder
    private var nextStopCard: some View {
        if let stop = busInfo.currentStop {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                VStack(alignment: .leading, spacing: Space.md) {
                    labelLayout {
                        Label {
                            Text(busInfo.atStop ? "At Stop" : "Next Stop")
                                .foregroundStyle(.secondary)
                        } icon: {
                            Image(systemName: busInfo.atStop ? "bus.fill" : "mappin.circle.fill")
                                .foregroundStyle(bus.routeColor)
                        }
                        .font(.subheadline.weight(.semibold))

                        if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }

                        if let delay = delayText {
                            Text(delay)
                                .font(.footnote)
                                .foregroundStyle(isLate ? Color.statusWarning : Color.secondary)
                        }
                    }

                    Text(stop.name)
                        .font(.title3.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)

                    // At the stop, "At Stop" is the whole answer; a
                    // countdown would only repeat it.
                    if !busInfo.atStop {
                        timeLayout {
                            HStack(spacing: Space.xs) {
                                if stop.predictedArrival != nil { LiveMark() }
                                Text(countdown(to: stop.effectiveArrival, now: context.date))
                                    .font(.countdown)
                                    .monospacedDigit()
                            }
                            if !typeSize.isAccessibilitySize { Spacer(minLength: 0) }
                            Text(stop.effectiveArrival, format: .dateTime.hour().minute())
                                .font(.subheadline)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }

                    if busInfo.totalStopCount > 1 {
                        VStack(alignment: .leading, spacing: Space.xs) {
                            ProgressView(value: completedProgress)
                                .tint(bus.routeColor)
                            Text(remainingStopsText)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(Space.lg)
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardSurface()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(nextStopAccessibilityText(stop, now: context.date))
            }
        } else {
            ContentUnavailableView(
                "No Stop Details",
                systemImage: "location.slash",
                description: Text("Link can see where this bus is, but the live feed does not say which stops come next.")
            )
            .frame(maxWidth: .infinity)
            .padding(.vertical, Space.md)
        }
    }

    // MARK: - Upcoming stops

    private var upcomingStops: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            Text("Next Stops")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)

            VStack(spacing: 0) {
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    VStack(spacing: 0) {
                        ForEach(Array(visibleStops.enumerated()), id: \.element.id) { index, stop in
                            UpcomingBusStopRow(
                                stop: stop,
                                now: context.date,
                                tint: bus.routeColor,
                                isFirst: index == 0,
                                isLast: index == visibleStops.count - 1
                            )
                        }
                    }
                }
                .padding(.horizontal, Space.lg)

                if busInfo.upcomingStops.count > Self.stopLimit {
                    Divider()
                    Button {
                        withAnimation(.snappy) { showsAllStops.toggle() }
                    } label: {
                        Text(showsAllStops ? "Show Fewer Stops" : "Show All \(busInfo.upcomingStops.count) Stops")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .tint(Color.brand)
                }
            }
            .cardSurface()
        }
    }

    // MARK: - Freshness

    private var isOutOfDate: Bool {
        isLost || bus.freshness == .delayed
    }

    private var freshnessTitle: String {
        if isLost { return "Stopped reporting. Last seen" }
        if bus.freshness == .delayed { return "Last seen" }
        return "Location updated"
    }

    private var freshness: some View {
        TimelineView(.periodic(from: .now, by: 30)) { _ in
            Label {
                Text("\(freshnessTitle) \(busInfo.lastUpdated, format: .relative(presentation: .named, unitsStyle: .abbreviated))")
            } icon: {
                Image(systemName: isOutOfDate ? "exclamationmark.circle.fill" : "clock.arrow.circlepath")
                    .foregroundStyle(isOutOfDate ? Color.statusWarning : Color.secondary)
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .accessibilityElement(children: .combine)
        }
    }

    // MARK: - Favorite

    private var isFavorite: Bool { favoriteStore.isRouteFavorited(bus.vehicle.routeId) }

    private var favoriteButton: some View {
        Button {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            Task {
                await favoriteStore.toggleRouteFavorite(
                    routeId: bus.vehicle.routeId,
                    name: "Route \(bus.routeShortName)",
                    routeColor: bus.route?.route_color
                )
            }
        } label: {
            Image(systemName: isFavorite ? "heart.fill" : "heart")
                .foregroundStyle(isFavorite ? Color.favorite : Color.primary)
        }
        .accessibilityLabel(isFavorite ? "Remove route \(bus.routeShortName) from favorites" : "Add route \(bus.routeShortName) to favorites")
    }

    // MARK: - Text

    private var isLate: Bool { (busInfo.delayMinutes ?? 0) >= 2 }

    private var delayText: String? {
        guard let delay = busInfo.delayMinutes else { return nil }
        if delay >= 1 { return "\(delay) min late" }
        if delay <= -1 { return "\(-delay) min early" }
        return "On time"
    }

    private var completedProgress: Double {
        guard busInfo.totalStopCount > 1 else { return 0 }
        let completed = busInfo.totalStopCount - busInfo.remainingStopCount
        return Double(completed) / Double(busInfo.totalStopCount - 1)
    }

    /// Counts the stops after this one, the same number "Show All" uses.
    private var remainingStopsText: String {
        let after = busInfo.remainingStopCount - 1
        switch after {
        case ..<1: return "Last stop of this trip"
        case 1: return "1 more stop on this trip"
        default: return "\(after) more stops on this trip"
        }
    }

    private func nextStopAccessibilityText(_ stop: BusInfo.StopInfo, now: Date) -> String {
        var parts = [busInfo.atStop ? "At stop" : "Next stop", stop.name]
        if !busInfo.atStop {
            let value = countdown(to: stop.effectiveArrival, now: now)
            parts.append(value == "Due" ? "due now" : "in \(value)")
            parts.append("at \(stop.effectiveArrival.formatted(date: .omitted, time: .shortened))")
            parts.append(stop.predictedArrival == nil ? "scheduled" : "live")
        }
        if let delayText { parts.append(delayText) }
        if busInfo.totalStopCount > 1 { parts.append(remainingStopsText) }
        return parts.joined(separator: ", ")
    }
}

/// Same rule as the stop sheet: under a minute, or late, is "Due".
private func countdown(to date: Date, now: Date) -> String {
    let seconds = date.timeIntervalSince(now)
    if seconds < 60 { return "Due" }
    return "\(max(1, Int(ceil(seconds / 60)))) min"
}

/// The live mark from the stop sheet: this time comes from the live feed.
private struct LiveMark: View {
    var body: some View {
        Image(systemName: "dot.radiowaves.up.forward")
            .font(.caption.weight(.bold))
            .foregroundStyle(Color.statusLive)
            .accessibilityHidden(true)
    }
}

/// One stop after the next stop: a timeline dot, the name, and its time.
private struct UpcomingBusStopRow: View {
    let stop: BusInfo.StopInfo
    let now: Date
    let tint: Color
    let isFirst: Bool
    let isLast: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Half the height of one Body line. Only this part scales; the row
    /// padding above it does not.
    @ScaledMetric(relativeTo: .body) private var halfLine: CGFloat = 11
    /// From the row top to the middle of the first text line.
    private var dotCenter: CGFloat { Space.md + halfLine }

    private let dotSize: CGFloat = 10

    private var detailLayout: AnyLayout {
        typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.xxs))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: Space.sm))
    }

    var body: some View {
        HStack(alignment: .top, spacing: Space.md) {
            Color.clear.frame(width: dotSize)

            detailLayout {
                Text(stop.name)
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)

                if !typeSize.isAccessibilitySize { Spacer(minLength: Space.sm) }

                VStack(alignment: typeSize.isAccessibilitySize ? .leading : .trailing, spacing: 0) {
                    HStack(spacing: Space.xs) {
                        if stop.predictedArrival != nil { LiveMark() }
                        Text(countdown(to: stop.effectiveArrival, now: now))
                            .font(.countdownSmall)
                            .monospacedDigit()
                    }
                    Text(stop.effectiveArrival, format: .dateTime.hour().minute())
                        .font(.footnote)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                .fixedSize()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, Space.md)
        // The line fills the whole row height, so it joins the next dot at
        // any text size.
        .background(alignment: .topLeading) { timeline }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var timeline: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(isFirst ? Color.clear : tint.opacity(0.35))
                .frame(width: 2, height: max(0, dotCenter - dotSize / 2))
            Circle()
                .fill(tint)
                .frame(width: dotSize, height: dotSize)
            Rectangle()
                .fill(isLast ? Color.clear : tint.opacity(0.35))
                .frame(width: 2)
                .frame(maxHeight: .infinity)
        }
        .frame(width: dotSize)
    }

    private var accessibilityText: String {
        let value = countdown(to: stop.effectiveArrival, now: now)
        let when = value == "Due" ? "due now" : "in \(value)"
        let source = stop.predictedArrival == nil ? "scheduled" : "live"
        return "\(stop.name), \(when), at \(stop.effectiveArrival.formatted(date: .omitted, time: .shortened)), \(source)"
    }
}

struct BusInfo {
    let vehicleId: String
    let destination: String
    let currentStop: StopInfo?
    let atStop: Bool
    let delayMinutes: Int?
    let upcomingStops: [StopInfo]
    let remainingStopCount: Int
    let totalStopCount: Int
    let lastUpdated: Date
    let isRealtimeProgress: Bool

    struct StopInfo: Identifiable {
        let name: String
        let sequence: Int
        let scheduledArrival: Date
        let predictedArrival: Date?

        var id: Int { sequence }
        var effectiveArrival: Date { predictedArrival ?? scheduledArrival }
    }
}

#Preview {
    let now = Date()
    let vehicle = Vehicle(
        id: "2494",
        routeId: "6",
        tripId: "trip123",
        routeName: "6",
        latitude: 39.166595,
        longitude: -86.542137,
        heading: 45,
        speed: 8,
        currentStopSequence: 4,
        currentStatus: .inTransitTo,
        lastUpdated: now
    )
    let route = Route(route_id: "6", route_short_name: "6", route_long_name: "Campus Loop", route_color: "EC0E0E")
    let current = BusInfo.StopInfo(name: "Kirkwood Ave & Indiana Ave", sequence: 4, scheduledArrival: now.addingTimeInterval(240), predictedArrival: now.addingTimeInterval(300))
    let info = BusInfo(
        vehicleId: "2494",
        destination: "To Transit Center",
        currentStop: current,
        atStop: false,
        delayMinutes: 1,
        upcomingStops: [
            .init(name: "Indiana Memorial Union", sequence: 5, scheduledArrival: now.addingTimeInterval(600), predictedArrival: nil),
            .init(name: "Sample Gates", sequence: 6, scheduledArrival: now.addingTimeInterval(900), predictedArrival: nil)
        ],
        remainingStopCount: 3,
        totalStopCount: 10,
        lastUpdated: now,
        isRealtimeProgress: true
    )
    BusInfoSheet(bus: EnrichedVehicle(vehicle: vehicle, route: route), busInfo: info)
}
