import Foundation
import Observation
import SwiftUI
import CoreLocation
import MapKit

/// Service that coordinates static and realtime data with auto-refresh
@Observable
@MainActor
class DataSyncService {
    // Static data (loaded once)
    var routes: [Route] = []

    /// The routes a rider picks from: every route except IU's detour copies
    /// (WD, FD), which run the same trips as W and F. The Routes tab, the
    /// route filter and Service Hours list these. A detour bus follows its
    /// regular route's switch (`StopTimesService.addingDetourTwins`).
    var listedRoutes: [Route] { stopTimesService.droppingDetourTwins(routes) }
    var shapes: [Shape] = []
    var trips: [Trip] = []
    var stops: [Stop] = []
    var routeServiceHours: [RouteServiceHours] = []
    
    // Static lookup dictionaries built once during initialization
    private var tripLookup: [String: String] = [:]
    private var routeLookup: [String: Route] = [:]
    private var routePolylinesByRouteId: [String: [RoutePolyline]] = [:]
    
    // Realtime data (refreshed periodically)
    var vehicles: [Vehicle] = []
    private(set) var dataVersion = 0
    private(set) var isStaticDataReady = false
    
    // Track previous vehicles to detect changes
    private var previousVehicles: [Vehicle] = []

    // Freshness ("ghost bus") state. See `RealtimeFreshnessPolicy`.
    /// The last good vehicle feed of one agency.
    private struct AgencyVehicleFeed {
        /// Every vehicle in the feed, before the age rule is applied.
        var vehicles: [Vehicle]
        /// When the publisher built the feed file.
        var feedTimestamp: Date?
    }
    /// Last good vehicle feed per agency (`TransitAgency.id`). An agency whose
    /// fetch fails keeps its entry, so its buses age out by the normal rule
    /// while the other agencies stay live.
    private var agencyVehicleFeeds: [String: AgencyVehicleFeed] = [:]
    /// Every reported vehicle of every agency, before the age rule is applied.
    private var reportedVehicles: [Vehicle] {
        APIConfig.agencies.flatMap { agencyVehicleFeeds[$0.id]?.vehicles ?? [] }
    }
    /// Trip updates as fetched, before the prediction age rule is applied.
    private var reportedTripUpdates: [String: TripUpdate] = [:]
    /// The feed server's clock, from the most recent vehicle response. All
    /// agencies' feeds are served by the same host.
    private var vehicleFeedClock: ServerClockSample?
    /// Vehicles that missed a report. The map draws them dimmed.
    private(set) var delayedVehicleIds: Set<String> = []
    /// Agencies whose vehicle feed has stopped updating.
    private(set) var staleAgencyIds: Set<String> = []
    /// True when every agency's feed has stopped updating.
    private(set) var isLiveFeedStale = false
    /// How old the newest feed is, on the server clock. Set only while
    /// `isLiveFeedStale` is true.
    private(set) var staleFeedAge: TimeInterval?
    
    // State
    var lastUpdated: Date?
    var lastPositionUpdate: Date?
    var errorMessage: String?
    var isOffline = false
    /// True only when the feed is current and reports no buses. A paused feed
    /// shows a banner on the map instead of the "no buses" screen.
    var hasNoBuses: Bool {
        vehicles.isEmpty && lastUpdated != nil && !isOffline && !isLiveFeedStale
    }
    
    // Stop times service for calculating arrivals
    let stopTimesService = StopTimesService()
    
    // Cached trip updates for better performance
    private var cachedTripUpdates: [String: TripUpdate]?
    private(set) var tripUpdatesGeneration: Date?
    
    private let realtimeService = RealtimeService.shared
    private let realtimeETAService = RealtimeETAService.shared
    private let staticDataService = StaticDataService.shared
    
    // Auto-refresh configuration
    private var refreshTask: Task<Void, Never>?
    private var initialRefreshTask: Task<Void, Never>?
    private var isRefreshing = false
    private let refreshInterval: TimeInterval = APIConfig.vehicleRefreshInterval
    private var retryDelay: TimeInterval = 5.0
    private let maxRetryDelay: TimeInterval = 20.0
    
    // Track initialization state
    private var isInitialized = false
    /// The load in progress, so a second caller waits for it instead of
    /// loading again. The app starts the load during onboarding, and the map
    /// asks for it again when it appears.
    private var initializationTask: Task<Void, Never>?

