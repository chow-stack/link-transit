import CoreLocation
import Foundation

/// Builds presentation-ready vehicle progress from GTFS-RT first, using
/// geometry only when the feed does not identify a current stop.
@MainActor
struct BusInfoViewModel {
    private let stopTimesService: StopTimesService
    private let tripLookup: [String: Trip]
    private let stopLookup: [Int: Stop]
    private let tripUpdates: [String: TripUpdate]

    init(
        stopTimesService: StopTimesService,
        tripLookup: [String: Trip],
        stopLookup: [Int: Stop],
        firstTripByRouteId: [String: Trip],
        tripUpdates: [String: TripUpdate]? = nil
    ) {
        self.stopTimesService = stopTimesService
        self.tripLookup = tripLookup
        self.stopLookup = stopLookup
        self.tripUpdates = tripUpdates ?? [:]
        _ = firstTripByRouteId // Kept for source compatibility with MapViewModel.
    }

    func getBusInfo(for bus: EnrichedVehicle, now: Date = Date()) async -> BusInfo? {
        let vehicle = bus.vehicle
        guard !vehicle.tripId.isEmpty,
              let trip = tripLookup[vehicle.tripId] else {
            return unavailableInfo(for: bus)
        }

        let update = tripUpdates[vehicle.tripId]
        let sequence = stopTimesService.getTripStopSchedule(
            for: vehicle.tripId,
            serviceDateKey: update?.serviceDate ?? vehicle.serviceDateKey,
            now: now
        )
        guard !sequence.isEmpty else { return unavailableInfo(for: bus) }

        let progress = resolveProgress(
            vehicle: vehicle,
            sequence: sequence,
            tripUpdate: update,
            now: now
        )
        guard sequence.indices.contains(progress.index) else { return unavailableInfo(for: bus) }

        let stopInfos = sequence.enumerated().compactMap { index, entry -> BusInfo.StopInfo? in
            guard index >= progress.index, let stop = stopLookup[entry.stopId] else { return nil }
            // A loop visits its first stop again at the end. Match each visit
            // to the live time nearest its own scheduled time, so the last
            // stop does not show the time the trip started.
            let realtime = update?.stopTimeUpdates
                .filter { $0.stopId == entry.stopId && !$0.isSkipped }
                .compactMap(\.arrivalTime)
                .min { abs($0.timeIntervalSince(entry.scheduledArrival)) < abs($1.timeIntervalSince(entry.scheduledArrival)) }
            return BusInfo.StopInfo(
                name: stop.name,
                sequence: entry.sequence,
                scheduledArrival: entry.scheduledArrival,
                predictedArrival: realtime
            )
        }

        let ordered = Self.droppingBackwardPredictions(stopInfos)
        guard let current = ordered.first else { return unavailableInfo(for: bus) }
        let delayMinutes = current.predictedArrival.map {
            Int(($0.timeIntervalSince(current.scheduledArrival) / 60).rounded())
        }

        return BusInfo(
            vehicleId: vehicle.id,
            // Same name the stop sheet shows for this trip; "" for a loop.
            destination: stopTimesService.destination(forTripId: trip.trip_id),
            currentStop: current,
            atStop: progress.atStop,
            delayMinutes: delayMinutes,
            upcomingStops: Array(ordered.dropFirst()),
            remainingStopCount: ordered.count,
            totalStopCount: sequence.count,
            lastUpdated: vehicle.lastUpdated,
            isRealtimeProgress: progress.isRealtime
        )
    }

    private func resolveProgress(
        vehicle: Vehicle,
        sequence: [TripStopSchedule],
        tripUpdate: TripUpdate?,
        now: Date
    ) -> (index: Int, atStop: Bool, isRealtime: Bool) {
        if let feedSequence = vehicle.currentStopSequence,
           let index = sequence.firstIndex(where: { $0.sequence == feedSequence }) {
            return (index, vehicle.currentStatus == .stoppedAt, true)
        }

        if let currentStopId = vehicle.currentStopId,
           let index = sequence.firstIndex(where: { $0.stopId == currentStopId }) {
            return (index, vehicle.currentStatus == .stoppedAt, true)
        }

        if let nextUpdate = tripUpdate?.stopTimeUpdates.first(where: {
            !$0.isSkipped && ($0.arrivalTime ?? .distantPast) >= now.addingTimeInterval(-300)
        }), let index = sequence.firstIndex(where: { $0.stopId == nextUpdate.stopId }) {
            return (index, false, true)
        }

        return geometryFallback(vehicle: vehicle, sequence: sequence)
    }

