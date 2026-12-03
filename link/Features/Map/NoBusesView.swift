import SwiftUI
import Foundation

/// Full-screen view shown when no buses are active
/// Replaces map view entirely; the tab bar stays usable
struct NoBusesView: View {
    @Environment(DataSyncService.self) private var dataSyncService
    
    var body: some View {
        ScrollView {
            VStack(spacing: 24) {
                // Header
                VStack(spacing: 10) {
                    Image(systemName: "bus.fill")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)

                    Text("No Buses Active")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.primary)

                    Text("Service Hours")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 40)
                .padding(.bottom, 8)
                
                // One section per agency: its next service, then each route's hours
                VStack(alignment: .leading, spacing: 28) {
                    ForEach(agencySections, id: \.agency.id) { section in
                        VStack(alignment: .leading, spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(section.agency.displayName)
                                    .font(.headline)
                                    .foregroundStyle(.primary)
                                Text(AgencyServiceText.nextService(
                                    dataSyncService.nextServiceStart(for: section.agency)
                                ))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityAddTraits(.isHeader)
                            .padding(.horizontal, 4)

                            ForEach(section.routes) { routeWithHours in
                                RouteServiceHoursCard(
                                    route: routeWithHours.route,
                                    serviceHours: routeWithHours.hours
                                )
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
            }
        }
        .background(Color.canvas)
    }

    private struct RouteHours: Identifiable {
        let route: Route
        let hours: ServiceHours
        var id: String { route.route_id }
    }

    private struct AgencySection {
        let agency: TransitAgency
        let routes: [RouteHours]
    }

    /// Routes with service hours, grouped by agency in `APIConfig.agencies` order.
    private var agencySections: [AgencySection] {
        let all = routesWithHours
        return APIConfig.agencies.compactMap { agency -> AgencySection? in
            let routes = all.filter { $0.route.agency_id == agency.id }
            return routes.isEmpty ? nil : AgencySection(agency: agency, routes: routes)
        }
    }
    
    /// Match routes with their service hours
    private var routesWithHours: [RouteHours] {
        var hoursByRoute: [String: ServiceHours] = [:]
        for entry in dataSyncService.routeServiceHours where hoursByRoute[entry.route_id] == nil {
            hoursByRoute[entry.route_id] = entry.service_hours
        }
        let matched: [RouteHours] = dataSyncService.routes.compactMap { route -> RouteHours? in
            guard let hours = hoursByRoute[route.route_id] else { return nil }
            return RouteHours(route: route, hours: hours)
        }
        // Numeric-aware: 2S, 3E, 11 rather than 11, 2S, 3E
        return matched.sorted { lhs, rhs in
            lhs.route.route_short_name.localizedStandardCompare(rhs.route.route_short_name) == .orderedAscending
        }
    }
}

/// Card displaying service hours for a single route
struct RouteServiceHoursCard: View {
    let route: Route
    let serviceHours: ServiceHours
    
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Route header
            HStack(spacing: 10) {
                RouteIdentityBadge(shortName: route.route_short_name, colorHex: route.route_color, compact: true)

                Text(route.route_long_name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }

            // Service hours grouped by day pattern
            VStack(alignment: .leading, spacing: 6) {
                // Weekdays (Mon-Fri) if all have same hours
                if let weekdays = groupedWeekdays {
                    ServiceHoursRow(days: weekdays.label, hours: weekdays.hours)
                } else {
                    // Show individual weekdays if different
                    if let monday = serviceHours.monday {
                        ServiceHoursRow(days: "Monday", hours: monday)
                    }
                    if let tuesday = serviceHours.tuesday {
                        ServiceHoursRow(days: "Tuesday", hours: tuesday)
                    }
                    if let wednesday = serviceHours.wednesday {
                        ServiceHoursRow(days: "Wednesday", hours: wednesday)
                    }
                    if let thursday = serviceHours.thursday {
                        ServiceHoursRow(days: "Thursday", hours: thursday)
                    }
                    if let friday = serviceHours.friday {
                        ServiceHoursRow(days: "Friday", hours: friday)
                    }
                }
                
                // Saturday
                if let saturday = serviceHours.saturday {
                    ServiceHoursRow(days: "Saturday", hours: saturday)
                } else if hasAnyService {
                    ServiceHoursRow(days: "Saturday", hours: nil)
                }
                
                // Sunday
                if let sunday = serviceHours.sunday {
                    ServiceHoursRow(days: "Sunday", hours: sunday)
                } else if hasAnyService {
                    ServiceHoursRow(days: "Sunday", hours: nil)
                }
            }
        }
        .padding(16)
        .cardSurface(cornerRadius: 12)
    }

    /// Check if route has any service at all
    private var hasAnyService: Bool {
        serviceHours.monday != nil || serviceHours.tuesday != nil ||
        serviceHours.wednesday != nil || serviceHours.thursday != nil ||
        serviceHours.friday != nil || serviceHours.saturday != nil ||
        serviceHours.sunday != nil
    }
    
    /// Group weekdays if they all have the same hours
    private var groupedWeekdays: (label: String, hours: DayHours)? {
        let weekdays = [
            serviceHours.monday,
            serviceHours.tuesday,
            serviceHours.wednesday,
            serviceHours.thursday,
            serviceHours.friday
        ]
        
        // Check if all weekdays have the same hours
        if let first = weekdays.first,
           let firstHours = first,
           weekdays.allSatisfy({ $0?.start == firstHours.start && $0?.end == firstHours.end }) {
            return ("Mon-Fri", firstHours)
        }
        return nil
    }
}

/// Row displaying service hours for a day or day range
struct ServiceHoursRow: View {
    let days: String
    let hours: DayHours?
    
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(days)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(width: 90, alignment: .leading)

            if let hours = hours {
                Text("\(hours.formattedStart()) - \(hours.formattedEnd())")
                    .font(.subheadline.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
            } else {
                Text("No service")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
    }
}