    init() {}

    /// Initialize service by loading static data
    /// Idempotent: skips if already initialized to prevent reloading static data and restarting refresh cycle
    /// Static data loads synchronously, then realtime refresh starts in background without blocking
    func initialize() async {
        // Skip if already initialized
        guard !isInitialized else { return }
        if let initializationTask {
            await initializationTask.value
            return
        }
        let task = Task { await loadStaticDataAndStartRefresh() }
        initializationTask = task
        await task.value
        // Cleared so a failed load can be tried again.
        initializationTask = nil
    }

    private func loadStaticDataAndStartRefresh() async {

        // Start the realtime network downloads immediately, in parallel with
        // static decoding below, instead of only after static data is ready.
        // Without this, the first stop/bus sheet tapped before the background
        // refresh finishes has to perform its own cold fetch and feels slow;
        // every tap after that hits the now-warm cache. Vehicle positions have
        // no static-data dependency; trip updates only need `stopTimesData`
        // for the final mapping step, so the download+decode can start early
        // and the mapping happens once static data is ready below.
        // Explicit .userInitiated so these compete fairly for the cooperative
        // thread pool with the .userInitiated static-decode work below,
        // instead of relying on ambient priority inheritance from whatever
        // called initialize().
        for agency in APIConfig.agencies {
            Task(priority: .userInitiated) { [realtimeService] in
                _ = try? await realtimeService.fetchVehicles(for: agency)
            }
        }
        Task(priority: .userInitiated) { [realtimeETAService] in
            await realtimeETAService.prefetchTripUpdates()
        }

        // Decode bundled data and build its largest indexes away from the main
        // actor so launch remains responsive on slower devices.
        let snapshot = await staticDataService.loadAll()
        let preparedStopTimes = await Task.detached(priority: .userInitiated) {
            StopTimesService.prepare(stopTimesData: snapshot.stopTimes, trips: snapshot.trips)
        }.value

        routes = snapshot.routes
        shapes = snapshot.shapes
        trips = snapshot.trips
        stops = snapshot.stops
        unifiedStops = StopMerger.build(from: stops)
        unifiedStopByMemberId = Dictionary(uniqueKeysWithValues: unifiedStops.flatMap { group in
            group.memberIds.map { ($0, group) }
        })
        routeServiceHours = snapshot.routeServiceHours
        
        // Build trip lookup dictionary for O(1) access
        tripLookup = Dictionary(uniqueKeysWithValues: trips.map { ($0.trip_id, $0.route_id) })
        routeLookup = Dictionary(uniqueKeysWithValues: routes.map { ($0.route_id, $0) })
        buildRoutePolylineLookup()
        
        // Initialize stop times service
        stopTimesService.initialize(
            stopTimesData: snapshot.stopTimes,
            routes: routes,
            trips: trips,
            serviceCalendar: snapshot.serviceCalendar,
            preparedData: preparedStopTimes,
            stopNames: Dictionary(stops.map { stop in
                (stop.id, StopLabel.shortName(unifiedStopByMemberId[stop.id]?.name ?? stop.name))
            }, uniquingKeysWith: { first, _ in first })
        )
        await realtimeETAService.setStopTimesData(snapshot.stopTimes)

        // Mark as initialized BEFORE starting realtime refresh
        // This allows the UI to proceed immediately while realtime data loads in background
        isStaticDataReady = !routes.isEmpty
        isInitialized = isStaticDataReady
        dataVersion &+= 1
        
        // Start auto-refresh for realtime data (runs asynchronously, doesn't block initialization)
        if isStaticDataReady {
            startAutoRefresh()
        }
    }
    
