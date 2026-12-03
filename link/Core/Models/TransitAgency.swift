import Foundation

/// Maps one agency's raw GTFS IDs into the app's shared ID space.
///
/// Several agencies share the bundled data, and their raw IDs can collide
/// (Bloomington Transit and IU Campus Bus both have a route "7"). Every agency
/// except Bloomington Transit gets a namespace:
///
/// - Route, trip, shape and service IDs get a text prefix, such as `iu:7`.
/// - Stop IDs stay `Int` (saved reminders store them), so they get an offset.
///   Each agency owns a block of ``stopIDBlockSize`` IDs.
///
/// `Scripts/update_gtfs.py` applies the same rules to the static data
/// (`Agency` there). Realtime parsers must use this type, or the `trip_id`
/// join from a realtime feed to the static data fails. Keep the two in step.
struct AgencyIDMapper: Sendable, Hashable {
    static let stopIDBlockSize = 10_000_000

    /// Prefix for route, trip, shape and service IDs. Empty keeps the raw ID.
    let idPrefix: String
    /// Added to every raw stop ID. A multiple of ``stopIDBlockSize``.
    let stopIDOffset: Int

    /// Maps a raw route, trip, shape or service ID.
    func stringID(_ raw: String) -> String {
        idPrefix + raw
    }

    /// Maps a raw stop ID. Returns `nil` when the ID does not fit the
    /// agency's block, because it would collide with another agency's stops.
    func stopID(_ raw: Int) -> Int? {
        guard raw >= 0, raw < Self.stopIDBlockSize else { return nil }
        return stopIDOffset + raw
    }

    /// Maps a raw stop ID as it appears in a feed (a decimal string).
    func stopID(_ raw: String) -> Int? {
        Int(raw.trimmingCharacters(in: .whitespaces)).flatMap(stopID(_:))
    }

    /// True when a mapped stop ID belongs to this agency.
    func owns(stopID: Int) -> Bool {
        stopID >= stopIDOffset && stopID < stopIDOffset + Self.stopIDBlockSize
    }
}

/// A transit agency whose feeds Link reads.
struct TransitAgency: Identifiable, Hashable, Sendable {
    /// Matches `agency_id` in `routes.json`, for example "bt" or "iu".
    let id: String
    let displayName: String
    let shortName: String
    let vehiclePositionsURL: URL
    let tripUpdatesURL: URL
    let alertsURL: URL
    let idMapper: AgencyIDMapper

    /// True when a mapped route, trip, shape or service ID belongs to this
    /// agency. The agency without a prefix owns every ID that no other
    /// agency's prefix claims.
    func owns(stringID: String) -> Bool {
        if !idMapper.idPrefix.isEmpty {
            return stringID.hasPrefix(idMapper.idPrefix)
        }
        return !Self.all.contains { other in
            !other.idMapper.idPrefix.isEmpty && stringID.hasPrefix(other.idMapper.idPrefix)
        }
    }
}

extension TransitAgency {
    /// Bloomington Transit keeps raw IDs, so favorites, filters and reminders
    /// saved by earlier app versions still match.
    static let bloomingtonTransit = TransitAgency(
        id: "bt",
        displayName: "Bloomington Transit",
        shortName: "BT",
        vehiclePositionsURL: feedURL("bloomingtontransit.etaspot.net/position_updates.pb"),
        tripUpdatesURL: feedURL("bloomingtontransit.etaspot.net/trip_updates.pb"),
        alertsURL: feedURL("bloomingtontransit.etaspot.net/alerts.pb"),
        idMapper: AgencyIDMapper(idPrefix: "", stopIDOffset: 0)
    )

    static let iuCampusBus = TransitAgency(
        id: "iu",
        displayName: "IU Campus Bus",
        shortName: "IU",
        vehiclePositionsURL: feedURL("iucbs.etaspot.net/position_updates.pb"),
        tripUpdatesURL: feedURL("iucbs.etaspot.net/trip_updates.pb"),
        alertsURL: feedURL("iucbs.etaspot.net/alerts.pb"),
        idMapper: AgencyIDMapper(idPrefix: "iu:", stopIDOffset: 10_000_000)
    )

    /// Every agency, in display order. To add an agency, add an entry here and
    /// in `AGENCIES` in `Scripts/update_gtfs.py`.
    static let all: [TransitAgency] = [bloomingtonTransit, iuCampusBus]

    static func agency(id: String) -> TransitAgency? {
        all.first { $0.id == id }
    }

    /// The agency that owns a mapped stop ID.
    static func agency(forStopID stopID: Int) -> TransitAgency? {
        all.first { $0.idMapper.owns(stopID: stopID) }
    }

    /// A mapped ID as riders know it, without the agency prefix.
    /// For example, bus `iu:1234` shows as "1234".
    static func displayID(_ id: String) -> String {
        for agency in all where !agency.idMapper.idPrefix.isEmpty && id.hasPrefix(agency.idMapper.idPrefix) {
            return String(id.dropFirst(agency.idMapper.idPrefix.count))
        }
        return id
    }

    /// The agency that owns a mapped route or trip ID.
    static func agency(forStringID id: String) -> TransitAgency? {
        all.first { $0.owns(stringID: id) }
    }

    private static func feedURL(_ path: String) -> URL {
        // A fixed, valid literal: failing here is a programmer error.
        URL(string: "https://s3.amazonaws.com/etatransit.gtfs/" + path)!
    }
}
