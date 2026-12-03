import Foundation

/// How current a live vehicle report is.
enum VehicleFreshness: Sendable, Equatable {
    /// The position is recent.
    case live
    /// The bus missed at least one report. It stays on the map, dimmed.
    case delayed
}

/// Age limits for realtime data.
///
/// The public feeds publish about every 30 seconds, and a vehicle position is
/// normally 40–60 seconds old when it reaches the app. These limits leave room
/// for one missed publish before a bus is dimmed, and remove a bus that has
/// been silent for three minutes so riders never wait for a "ghost bus".
enum RealtimeFreshnessPolicy {
    /// Older than this, a bus is shown dimmed.
    static let vehicleDelayedAge: TimeInterval = 90
    /// Older than this, a bus is removed from the map, counts and ETAs.
    static let vehicleLostAge: TimeInterval = 180
    /// Older than this, a trip prediction is ignored and the schedule is used.
    static let predictionMaxAge: TimeInterval = 180
    /// Older than this, the whole feed is treated as paused.
    static let feedStaleAge: TimeInterval = 180

    /// Returns `nil` when the vehicle is too old to show.
    static func freshness(vehicleTimestamp: Date, serverNow: Date) -> VehicleFreshness? {
        let age = serverNow.timeIntervalSince(vehicleTimestamp)
        if age > vehicleLostAge { return nil }
        return age > vehicleDelayedAge ? .delayed : .live
    }

    static func isPredictionFresh(timestamp: Date, serverNow: Date) -> Bool {
        serverNow.timeIntervalSince(timestamp) <= predictionMaxAge
    }

    static func isFeedStale(feedTimestamp: Date, serverNow: Date) -> Bool {
        serverNow.timeIntervalSince(feedTimestamp) > feedStaleAge
    }
}

/// The feed server's clock, sampled when a response arrived.
///
/// Data ages are measured against the server's clock (the HTTP `Date` header),
/// not the phone's clock, so a phone set to the wrong time cannot hide every
/// bus or keep old ones. A monotonic instant lets the sample move forward
/// later, for example while requests are failing.
struct ServerClockSample: Sendable {
    let serverDate: Date
    let receivedAt: ContinuousClock.Instant

    init(serverDate: Date, receivedAt: ContinuousClock.Instant = .now) {
        self.serverDate = serverDate
        self.receivedAt = receivedAt
    }

    /// Builds a sample from an HTTP response. Falls back to the phone clock
    /// when the server sends no usable `Date` header.
    init(response: HTTPURLResponse, receivedAt: ContinuousClock.Instant = .now) {
        let headerDate = response.value(forHTTPHeaderField: "Date").flatMap(HTTPDateParser.date(from:))
        self.init(serverDate: headerDate ?? Date(), receivedAt: receivedAt)
    }

    /// The server's estimated current time.
    func now(at instant: ContinuousClock.Instant = .now) -> Date {
        serverDate.addingTimeInterval(receivedAt.duration(to: instant).timeInterval)
    }
}

/// Parses RFC 9110 IMF-fixdate values such as `Wed, 02 Dec 2026 16:56:01 GMT`.
enum HTTPDateParser {
    // A fixed-format parser needs the POSIX locale and UTC, or the user's
    // locale and calendar settings can break parsing (Apple QA1480).
    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss 'GMT'"
        return formatter
    }()
    private static let lock = NSLock()

    static func date(from value: String) -> Date? {
        lock.lock()
        defer { lock.unlock() }
        return formatter.date(from: value.trimmingCharacters(in: .whitespaces))
    }
}

extension Duration {
    /// This duration in seconds, as a `TimeInterval`.
    var timeInterval: TimeInterval {
        let parts = components
        return TimeInterval(parts.seconds) + TimeInterval(parts.attoseconds) / 1e18
    }
}
