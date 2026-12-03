import Foundation

struct StopTimesPreparedData: Sendable {
    let routeToStops: [String: Set<Int>]
    let routeIdsByStop: [Int: Set<String>]
    let scheduledTimesByStop: [Int: [ScheduledStopTime]]
}

struct ScheduledStopTime: Sendable {
    let tripId: String
    let arrivalTime: String
}

/// Service for processing stop times and calculating upcoming arrivals
@MainActor
final class StopTimesService {
    private static let transitCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = TimeZone(identifier: "America/New_York") ?? .current
        return calendar
    }()

    // Stop times data: tripId -> [StopTimeEntry]
    private var stopTimesData: StopTimesData = [:]
    
    // Reference to routes and trips for enrichment
    private var routes: [Route] = []
    private var trips: [Trip] = []
    
    // Lookup dictionaries for performance
    private var routeLookup: [String: Route] = [:]
    private var tripLookup: [String: Trip] = [:]
    
    // Route to stops lookup: routeId -> Set<Int> (stop IDs)
    // Built during initialization for O(1) access in getStopsForRoutes
    private var routeToStops: [String: Set<Int>] = [:]

    /// Direct stop-to-route lookup used by map rendering and stop sheets.
    private var routeIdsByStop: [Int: Set<String>] = [:]
    private var scheduledTimesByStop: [Int: [ScheduledStopTime]] = [:]

    private var serviceCalendarsById: [String: GTFSServiceCalendar] = [:]
    private var serviceExceptionsByDate: [String: [String: Int]] = [:]

    /// Memoized, sorted `getRoutesForStop` results. `routeIdsByStop`/`routeLookup`
    /// never change after `initialize()`, so once a stop's route list is sorted
    /// it's valid for the rest of the session. Without this, `MapViewModel.
    /// rebuildMapSnapshot()` re-sorts every stop's routes on every realtime
    /// refresh (~every 15s), which is cheap in a Release build but can run into
    /// seconds in an unoptimized Debug build across hundreds of stops — enough
    /// to visibly stall an in-flight tap-to-sheet interaction on the main actor.
    private var routesForStopCache: [Int: [Route]] = [:]

    // Cache for recent arrivals to avoid redundant fetching
    private var arrivalsCache: [Int: (arrivals: [Arrival], timestamp: Date)] = [:]
    private let cacheTimeout: TimeInterval = 10.0 // Cache arrivals for 10 seconds
    private var latestTripUpdates: [String: TripUpdate]?
    private var latestTripUpdateGeneration: Date?
    private var latestTripUpdateIds: Set<String> = []

    /// Rider-facing stop names (the merged stop's name), for trip destinations.
    private var stopNames: [Int: String] = [:]
    /// Memoized `destination(forTripId:)`. Trips never change after `initialize()`.
    private var destinationCache: [String: String] = [:]
    /// Detour route ID -> its regular route ID ("WD" -> "W"). IU publishes a
    /// detour copy of a route with the same trips and times as the regular
    /// one, but only one of them runs.
    private var regularRouteIdByDetour: [String: String] = [:]
    
    init() {}
    
    /// Initialize with stop times data and route/trip information
    func initialize(
        stopTimesData: StopTimesData,
        routes: [Route],
        trips: [Trip],
        serviceCalendar: GTFSServiceCalendarData,
        preparedData: StopTimesPreparedData,
        stopNames: [Int: String] = [:]
    ) {
        self.stopTimesData = stopTimesData
        self.stopNames = stopNames
        destinationCache.removeAll()
        self.routes = routes
        self.trips = trips
        
        // Build lookup dictionaries
        self.routeLookup = Dictionary(uniqueKeysWithValues: routes.map { ($0.route_id, $0) })
        self.tripLookup = Dictionary(uniqueKeysWithValues: trips.map { ($0.trip_id, $0) })
        
        routeToStops = preparedData.routeToStops
        routeIdsByStop = preparedData.routeIdsByStop
        scheduledTimesByStop = preparedData.scheduledTimesByStop
        serviceCalendarsById = Dictionary(
            uniqueKeysWithValues: serviceCalendar.calendars.map { ($0.service_id, $0) }
        )
        serviceExceptionsByDate = Dictionary(
            grouping: serviceCalendar.exceptions,
            by: \.date
        ).mapValues { exceptions in
            Dictionary(uniqueKeysWithValues: exceptions.map { ($0.service_id, $0.exception_type) })
        }
        routesForStopCache.removeAll()
        regularRouteIdByDetour = Self.detourTwins(in: routes)
    }

    /// Pairs each detour route with the regular route it copies: same bus
    /// system, a long name that ends in "Detour", and the short name plus "D".
    nonisolated static func detourTwins(in routes: [Route]) -> [String: String] {
        var result: [String: String] = [:]
        for detour in routes where detour.route_long_name.localizedCaseInsensitiveContains("detour")
            && detour.route_short_name.count > 1
            && detour.route_short_name.uppercased().hasSuffix("D") {
            let baseName = String(detour.route_short_name.dropLast())
            if let regular = routes.first(where: {
                $0.agency_id == detour.agency_id && $0.route_short_name == baseName && $0.route_id != detour.route_id
            }) {
                result[detour.route_id] = regular.route_id
            }
        }
        return result
    }

    /// One row per real bus. A detour trip and its regular twin due at the
    /// same scheduled time are the same bus, so the rider sees it once. The
    /// live one wins; with neither live, the regular route wins.
    func mergingDetourTwins(_ arrivals: [Arrival]) -> [Arrival] {
        guard !regularRouteIdByDetour.isEmpty else { return arrivals }
        func isBetter(_ lhs: Arrival, than rhs: Arrival) -> Bool {
            if lhs.isRealtime != rhs.isRealtime { return lhs.isRealtime }
            let lhsDetour = regularRouteIdByDetour[lhs.routeId] != nil
            let rhsDetour = regularRouteIdByDetour[rhs.routeId] != nil
            if lhsDetour != rhsDetour { return !lhsDetour }
            return lhs.arrivalTime < rhs.arrivalTime
        }
        var bestByKey: [String: Arrival] = [:]
        var order: [String] = []
        for arrival in arrivals {
            let routeKey = regularRouteIdByDetour[arrival.routeId] ?? arrival.routeId
            let key = "\(routeKey)|\(arrival.serviceDateKey)|\(arrival.scheduledTime)"
            if let existing = bestByKey[key] {
                if isBetter(arrival, than: existing) { bestByKey[key] = arrival }
            } else {
                order.append(key)
                bestByKey[key] = arrival
            }
        }
        // Show the kept bus as the regular route, so the stop has one W
        // chip and one W row, never a W and a WD for the same bus.
        return order.compactMap { bestByKey[$0] }
            .map { arrival in
                guard let regularId = regularRouteIdByDetour[arrival.routeId],
                      let regular = routeLookup[regularId] else { return arrival }
                return arrival.relabeled(as: regular)
            }
            .sorted { $0.arrivalTime < $1.arrivalTime }
    }

    /// Drops a detour route when its regular twin is in the list too: they
    /// are the same buses, so the rider sees one chip.
    /// The regular route a detour route copies (F for FD), or nil.
    func regularRouteId(forDetour routeId: String) -> String? {
        regularRouteIdByDetour[routeId]
    }

    /// The ids plus each detour route whose regular route is in them, so a
    /// detour bus shows and hides with its regular route (FD with F).
    func addingDetourTwins(_ routeIds: Set<String>) -> Set<String> {
        var result = routeIds.filter { regularRouteIdByDetour[$0] == nil }
        for (detour, regular) in regularRouteIdByDetour where result.contains(regular) {
            result.insert(detour)
        }
        return result
    }

    func droppingDetourTwins(_ routes: [Route]) -> [Route] {
        let ids = Set(routes.map(\.route_id))
        return routes.filter { route in
            guard let regular = regularRouteIdByDetour[route.route_id] else { return true }
            return !ids.contains(regular)
        }
    }

    /// Folds a detour route's schedule into its regular twin when both are
    /// listed. A time both have (the same bus) shows once.
    func foldingDetourTwins(_ schedule: [StopScheduleRoute]) -> [StopScheduleRoute] {
        let ids = Set(schedule.map(\.id))
        var folded: [String: [StopScheduleDestination]] = [:]
        for route in schedule {
            guard let regularId = regularRouteIdByDetour[route.id], ids.contains(regularId) else { continue }
            let regularName = routeLookup[regularId]?.route_long_name
            folded[regularId, default: []] += route.destinations.map { destination in
                // A loop's card is named after its route: "W Route Detour"
                // becomes "W Route", so the times join one card.
                let name = destination.name == route.longName ? (regularName ?? destination.name) : destination.name
                return StopScheduleDestination(id: "\(regularId)-\(name)", name: name, times: destination.times)
            }
        }
        guard !folded.isEmpty else { return schedule }
        return schedule.compactMap { route -> StopScheduleRoute? in
            if let regularId = regularRouteIdByDetour[route.id], ids.contains(regularId) { return nil }
            guard let extra = folded[route.id] else { return route }
            var order: [String] = []
            var times: [String: [StopScheduleTime]] = [:]
            for destination in route.destinations + extra {
                if times[destination.name] == nil { order.append(destination.name) }
                times[destination.name, default: []] += destination.times
            }
            let destinations = order.map { name in
                var seen = Set<String>()
                let unique = (times[name] ?? [])
                    .sorted { $0.date < $1.date }
                    .filter { seen.insert($0.rawTime).inserted }
                return StopScheduleDestination(id: "\(route.id)-\(name)", name: name, times: unique)
            }
            return StopScheduleRoute(
                id: route.id, shortName: route.shortName, longName: route.longName,
                colorHex: route.colorHex, destinations: destinations
            )
        }
    }
    
    // MARK: - Trip direction

    /// Where a trip goes, in rider words: "To Transit Center". "" for a
    /// loop, which comes back where it started. GTFS headsigns here are often only "Inbound"
    /// or "Outbound", which tells a rider nothing. A real headsign ("Leaving
    /// Campus") is kept. Same rule as the bus sheet.
    func destination(forTripId tripId: String) -> String {
        if let cached = destinationCache[tripId] { return cached }
        guard let trip = tripLookup[tripId] else { return "" }
        let entries = stopTimesData[tripId] ?? []
        let name = BusInfoViewModel.heading(
            headsign: trip.trip_headsign,
            firstStop: entries.first.flatMap { stopNames[$0.s] },
            lastStop: entries.last.flatMap { stopNames[$0.s] },
            fallback: trip.trip_headsign.isEmpty ? "" : trip.trip_headsign
        )
        destinationCache[tripId] = name
        return name
    }

    /// True when this visit is where the trip ends. A rider can't board there,
    /// and the same bus usually shows again as the next trip leaving that
    /// stop, so the stop sheet would list one bus twice ("Towards Campus" and
    /// "Leaving Campus"). For a loop, the first visit stays.
    func isTripEnd(tripId: String, stopId: Int, arrivalTime: String) -> Bool {
        guard let entries = stopTimesData[tripId], entries.count > 1,
              let last = entries.last else { return false }
        return last.s == stopId && last.a == arrivalTime
    }

    /// Prepare the large reverse indexes away from the main actor.
    nonisolated static func prepare(
        stopTimesData: StopTimesData,
        trips: [Trip]
    ) -> StopTimesPreparedData {
        let tripRouteLookup = Dictionary(uniqueKeysWithValues: trips.map { ($0.trip_id, $0.route_id) })
        var routeToStops: [String: Set<Int>] = [:]
        var routeIdsByStop: [Int: Set<String>] = [:]
        var scheduledTimesByStop: [Int: [ScheduledStopTime]] = [:]

        for (tripId, stopTimes) in stopTimesData {
            guard let routeId = tripRouteLookup[tripId] else { continue }
            for stopTime in stopTimes {
                routeToStops[routeId, default: []].insert(stopTime.s)
                routeIdsByStop[stopTime.s, default: []].insert(routeId)
                scheduledTimesByStop[stopTime.s, default: []].append(
                    ScheduledStopTime(tripId: tripId, arrivalTime: stopTime.a)
                )
            }
        }

        return StopTimesPreparedData(
            routeToStops: routeToStops,
            routeIdsByStop: routeIdsByStop,
            scheduledTimesByStop: scheduledTimesByStop
        )
    }
    
    /// Get upcoming arrivals for a specific stop with real-time ETAs
    /// Returns up to maxArrivals sorted by arrival time
    func getUpcomingArrivals(
        for stopId: Int,
        maxArrivals: Int = 5,
        tripUpdates: [String: TripUpdate]? = nil,
        now: Date = Date()
    ) async -> [Arrival] {
        let usesLiveClock = abs(now.timeIntervalSinceNow) < 1
        // Check cache first
        if usesLiveClock,
           let cached = arrivalsCache[stopId],
           Date().timeIntervalSince(cached.timestamp) < cacheTimeout {
            return Array(cached.arrivals.prefix(maxArrivals))
        }
        
        let finalTripUpdates = tripUpdates ?? latestTripUpdates ?? [:]
        var arrivalsByInstance = scheduledArrivals(for: stopId, now: now)
        let allowedServiceDates = currentServiceDateKeys(at: now)

        // Realtime augments the schedule: it replaces a scheduled prediction,
        // removes canceled/skipped service, or adds an active trip that is not
        // part of today's regular schedule.
        for (tripId, tripUpdate) in finalTripUpdates {
            if tripUpdate.isCanceled {
                if let key = matchingInstanceKey(
                    tripId: tripId,
                    serviceDate: tripUpdate.serviceDate,
                    realtimeArrival: nil,
                    arrivals: arrivalsByInstance
                ) {
                    arrivalsByInstance.removeValue(forKey: key)
                }
                continue
            }

            guard let stopUpdate = tripUpdate.stopTimeUpdates.first(where: { $0.stopId == stopId }) else {
                continue
            }
            if stopUpdate.isSkipped {
                if let key = matchingInstanceKey(
                    tripId: tripId,
                    serviceDate: tripUpdate.serviceDate,
                    realtimeArrival: stopUpdate.arrivalTime,
                    arrivals: arrivalsByInstance
                ) {
                    arrivalsByInstance.removeValue(forKey: key)
                }
                continue
            }
            guard let realtimeArrival = stopUpdate.arrivalTime,
                  realtimeArrival.timeIntervalSince(now) >= -300,
                  let trip = tripLookup[tripId],
                  let route = routeLookup[trip.route_id],
                  let scheduledEntry = stopTimesData[tripId]?.first(where: { $0.s == stopId }),
                  !isTripEnd(tripId: tripId, stopId: stopId, arrivalTime: scheduledEntry.a) else {
                continue
            }

            let matchedKey = matchingInstanceKey(
                tripId: tripId,
                serviceDate: tripUpdate.serviceDate,
                realtimeArrival: realtimeArrival,
                arrivals: arrivalsByInstance
            )
            guard matchedKey != nil || realtimeBelongsToCurrentServiceDay(
                tripUpdate,
                arrival: realtimeArrival,
                allowedServiceDates: allowedServiceDates,
                now: now
            ) else { continue }

            let instanceKey = matchedKey
                ?? "\(tripId)-\(tripUpdate.serviceDate ?? Self.dateKey(for: realtimeArrival))"
            let scheduledArrival = arrivalsByInstance[instanceKey]?.scheduledArrivalTime
                ?? scheduledDate(
                    for: scheduledEntry.a,
                    serviceDateKey: tripUpdate.serviceDate,
                    fallback: realtimeArrival
                )
            arrivalsByInstance[instanceKey] = Arrival(
                id: "\(instanceKey)-\(stopId)",
                stopId: stopId,
                tripId: tripId,
                routeId: route.route_id,
                routeShortName: route.route_short_name,
                routeColor: route.route_color,
                routeLongName: route.route_long_name,
                tripHeadsign: destination(forTripId: tripId),
                arrivalTime: realtimeArrival,
                scheduledArrivalTime: scheduledArrival,
                scheduledTime: scheduledEntry.a,
                serviceDateKey: tripUpdate.serviceDate ?? Self.dateKey(for: scheduledArrival),
                isRealtime: true,
                vehicleId: tripUpdate.vehicleId
            )
        }

        let arrivals = mergingDetourTwins(
            arrivalsByInstance.values
                .filter { $0.arrivalTime.timeIntervalSince(now) >= -300 }
                .sorted { $0.arrivalTime < $1.arrivalTime }
        )
        if usesLiveClock {
            arrivalsCache[stopId] = (arrivals, Date())
        }
        return Array(arrivals.prefix(maxArrivals))
    }

    private func matchingInstanceKey(
        tripId: String,
        serviceDate: String?,
        realtimeArrival: Date?,
        arrivals: [String: Arrival]
    ) -> String? {
        if let serviceDate {
            let exactKey = "\(tripId)-\(serviceDate)"
            if arrivals[exactKey] != nil { return exactKey }
        }
        let candidates = arrivals.filter { $0.value.tripId == tripId }
        guard !candidates.isEmpty else { return nil }
        if let realtimeArrival {
            return candidates.min {
                abs($0.value.arrivalTime.timeIntervalSince(realtimeArrival))
                    < abs($1.value.arrivalTime.timeIntervalSince(realtimeArrival))
            }?.key
        }
        return candidates.min { $0.value.arrivalTime < $1.value.arrivalTime }?.key
    }

    private func scheduledArrivals(for stopId: Int, now: Date) -> [String: Arrival] {
        guard let candidates = scheduledTimesByStop[stopId], !candidates.isEmpty else { return [:] }

        var result: [String: Arrival] = [:]
        let calendar = Self.transitCalendar
        let today = calendar.startOfDay(for: now)
        // A service day can legally extend after midnight with GTFS times above
        // 24:00. Include only that spillover from yesterday plus today's full
        // service; never mix tomorrow's regular schedule into this list.
        for dayOffset in -1...0 {
            guard let serviceDate = calendar.date(byAdding: .day, value: dayOffset, to: today) else { continue }
            let activeServices = activeServiceIds(on: serviceDate)
            guard !activeServices.isEmpty else { continue }
            let serviceDateKey = Self.dateKey(for: serviceDate)

            for candidate in candidates {
                if dayOffset == -1, !Self.isAfterMidnightGTFSTime(candidate.arrivalTime) {
                    continue
                }
                guard let trip = tripLookup[candidate.tripId],
                      activeServices.contains(trip.service_id),
                      let route = routeLookup[trip.route_id],
                      !isTripEnd(tripId: candidate.tripId, stopId: stopId, arrivalTime: candidate.arrivalTime),
                      let arrivalDate = Self.parseGTFSTime(candidate.arrivalTime, serviceDate: serviceDate),
                      arrivalDate.timeIntervalSince(now) >= -300 else {
                    continue
                }

                let instanceKey = "\(candidate.tripId)-\(serviceDateKey)"
                if let existing = result[instanceKey], arrivalDate >= existing.arrivalTime {
                    continue
                } else {
                    result[instanceKey] = Arrival(
                        id: "\(instanceKey)-\(stopId)",
                        stopId: stopId,
                        tripId: candidate.tripId,
                        routeId: route.route_id,
                        routeShortName: route.route_short_name,
                        routeColor: route.route_color,
                        routeLongName: route.route_long_name,
                        tripHeadsign: destination(forTripId: candidate.tripId),
                        arrivalTime: arrivalDate,
                        scheduledArrivalTime: arrivalDate,
                        scheduledTime: candidate.arrivalTime,
                        serviceDateKey: serviceDateKey,
                        isRealtime: false,
                        vehicleId: nil
                    )
                }
            }
        }
        return result
    }

    /// The complete published schedule at a stop for today's GTFS service day.
    /// Calendar exceptions are already applied, so holidays automatically use
    /// the correct service without hard-coded weekday/weekend assumptions.
    func getTodaySchedule(for stopId: Int, now: Date = Date()) -> [StopScheduleRoute] {
        guard let candidates = scheduledTimesByStop[stopId], !candidates.isEmpty else { return [] }
        let serviceDate = Self.transitCalendar.startOfDay(for: now)
        let serviceDateKey = Self.dateKey(for: serviceDate)
        let activeServices = activeServiceIds(on: serviceDate)
        var grouped: [String: [String: [StopScheduleTime]]] = [:]

        for candidate in candidates {
            guard let trip = tripLookup[candidate.tripId],
                  activeServices.contains(trip.service_id),
                  let route = routeLookup[trip.route_id],
                  !isTripEnd(tripId: candidate.tripId, stopId: stopId, arrivalTime: candidate.arrivalTime),
                  let date = Self.parseGTFSTime(candidate.arrivalTime, serviceDate: serviceDate) else {
                continue
            }
            let tripDestination = destination(forTripId: candidate.tripId)
            let destination = tripDestination.isEmpty ? route.route_long_name : tripDestination
            grouped[route.route_id, default: [:]][destination, default: []].append(
                StopScheduleTime(
                    id: "\(candidate.tripId)-\(serviceDateKey)-\(stopId)",
                    tripId: candidate.tripId,
                    date: date,
                    rawTime: candidate.arrivalTime,
                    isNextCalendarDay: Self.isAfterMidnightGTFSTime(candidate.arrivalTime)
                )
            )
        }

        let schedule: [StopScheduleRoute] = grouped.compactMap { routeId, destinations in
            guard let route = routeLookup[routeId] else { return nil }
            return StopScheduleRoute(
                id: routeId,
                shortName: route.route_short_name,
                longName: route.route_long_name,
                colorHex: route.route_color,
                destinations: destinations.map { name, times in
                    StopScheduleDestination(
                        id: "\(routeId)-\(name)",
                        name: name,
                        times: times.sorted { $0.date < $1.date }
                    )
                }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            )
        }.sorted { $0.shortName.localizedStandardCompare($1.shortName) == .orderedAscending }
        return foldingDetourTwins(schedule)
    }

    private func activeServiceIds(on serviceDate: Date) -> Set<String> {
        let dateKey = Self.dateKey(for: serviceDate)
        let exceptions = serviceExceptionsByDate[dateKey] ?? [:]
        var active = Set<String>()

        for (serviceId, calendarEntry) in serviceCalendarsById {
            guard calendarEntry.start_date <= dateKey, dateKey <= calendarEntry.end_date else { continue }
            if isRegularlyActive(calendarEntry, on: serviceDate) {
                active.insert(serviceId)
            }
        }
        for (serviceId, exceptionType) in exceptions {
            if exceptionType == 1 {
                active.insert(serviceId)
            } else if exceptionType == 2 {
                active.remove(serviceId)
            }
        }
        return active
    }

    private func isRegularlyActive(_ service: GTFSServiceCalendar, on date: Date) -> Bool {
        switch Self.transitCalendar.component(.weekday, from: date) {
        case 1: service.sunday
        case 2: service.monday
        case 3: service.tuesday
        case 4: service.wednesday
        case 5: service.thursday
        case 6: service.friday
        case 7: service.saturday
        default: false
        }
    }

    /// Get all stops that serve the given routes
    /// Optimized to use pre-built routeToStops lookup instead of iterating through all stopTimesData
    /// When the first trip of any of these routes starts, after `now`.
    ///
    /// Uses the service calendar with its exceptions, so a break (for example
    /// IU's winter break) gives the real return date, not the next weekday.
    /// Looks ahead up to `maxDays` service days; returns `nil` past that.
    func nextServiceStart(forRoutes routeIds: Set<String>, after now: Date = Date(), maxDays: Int = 60) -> Date? {
        guard !routeIds.isEmpty else { return nil }
        let routeTrips = trips.filter { routeIds.contains($0.route_id) }
        guard !routeTrips.isEmpty else { return nil }

        let calendar = Self.transitCalendar
        let today = calendar.startOfDay(for: now)
        for dayOffset in 0..<maxDays {
            guard let serviceDate = calendar.date(byAdding: .day, value: dayOffset, to: today) else { continue }
            let activeServices = activeServiceIds(on: serviceDate)
            guard !activeServices.isEmpty else { continue }

            var earliest: Date?
            for trip in routeTrips where activeServices.contains(trip.service_id) {
                guard let firstTime = stopTimesData[trip.trip_id]?.first?.a,
                      let start = Self.parseGTFSTime(firstTime, serviceDate: serviceDate),
                      start > now else { continue }
                if earliest.map({ start < $0 }) ?? true { earliest = start }
            }
            if let earliest { return earliest }
        }
        return nil
    }

    func getStopsForRoutes(_ routeIds: Set<String>) -> Set<Int> {
        var stopsForRoutes = Set<Int>()
        
        // Use pre-built lookup for O(1) access per route
        for routeId in routeIds {
            if let stopsForRoute = routeToStops[routeId] {
                stopsForRoutes.formUnion(stopsForRoute)
            }
        }
        
        return stopsForRoutes
    }
    
    /// Get all routes that serve a specific stop
    /// Optimized to use tripLookup dictionary instead of filtering all trips,
    /// and memoized since the underlying route/stop mapping is fixed after init.
    func getRoutesForStop(_ stopId: Int) -> [Route] {
        if let cached = routesForStopCache[stopId] {
            return cached
        }
        let result = routeIdsByStop[stopId, default: []]
            .compactMap { routeLookup[$0] }
            .sorted { $0.route_short_name < $1.route_short_name }
        routesForStopCache[stopId] = result
        return result
    }
    
    /// Get stop sequence for a trip (stopId and arrivalTime pairs).
    func getStopSequence(for tripId: String) -> [(stopId: Int, arrivalTime: String)] {
        guard let stopTimes = stopTimesData[tripId] else {
            return []
        }
        
        return stopTimes.map { (stopId: $0.s, arrivalTime: $0.a) }
    }

    func getTripStopSchedule(
        for tripId: String,
        serviceDateKey: String? = nil,
        now: Date = Date()
    ) -> [TripStopSchedule] {
        guard let entries = stopTimesData[tripId], let trip = tripLookup[tripId] else { return [] }
        let serviceDate = serviceDateKey.flatMap(Self.parseServiceDate)
            ?? preferredServiceDate(for: trip, entries: entries, now: now)
        return entries.enumerated().compactMap { index, entry in
            guard let date = Self.parseGTFSTime(entry.a, serviceDate: serviceDate) else { return nil }
            return TripStopSchedule(
                stopId: entry.s,
                sequence: entry.q ?? index + 1,
                rawArrivalTime: entry.a,
                scheduledArrival: date
            )
        }
    }
    
    private static func dateKey(for date: Date) -> String {
        let components = transitCalendar.dateComponents([.year, .month, .day], from: date)
        guard let year = components.year, let month = components.month, let day = components.day else {
            return ""
        }
        return String(format: "%04d%02d%02d", year, month, day)
    }

    private func currentServiceDateKeys(at now: Date) -> Set<String> {
        let today = Self.transitCalendar.startOfDay(for: now)
        let yesterday = Self.transitCalendar.date(byAdding: .day, value: -1, to: today) ?? today
        return [Self.dateKey(for: today), Self.dateKey(for: yesterday)]
    }

    private func realtimeBelongsToCurrentServiceDay(
        _ update: TripUpdate,
        arrival: Date,
        allowedServiceDates: Set<String>,
        now: Date
    ) -> Bool {
        if let serviceDate = update.serviceDate {
            return allowedServiceDates.contains(serviceDate)
        }
        let today = Self.transitCalendar.startOfDay(for: now)
        let endOfTodayService = Self.transitCalendar.date(byAdding: .hour, value: 30, to: today)
            ?? today.addingTimeInterval(108_000)
        return arrival < endOfTodayService
    }

    private func scheduledDate(for rawTime: String, serviceDateKey: String?, fallback: Date) -> Date {
        if let serviceDateKey,
           let serviceDate = Self.parseServiceDate(serviceDateKey),
           let parsed = Self.parseGTFSTime(rawTime, serviceDate: serviceDate) {
            return parsed
        }
        let serviceDate = Self.transitCalendar.startOfDay(for: fallback)
        return Self.parseGTFSTime(rawTime, serviceDate: serviceDate) ?? fallback
    }

    private func preferredServiceDate(for trip: Trip, entries: [StopTimeEntry], now: Date) -> Date {
        let today = Self.transitCalendar.startOfDay(for: now)
        let yesterday = Self.transitCalendar.date(byAdding: .day, value: -1, to: today) ?? today
        if entries.contains(where: { Self.isAfterMidnightGTFSTime($0.a) }),
           activeServiceIds(on: yesterday).contains(trip.service_id),
           Self.transitCalendar.component(.hour, from: now) < 6 {
            return yesterday
        }
        return today
    }

    private static func parseServiceDate(_ key: String) -> Date? {
        guard key.count == 8,
              let year = Int(key.prefix(4)),
              let month = Int(key.dropFirst(4).prefix(2)),
              let day = Int(key.suffix(2)) else { return nil }
        return transitCalendar.date(from: DateComponents(year: year, month: month, day: day))
    }

    private static func isAfterMidnightGTFSTime(_ value: String) -> Bool {
        guard let hour = Int(value.split(separator: ":").first ?? "") else { return false }
        return hour >= 24
    }

    /// Parse GTFS time relative to its service date, including hours above 24.
    private static func parseGTFSTime(_ timeString: String, serviceDate: Date) -> Date? {
        let components = timeString.split(separator: ":")
        guard components.count == 3,
              let hours = Int(components[0]),
              let minutes = Int(components[1]),
              let seconds = Int(components[2]) else {
            return nil
        }

        var dateComponents = transitCalendar.dateComponents([.year, .month, .day], from: serviceDate)
        dateComponents.hour = hours % 24
        dateComponents.minute = minutes
        dateComponents.second = seconds
        guard let base = transitCalendar.date(from: dateComponents) else { return nil }
        return transitCalendar.date(byAdding: .day, value: hours / 24, to: base)
    }
    
    /// Clear arrivals cache (useful when trip updates are refreshed)
    func clearArrivalsCache() {
        arrivalsCache.removeAll()
    }

    /// Publish a new realtime generation and invalidate derived stop results only
    /// when the feed itself changed, not on every polling tick.
    /// An empty dictionary is valid: it means every prediction has expired,
    /// so stop sheets fall back to the schedule.
    func updateTripUpdates(_ updates: [String: TripUpdate]) {
        let generation = updates.values.map(\.timestamp).max()
        let tripIds = Set(updates.keys)
        guard generation != latestTripUpdateGeneration || tripIds != latestTripUpdateIds else { return }
        latestTripUpdates = updates
        latestTripUpdateGeneration = generation
        latestTripUpdateIds = tripIds
        clearArrivalsCache()
    }

}
