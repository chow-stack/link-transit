import MapKit
import Observation
import SwiftUI

enum PreferredMapApp: String, CaseIterable, Identifiable {
    case ask
    case appleMaps
    case googleMaps

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .ask: "Ask Every Time"
        case .appleMaps: "Apple Maps"
        case .googleMaps: "Google Maps"
        }
    }
}

@Observable
@MainActor
final class MapAppPreference {
    private static let defaultsKey = "preferredTransitMapApp"

    var selectedApp: PreferredMapApp {
        didSet { UserDefaults.standard.set(selectedApp.rawValue, forKey: Self.defaultsKey) }
    }

    init(defaults: UserDefaults = .standard) {
        selectedApp = defaults.string(forKey: Self.defaultsKey)
            .flatMap(PreferredMapApp.init(rawValue:)) ?? .ask
    }
}

@MainActor
enum TransitDirectionsService {
    static func open(stop: Stop, in app: PreferredMapApp) {
        switch app {
        case .ask:
            return
        case .appleMaps:
            let item = mapItem(name: stop.name, coordinate: stop.coordinate)
            item.openInMaps(launchOptions: [
                MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeTransit
            ])
        case .googleMaps:
            var components = URLComponents(string: "https://www.google.com/maps/dir/")
            components?.queryItems = [
                URLQueryItem(name: "api", value: "1"),
                URLQueryItem(name: "destination", value: "\(stop.lat),\(stop.lon)"),
                URLQueryItem(name: "travelmode", value: "transit")
            ]
            if let url = components?.url {
                UIApplication.shared.open(url)
            }
        }
    }

    private static func mapItem(name: String, coordinate: CLLocationCoordinate2D) -> MKMapItem {
        let item: MKMapItem
        if #available(iOS 26.0, *) {
            item = MKMapItem(
                location: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude),
                address: nil
            )
        } else {
            item = MKMapItem(placemark: MKPlacemark(coordinate: coordinate))
        }
        item.name = name
        return item
    }
}
