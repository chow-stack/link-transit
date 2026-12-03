import Foundation

/// One physical bus stop, made from one or more GTFS stops.
///
/// The bundled data has two kinds of copies of the same stop:
/// - Bloomington Transit lists some stops twice, at the same coordinate, under
///   different IDs (often one ID per route).
/// - Bloomington Transit and IU Campus Bus each list a stop on the same corner,
///   usually 0–6 m apart.
///
/// On the map these showed as dots on top of each other, and each dot's sheet
/// showed only some of the buses. A `UnifiedStop` is the single dot and the
/// single sheet for that place.
///
/// The member IDs are kept, because arrivals, favorites and arrival alerts are
/// keyed by GTFS stop ID. Saved favorites and alerts from earlier versions use
/// a member ID, so they still match.
struct UnifiedStop: Identifiable, Hashable, Sendable {
    /// The smallest member ID. Stable across launches while the data is the same.
    let id: Int
    /// The shortest member name. IU names are often the short campus name
    /// ("Wells Library"), BT names the long street form.
    let name: String
    let lat: Double
    let lon: Double
    /// Member stops, in agency display order.
    let members: [Stop]

    var memberIds: [Int] { members.map(\.id) }

    /// A `Stop` that stands for the whole group: its ID is a real member ID, so
    /// every API that takes a `Stop` or a stop ID still works.
    var stop: Stop { Stop(id: id, name: name, lat: lat, lon: lon) }

    /// The agencies that serve this place, in display order.
    var agencies: [TransitAgency] {
        TransitAgency.all.filter { agency in members.contains { agency.idMapper.owns(stopID: $0.id) } }
    }

    func contains(stopId: Int) -> Bool {
        members.contains { $0.id == stopId }
    }
}

/// Builds `UnifiedStop`s from the bundled stops. About 600 stops take a few
/// milliseconds, so this runs at launch and always matches the data.
enum StopMerger {
    /// Stops this close are the same pole, whatever the agency.
    static let sameSpotMeters = 3.0
    /// A BT stop and an IU stop this close, that are each other's nearest stop
    /// of the other agency, are the same stop. Stops on opposite sides of a
    /// street pair up with the stop on their own side, so they stay apart.
    static let crossAgencyMeters = 20.0

    static func build(from stops: [Stop]) -> [UnifiedStop] {
        guard !stops.isEmpty else { return [] }
        var sets = DisjointSets(count: stops.count)
        let agencyIndex = stops.map(agencyOrder(of:))

        // 1. Same pole: any two stops within a few meters.
        for i in stops.indices {
            for j in (i + 1)..<stops.count where distanceMeters(stops[i], stops[j]) <= sameSpotMeters {
                sets.union(i, j)
            }
        }

        // 2. Across agencies: mutual nearest groups, by group center.
        var groups = groupsByRoot(&sets, count: stops.count)
        let centers = groups.mapValues { center(of: $0.map { stops[$0] }) }
        let agencySets = groups.mapValues { Set($0.map { agencyIndex[$0] }) }
        let roots = Array(groups.keys)

        func nearestOtherAgency(to root: Int) -> (root: Int, distance: Double)? {
            var best: (root: Int, distance: Double)?
            for other in roots where other != root && agencySets[other]!.isDisjoint(with: agencySets[root]!) {
                let distance = distanceMeters(centers[root]!, centers[other]!)
                if distance < (best?.distance ?? .infinity) { best = (other, distance) }
            }
            return best
        }

        for root in roots where agencySets[root]!.count == 1 {
            guard let match = nearestOtherAgency(to: root),
                  match.distance <= crossAgencyMeters,
                  root < match.root, // look at each pair once
                  nearestOtherAgency(to: match.root)?.root == root else { continue }
            sets.union(root, match.root)
        }
        groups = groupsByRoot(&sets, count: stops.count)

        return groups.values
            .map { indices -> UnifiedStop in
                let members = indices.map { stops[$0] }.sorted { lhs, rhs in
                    let (l, r) = (agencyOrder(of: lhs), agencyOrder(of: rhs))
                    return l != r ? l < r : lhs.id < rhs.id
                }
                let middle = center(of: members)
                let name = shortestName(of: members)
                return UnifiedStop(
                    id: members.map(\.id).min() ?? 0,
                    name: name,
                    lat: middle.lat,
                    lon: middle.lon,
                    members: members
                )
            }
            .sorted { $0.id < $1.id }
    }

    /// Distance on a flat-earth approximation. Accurate to well under a meter
    /// at these distances, and much cheaper than `CLLocation.distance(from:)`.
    static func distanceMeters(_ a: Stop, _ b: Stop) -> Double {
        distanceMeters((a.lat, a.lon), (b.lat, b.lon))
    }

    static func distanceMeters(_ a: (lat: Double, lon: Double), _ b: (lat: Double, lon: Double)) -> Double {
        let earthRadius = 6_371_000.0
        let meanLat = (a.lat + b.lat) / 2 * .pi / 180
        let dx = (b.lon - a.lon) * .pi / 180 * cos(meanLat) * earthRadius
        let dy = (b.lat - a.lat) * .pi / 180 * earthRadius
        return (dx * dx + dy * dy).squareRoot()
    }

    // MARK: - Helpers

    private static func agencyOrder(of stop: Stop) -> Int {
        TransitAgency.all.firstIndex { $0.idMapper.owns(stopID: stop.id) } ?? TransitAgency.all.count
    }

    /// Shortest name; ties go to alphabetical order so the result is stable.
    /// A temporary "Detour" name loses to any permanent name.
    private static func shortestName(of stops: [Stop]) -> String {
        let names = stops.map(\.name)
        let permanent = names.filter { !$0.localizedCaseInsensitiveContains("detour") }
        var best: String?
        for name in (permanent.isEmpty ? names : permanent) {
            guard let current = best else { best = name; continue }
            if name.count < current.count || (name.count == current.count && name < current) {
                best = name
            }
        }
        return best ?? ""
    }

    private static func center(of stops: [Stop]) -> (lat: Double, lon: Double) {
        let count = Double(stops.count)
        return (stops.map(\.lat).reduce(0, +) / count, stops.map(\.lon).reduce(0, +) / count)
    }

    private static func groupsByRoot(_ sets: inout DisjointSets, count: Int) -> [Int: [Int]] {
        Dictionary(grouping: 0..<count) { sets.find($0) }
    }
}

/// Union-find over array indices.
private struct DisjointSets {
    private var parent: [Int]

    init(count: Int) { parent = Array(0..<count) }

    mutating func find(_ x: Int) -> Int {
        var root = x
        while parent[root] != root { root = parent[root] }
        var node = x
        while parent[node] != root {
            let next = parent[node]
            parent[node] = root
            node = next
        }
        return root
    }

    mutating func union(_ a: Int, _ b: Int) {
        let (ra, rb) = (find(a), find(b))
        if ra != rb { parent[max(ra, rb)] = min(ra, rb) }
    }
}
