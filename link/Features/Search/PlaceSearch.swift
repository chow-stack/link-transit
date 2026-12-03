import MapKit
import Observation

/// A place the rider chose in search, such as "Hodge Hall".
struct SearchedPlace: Identifiable, Hashable {
    let id = UUID()
    let name: String
    let coordinate: CLLocationCoordinate2D

    static func == (lhs: SearchedPlace, rhs: SearchedPlace) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// Place suggestions from Apple Maps (`MKLocalSearchCompleter`), limited to
/// the area the buses serve. Nothing is stored or bundled.
///
/// The completer gives suggestions as the rider types (Apple's recommended
/// way, and cheaper than a full search per key). A full `MKLocalSearch` runs
/// only for the suggestion the rider picks, to get its coordinate.
@Observable
@MainActor
final class PlaceSearch: NSObject, MKLocalSearchCompleterDelegate {
    private(set) var results: [MKLocalSearchCompletion] = []
    private(set) var failed = false
    private(set) var isSearching = false

    @ObservationIgnored private let completer = MKLocalSearchCompleter()
    @ObservationIgnored private let region: MKCoordinateRegion

    /// - Parameter stops: used to fit the search area to the service area.
    init(stops: [Stop]) {
        region = Self.serviceRegion(for: stops)
        super.init()
        completer.delegate = self
        completer.region = region
        if #available(iOS 18.0, *) {
            // Only places inside the service area, not just nearer ones first.
            completer.regionPriority = .required
        }
        completer.resultTypes = [.pointOfInterest, .address]
    }

    /// Updates the suggestions. Short queries are skipped to save requests.
    func update(query: String) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2 else {
            completer.cancel()
            results = []
            failed = false
            isSearching = false
            return
        }
        isSearching = true
        completer.queryFragment = trimmed
    }

    /// Gets the coordinate of a suggestion.
    func resolve(_ completion: MKLocalSearchCompletion) async -> SearchedPlace? {
        let request = MKLocalSearch.Request(completion: completion)
        request.region = region
        guard let item = try? await MKLocalSearch(request: request).start().mapItems.first else {
            return nil
        }
        let coordinate: CLLocationCoordinate2D
        if #available(iOS 26.0, *) {
            coordinate = item.location.coordinate
        } else {
            coordinate = item.placemark.coordinate
        }
        return SearchedPlace(name: item.name ?? completion.title, coordinate: coordinate)
    }

    // MARK: - MKLocalSearchCompleterDelegate

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        let results = completer.results
        MainActor.assumeIsolated {
            self.results = Array(results.prefix(8))
            self.failed = false
            self.isSearching = false
        }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        MainActor.assumeIsolated {
            self.results = []
            self.failed = true
            self.isSearching = false
        }
    }

    // MARK: - Region

    /// The box around every stop, with a margin, so places near the edge of
    /// the service area still show.
    static func serviceRegion(for stops: [Stop]) -> MKCoordinateRegion {
        guard let first = stops.first else {
            // Bloomington, Indiana. Only used before data loads.
            return MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: 39.1653, longitude: -86.5264),
                span: MKCoordinateSpan(latitudeDelta: 0.2, longitudeDelta: 0.2)
            )
        }
        var minLat = first.lat, maxLat = first.lat, minLon = first.lon, maxLon = first.lon
        for stop in stops {
            minLat = min(minLat, stop.lat); maxLat = max(maxLat, stop.lat)
            minLon = min(minLon, stop.lon); maxLon = max(maxLon, stop.lon)
        }
        return MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLon + maxLon) / 2),
            span: MKCoordinateSpan(latitudeDelta: (maxLat - minLat) * 1.2, longitudeDelta: (maxLon - minLon) * 1.2)
        )
    }
}

extension SearchedPlace {
    /// The nearest stop, plus the second nearest when it is also within a
    /// short walk (400 m). Riders often have a choice of two stops.
    func nearestStops(in stops: [Stop]) -> [Stop] {
        let here = Stop(id: -1, name: name, lat: coordinate.latitude, lon: coordinate.longitude)
        let sorted = stops
            .map { (stop: $0, distance: StopMerger.distanceMeters(here, $0)) }
            .sorted { $0.distance < $1.distance }
        guard let first = sorted.first else { return [] }
        var result = [first.stop]
        if sorted.count > 1, sorted[1].distance <= 400 {
            result.append(sorted[1].stop)
        }
        return result
    }
}
