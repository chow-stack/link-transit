import Foundation

/// Represents a bus arrival at a stop
struct Arrival: Identifiable, Hashable {
    let id: String
    let stopId: Int
    let tripId: String
    let routeId: String
    let routeShortName: String
    let routeColor: String?
    /// "W Route". Names a loop trip, which has no destination.
    let routeLongName: String
    /// Where the trip goes ("To Transit Center"). Empty for a loop.
    let tripHeadsign: String
    let arrivalTime: Date // Real-time predicted arrival or scheduled arrival
    let scheduledArrivalTime: Date
    let scheduledTime: String // "HH:mm:ss" format from GTFS
    let serviceDateKey: String
    let isRealtime: Bool // Whether this is a real-time prediction
    let vehicleId: String? // Individual bus/vehicle ID if available

    init(
        id: String,
        stopId: Int,
        tripId: String,
        routeId: String,
        routeShortName: String,
        routeColor: String?,
        routeLongName: String = "",
        tripHeadsign: String = "",
        arrivalTime: Date,
        scheduledArrivalTime: Date? = nil,
        scheduledTime: String,
        serviceDateKey: String = "",
        isRealtime: Bool,
        vehicleId: String?
    ) {
        self.id = id
        self.stopId = stopId
        self.tripId = tripId
        self.routeId = routeId
        self.routeShortName = routeShortName
        self.routeColor = routeColor
        self.routeLongName = routeLongName
        self.tripHeadsign = tripHeadsign
        self.arrivalTime = arrivalTime
        self.scheduledArrivalTime = scheduledArrivalTime ?? arrivalTime
        self.scheduledTime = scheduledTime
        self.serviceDateKey = serviceDateKey
        self.isRealtime = isRealtime
        self.vehicleId = vehicleId
    }

    /// A loop trip comes back where it started, so it has no destination.
    var isLoop: Bool { tripHeadsign.isEmpty }

    /// "Bus 679", when the feed names the vehicle.
    var busLabel: String? {
        guard let vehicleId, !vehicleId.isEmpty else { return nil }
        return "Bus \(TransitAgency.displayID(vehicleId))"
    }

    /// "W Route", or "Route W" when the data has no long name.
    var routeTitle: String {
        routeLongName.isEmpty ? "Route \(routeShortName)" : routeLongName
    }

    /// The row title: where the bus goes. A loop has no destination, so it
    /// names the bus ("Bus 679"), or the route when no bus is known yet.
    var destinationDisplayName: String {
        if !isLoop { return tripHeadsign }
        return busLabel ?? routeTitle
    }

    /// The same row as a sentence for VoiceOver: "to Transit Center" or
    /// "W Route loop".
    var spokenDirection: String {
        isLoop ? "\(routeTitle) loop" : tripHeadsign
    }

    /// The same arrival, shown as another route. Used to fold a detour copy
    /// of a route into the regular route (see `StopTimesService`).
    func relabeled(as route: Route) -> Arrival {
        Arrival(
            id: id, stopId: stopId, tripId: tripId,
            routeId: route.route_id, routeShortName: route.route_short_name,
            routeColor: route.route_color, routeLongName: route.route_long_name,
            tripHeadsign: tripHeadsign, arrivalTime: arrivalTime,
            scheduledArrivalTime: scheduledArrivalTime, scheduledTime: scheduledTime,
            serviceDateKey: serviceDateKey, isRealtime: isRealtime, vehicleId: vehicleId
        )
    }
}