    /// Manually refresh realtime data
    func refresh(forceRefresh: Bool = false) async {
        // Drop duplicate manual/reconnection/timer refreshes while the shared
        // request is already in flight.
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        errorMessage = nil
        
        do {
            // Fetch every agency's vehicles and the trip updates in parallel
            async let tripUpdatesTask = realtimeETAService.fetchTripUpdates(forceRefresh: false)
            let vehicleResults = await fetchVehicleFeeds(forceRefresh: forceRefresh)
            if let tripUpdates = try? await tripUpdatesTask {
                reportedTripUpdates = tripUpdates
            }

            // Offline only when every agency failed. One failing agency keeps
            // its last buses, which then age out by the ghost-bus rule.
            let snapshots = vehicleResults.compactMap { try? $0.get() }
            if snapshots.isEmpty {
                for result in vehicleResults {
                    if case .failure(let error) = result { throw error }
                }
                throw NetworkError.noData
            }
            for snapshot in snapshots {
                agencyVehicleFeeds[snapshot.agencyId] = AgencyVehicleFeed(
                    vehicles: resolveRoutes(in: snapshot.vehicles),
                    feedTimestamp: snapshot.feedTimestamp
                )
                if vehicleFeedClock.map({ snapshot.serverClock.receivedAt > $0.receivedAt }) ?? true {
                    vehicleFeedClock = snapshot.serverClock
                }
            }

            let fetchedVehicles = reportedVehicles
            notePositionChanges(in: fetchedVehicles)
            previousVehicles = fetchedVehicles
            lastUpdated = Date()
            isOffline = false
            
            // Reset retry delay on success
            retryDelay = 5.0
        } catch {
            errorMessage = error.localizedDescription
            isOffline = true
            
            // Apply exponential backoff
            retryDelay = min(retryDelay * 2, maxRetryDelay)
        }

        // Age the data on every attempt, including failed ones, so buses and
        // predictions still expire while the network is down.
        applyFreshness()
    }