    private func geometryFallback(
        vehicle: Vehicle,
        sequence: [TripStopSchedule]
    ) -> (index: Int, atStop: Bool, isRealtime: Bool) {
        let vehicleLocation = CLLocation(latitude: vehicle.latitude, longitude: vehicle.longitude)
        let nearest = sequence.enumerated().compactMap { index, entry -> (Int, CLLocationDistance)? in
            guard let stop = stopLookup[entry.stopId] else { return nil }
            let location = CLLocation(latitude: stop.lat, longitude: stop.lon)
            return (index, vehicleLocation.distance(from: location))
        }.min { $0.1 < $1.1 }
        guard let nearest else { return (0, false, false) }
        return (nearest.0, nearest.1 <= 30, false)
    }

    /// A bus cannot reach a stop before the stop ahead of it. A live time
    /// that goes back in the trip (for example the start time of a loop,
    /// matched to the loop's last stop) is wrong, so it is dropped. A
    /// dropped time then takes the delay of the stop before it, as the
    /// GTFS-Realtime spec does for stops with no update.
    static func droppingBackwardPredictions(_ stops: [BusInfo.StopInfo]) -> [BusInfo.StopInfo] {
        var previous: Date?
        var lastDelay: TimeInterval?
        return stops.map { stop in
            var predicted = stop.predictedArrival
            if let value = predicted, let previous, value < previous.addingTimeInterval(-60) {
                predicted = lastDelay.map { stop.scheduledArrival.addingTimeInterval($0) }
            }
            if let predicted { lastDelay = predicted.timeIntervalSince(stop.scheduledArrival) }
            let result = BusInfo.StopInfo(
                name: stop.name,
                sequence: stop.sequence,
                scheduledArrival: stop.scheduledArrival,
                predictedArrival: predicted
            )
            previous = max(previous ?? result.effectiveArrival, result.effectiveArrival)
            return result
        }
    }

    /// Where the bus is going, in words a rider can act on.
    ///
    /// Both feeds use headsigns that say nothing about the place: every BT
    /// trip is "Inbound" or "Outbound", every IU trip "Outbound". Then the
    /// last stop names the place ("To Transit Center"). IU routes are loops
    /// that end where they start ("Loop to Fisher Court"). A real headsign
    /// ("Towards Campus") is kept.
    static func heading(headsign: String, firstStop: String?, lastStop: String?, fallback: String) -> String {
        let generic: Set<String> = ["", "inbound", "outbound"]
        let trimmed = headsign.trimmingCharacters(in: .whitespaces)
        if !generic.contains(trimmed.lowercased()) {
            let directional = ["to ", "towards ", "toward ", "leaving "]
            return directional.contains { trimmed.lowercased().hasPrefix($0) } ? trimmed : "To \(trimmed)"
        }
        guard let lastStop, !lastStop.isEmpty else { return fallback }
        // A loop has no destination: it comes back where it started. Return
        // "" so screens name the bus and route instead ("Bus 679", "W Route").
        return lastStop == firstStop ? "" : "To \(lastStop)"
    }

    private func unavailableInfo(for bus: EnrichedVehicle) -> BusInfo {
        BusInfo(
            vehicleId: bus.vehicle.id,
            destination: bus.routeLongName,
            currentStop: nil,
            atStop: false,
            delayMinutes: nil,
            upcomingStops: [],
            remainingStopCount: 0,
            totalStopCount: 0,
            lastUpdated: bus.vehicle.lastUpdated,
            isRealtimeProgress: false
        )
    }
}