    /// Fetch every agency's vehicle feed in parallel, in `APIConfig.agencies` order.
    private func fetchVehicleFeeds(forceRefresh: Bool) async -> [Result<VehicleFeedSnapshot, Error>] {
        await withTaskGroup(of: (Int, Result<VehicleFeedSnapshot, Error>).self) { [realtimeService] group in
            for (index, agency) in APIConfig.agencies.enumerated() {
                group.addTask {
                    do {
                        return (index, .success(try await realtimeService.fetchVehicles(for: agency, forceRefresh: forceRefresh)))
                    } catch {
                        return (index, .failure(error))
                    }
                }
            }
            var results: [(Int, Result<VehicleFeedSnapshot, Error>)] = []
            for await result in group { results.append(result) }
            return results.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    /// Fill in the route of vehicles that report a trip but no route, using
    /// the static trip lookup (IDs are already mapped by agency).
    private func resolveRoutes(in vehicles: [Vehicle]) -> [Vehicle] {
        vehicles.map { vehicle in
            if vehicle.routeId.isEmpty && !vehicle.routeName.isEmpty,
               let routeId = tripLookup[vehicle.routeName] {
                return Vehicle(
                    id: vehicle.id,
                    routeId: routeId,
                    tripId: vehicle.tripId,
                    routeName: routeId,
                    latitude: vehicle.latitude,
                    longitude: vehicle.longitude,
                    heading: vehicle.heading,
                    speed: vehicle.speed,
                    vehicleLabel: vehicle.vehicleLabel,
                    currentStopSequence: vehicle.currentStopSequence,
                    currentStopId: vehicle.currentStopId,
                    currentStatus: vehicle.currentStatus,
                    serviceDateKey: vehicle.serviceDateKey,
                    lastUpdated: vehicle.lastUpdated
                )
            }
            return vehicle
        }
    }

    /// Apply the ghost-bus and stale-feed rules to the latest reported data.
    ///
    /// Ages use the feed server's clock, advanced with a monotonic clock since
    /// the last response, so a wrong phone clock cannot hide or keep buses.
    private func applyFreshness(at instant: ContinuousClock.Instant = .now) {
        guard let vehicleFeedClock else { return }
        let serverNow = vehicleFeedClock.now(at: instant)

        var visibleVehicles: [Vehicle] = []
        var delayedIds: Set<String> = []
        for vehicle in reportedVehicles {
            switch RealtimeFreshnessPolicy.freshness(vehicleTimestamp: vehicle.lastUpdated, serverNow: serverNow) {
            case .live:
                visibleVehicles.append(vehicle)
            case .delayed:
                visibleVehicles.append(vehicle)
                delayedIds.insert(vehicle.id)
            case nil:
                continue
            }
        }
        if visibleVehicles != vehicles || delayedIds != delayedVehicleIds {
            vehicles = visibleVehicles
            delayedVehicleIds = delayedIds
            dataVersion &+= 1
        }

        // A feed is stale when its file has stopped updating. The banner shows
        // only when every agency's feed is stale; one paused agency just loses
        // its buses by the ghost-bus rule.
        let feedTimestamps = agencyVehicleFeeds.compactMapValues(\.feedTimestamp)
        let staleIds = Set(feedTimestamps.filter {
            RealtimeFreshnessPolicy.isFeedStale(feedTimestamp: $0.value, serverNow: serverNow)
        }.keys)
        let allStale = !feedTimestamps.isEmpty && staleIds.count == feedTimestamps.count
        let newStaleAge = allStale
            ? feedTimestamps.values.map { serverNow.timeIntervalSince($0) }.min()
            : nil
        if staleIds != staleAgencyIds {
            staleAgencyIds = staleIds
            // The map keeps a paused agency's routes (`mapRouteIds`).
            dataVersion &+= 1
        }
        if allStale != isLiveFeedStale { isLiveFeedStale = allStale }
        if newStaleAge != staleFeedAge { staleFeedAge = newStaleAge }

        // Old predictions are dropped, so stop sheets fall back to the schedule
        // instead of showing a frozen ETA.
        let freshTripUpdates = reportedTripUpdates.filter {
            RealtimeFreshnessPolicy.isPredictionFresh(timestamp: $0.value.timestamp, serverNow: serverNow)
        }
        cachedTripUpdates = freshTripUpdates.isEmpty ? nil : freshTripUpdates
        let generation = freshTripUpdates.values.map(\.timestamp).max()
        if generation != tripUpdatesGeneration { tripUpdatesGeneration = generation }
        stopTimesService.updateTripUpdates(freshTripUpdates)
    }

    /// Track when any bus last moved, for the "Updated Xs ago" timer.
    private func notePositionChanges(in newVehicles: [Vehicle]) {
        let previousById = Dictionary(
            previousVehicles.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let anyChanged = newVehicles.contains { vehicle in
            guard let previous = previousById[vehicle.id] else { return true }
            return vehicle.hasChanged(from: previous)
        }
        if anyChanged {
            lastPositionUpdate = Date()
        }
    }
    
    /// Start automatic refresh cycle
    /// Initial fetch runs in background without blocking initialization, then periodic refreshes continue
    func startAutoRefresh() {
        // Cancel existing task if any
        refreshTask?.cancel()

        // Data may have aged while refresh was paused (app in background).
        // Expire it now instead of showing it until the first fetch returns.
        applyFreshness()
        
        // Start initial fetch in background task (non-blocking)
        // This allows the UI to proceed immediately after static data loads
        initialRefreshTask?.cancel()
        initialRefreshTask = Task { [weak self] in
            await self?.refresh()
        }
        
        // Start periodic refresh loop in separate task
        refreshTask = Task { [weak self] in
            guard let self = self else { return }
            
            // Wait for initial delay before first periodic refresh
            // This gives the initial fetch time to complete
            while !Task.isCancelled {
                let delay = self.isOffline ? self.retryDelay : self.refreshInterval
                try? await Task.sleep(for: .seconds(delay))
                
                if !Task.isCancelled {
                    await self.refresh()
                }
            }
        }
    }

    func resumeAutoRefreshIfNeeded() {
        guard isInitialized, refreshTask == nil else { return }
        startAutoRefresh()
    }
    
    /// Stop automatic refresh
    func stopAutoRefresh() {
        initialRefreshTask?.cancel()
        initialRefreshTask = nil
        refreshTask?.cancel()
        refreshTask = nil
    }
    
    /// Get cached trip updates (used by sheets to avoid redundant fetching)
    func getCachedTripUpdates() -> [String: TripUpdate]? {
        cachedTripUpdates
    }
    
    /// Get route by ID
    func route(for routeId: String) -> Route? {
        routeLookup[routeId]
    }
    
    /// Get enriched vehicle data with route information
    func enrichedVehicles() -> [EnrichedVehicle] {
        vehicles.map { vehicle in
            let route = self.route(for: vehicle.routeId)
            return EnrichedVehicle(
                vehicle: vehicle,
                route: route,
                freshness: delayedVehicleIds.contains(vehicle.id) ? .delayed : .live
            )
        }
    }
    
    /// Routes the map draws, with their stops and lines. Normally the routes
    /// with a live bus. While an agency's feed is paused, its buses are hidden,
    /// so use its routes that were running at the last report. Riders can then
    /// still open a stop and read its scheduled times.
    var mapRouteIds: Set<String> {
        var routeIds = Set(vehicles.map(\.routeId))
        for agencyId in staleAgencyIds {
            routeIds.formUnion(agencyVehicleFeeds[agencyId]?.vehicles.map(\.routeId) ?? [])
        }
        // A bus on a detour copy (FD) means its regular route (F) is
        // running, since riders only see the regular route.
        for routeId in routeIds {
            if let regular = stopTimesService.regularRouteId(forDetour: routeId) {
                routeIds.insert(regular)
            }
        }
        return routeIds
    }

    // MARK: - Per-agency status

    /// One entry per physical stop: duplicate IDs and BT/IU stops on the same
    /// corner are merged. Built at launch from `stops`. See `UnifiedStop`.
    private(set) var unifiedStops: [UnifiedStop] = []
    @ObservationIgnored
    private var unifiedStopByMemberId: [Int: UnifiedStop] = [:]

    /// The physical stop that a GTFS stop ID belongs to.
    func unifiedStop(for stopId: Int) -> UnifiedStop? {
        unifiedStopByMemberId[stopId]
    }

    /// Every route that serves any member of the stop, in agency order, then
    /// numeric-aware by short name.
    func routes(for group: UnifiedStop) -> [Route] {
        var seen = Set<String>()
        // WD and W are the same buses: one chip.
        let routes = stopTimesService.droppingDetourTwins(
            group.memberIds
                .flatMap { stopTimesService.getRoutesForStop($0) }
                .filter { seen.insert($0.route_id).inserted }
        )
        let agencyOrder = Dictionary(uniqueKeysWithValues: TransitAgency.all.enumerated().map { ($1.id, $0) })
        return routes.sorted { lhs, rhs in
            let (l, r) = (agencyOrder[lhs.agency_id] ?? .max, agencyOrder[rhs.agency_id] ?? .max)
            if l != r { return l < r }
            return lhs.route_short_name.localizedStandardCompare(rhs.route_short_name) == .orderedAscending
        }
    }

    /// Upcoming arrivals at every member of the stop, merged and sorted.
    func upcomingArrivals(at group: UnifiedStop, perMember: Int = 10) async -> [Arrival] {
        let tripUpdates = getCachedTripUpdates()
        var merged: [Arrival] = []
        for stopId in group.memberIds {
            merged += await stopTimesService.getUpcomingArrivals(for: stopId, maxArrivals: perMember, tripUpdates: tripUpdates)
        }
        // A trip passes a place once; keep one row per trip.
        var seenTrips = Set<String>()
        return stopTimesService.mergingDetourTwins(
            merged
                .sorted { $0.arrivalTime < $1.arrivalTime }
                .filter { seenTrips.insert($0.tripId).inserted }
        )
    }

    /// Today's published schedule at every member of the stop. A route listed
    /// under two member IDs is combined into one entry.
    func todaySchedule(at group: UnifiedStop) -> [StopScheduleRoute] {
        var order: [String] = []
        var byRoute: [String: StopScheduleRoute] = [:]
        for stopId in group.memberIds {
            for route in stopTimesService.getTodaySchedule(for: stopId) {
                if let existing = byRoute[route.id] {
                    byRoute[route.id] = Self.combine(existing, route)
                } else {
                    order.append(route.id)
                    byRoute[route.id] = route
                }
            }
        }
        return stopTimesService.foldingDetourTwins(order.compactMap { byRoute[$0] })
    }

    private static func combine(_ a: StopScheduleRoute, _ b: StopScheduleRoute) -> StopScheduleRoute {
        var destinationOrder: [String] = []
        var times: [String: (name: String, times: [StopScheduleTime])] = [:]
        for destination in a.destinations + b.destinations {
            if times[destination.name] == nil { destinationOrder.append(destination.name) }
            times[destination.name, default: (destination.name, [])].times += destination.times
        }
        let destinations = destinationOrder.compactMap { name -> StopScheduleDestination? in
            guard let entry = times[name] else { return nil }
            var seen = Set<String>()
            let sorted = entry.times.sorted { $0.date < $1.date }.filter { seen.insert($0.tripId).inserted }
            return StopScheduleDestination(id: "\(a.id)-\(name)", name: name, times: sorted)
        }
        return StopScheduleRoute(
            id: a.id, shortName: a.shortName, longName: a.longName,
            colorHex: a.colorHex, destinations: destinations
        )
    }

    @ObservationIgnored
    private var nextServiceCache: [String: (start: Date?, computedAt: Date)] = [:]

    /// Routes of one agency.
    func routes(of agency: TransitAgency) -> [Route] {
        routes.filter { $0.agency_id == agency.id }
    }

    /// True when the agency has at least one bus on the map.
    func hasBuses(_ agency: TransitAgency) -> Bool {
        vehicles.contains { agency.owns(stringID: $0.routeId) }
    }

    /// When the agency's first trip after now starts, from the published
    /// schedule and service calendar. Cached for a minute, because views ask
    /// for it while drawing.
    func nextServiceStart(for agency: TransitAgency, now: Date = Date()) -> Date? {
        if let cached = nextServiceCache[agency.id], now.timeIntervalSince(cached.computedAt) < 60 {
            return cached.start.flatMap { $0 > now ? $0 : nil }
                ?? computeNextServiceStart(for: agency, now: now)
        }
        return computeNextServiceStart(for: agency, now: now)
    }

    private func computeNextServiceStart(for agency: TransitAgency, now: Date) -> Date? {
        let routeIds = Set(routes(of: agency).map(\.route_id))
        let start = stopTimesService.nextServiceStart(forRoutes: routeIds, after: now)
        nextServiceCache[agency.id] = (start, now)
        return start
    }

    /// Get route polylines for all active routes
    func getActiveRoutePolylines() -> [RoutePolyline] {
        mapRouteIds.flatMap { routePolylinesByRouteId[$0] ?? [] }
    }

    /// Precompute shape grouping and sorting once. Realtime refreshes then only
    /// select the already-built polylines for currently active routes.
    private func buildRoutePolylineLookup() {
        let shapesById = Dictionary(grouping: shapes, by: \.shape_id)
            .mapValues { $0.sorted { $0.shape_pt_sequence < $1.shape_pt_sequence } }
        let tripsByRoute = Dictionary(grouping: trips, by: \.route_id)
        var result: [String: [RoutePolyline]] = [:]

        for route in routes {
            let shapeIds = Set(tripsByRoute[route.route_id, default: []].compactMap(\.shape_id))
            let routeColor = route.route_color.flatMap { $0.isEmpty ? nil : Color(hex: $0) } ?? .blue
            result[route.route_id] = shapeIds.compactMap { shapeId in
                guard let shapePoints = shapesById[shapeId], !shapePoints.isEmpty else { return nil }
                return RoutePolyline(
                    id: shapeId,
                    coordinates: shapePoints.map {
                        CLLocationCoordinate2D(latitude: $0.shape_pt_lat, longitude: $0.shape_pt_lon)
                    },
                    color: routeColor,
                    routeId: route.route_id,
                    routeName: route.route_short_name
                )
            }
        }

        routePolylinesByRouteId = result
    }
    
    // Note: deinit for @MainActor classes cannot call async methods
    // The refreshTask will be automatically cancelled when the instance is deallocated
}

/// Vehicle enriched with static route data
struct EnrichedVehicle: Identifiable {
    let vehicle: Vehicle
    let route: Route?
    var freshness: VehicleFreshness = .live
    
    var id: String { vehicle.id }
    var routeColor: Color {
        if let hex = route?.route_color, !hex.isEmpty {
            return Color(hex: hex)
        }
        return .blue
    }
    var routeShortName: String { route?.route_short_name ?? vehicle.routeName }
    var routeLongName: String { route?.route_long_name ?? vehicle.routeName }
    var coordinate: CLLocationCoordinate2D { vehicle.coordinate }
    var heading: Double? { vehicle.heading }
    var lastUpdated: Date { vehicle.lastUpdated }
}

/// Extension to convert hex color string to SwiftUI Color
extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch hex.count {
        case 3: // RGB (12-bit)
            (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6: // RGB (24-bit)
            (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8: // ARGB (32-bit)
            (a, r, g, b) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default:
            (a, r, g, b) = (255, 0, 0, 0)
        }

        self.init(
            .sRGB,
            red: Double(r) / 255,
            green: Double(g) / 255,
            blue:  Double(b) / 255,
            opacity: Double(a) / 255
        )
    }
}

/// Represents a route polyline with its color
struct RoutePolyline: Identifiable {
    let id: String // shape_id
    let coordinates: [CLLocationCoordinate2D]
    let color: Color
    let routeId: String
    let routeName: String
}
