import SwiftUI

/// When each route runs, opened from the Routes tab.
///
/// A student asks "does my bus run today, and until when?", so the sheet
/// opens on today. One section per bus system, IU Campus Bus first. A row
/// shows the first and last bus of the chosen day; tap it for the full week.
struct ServiceHoursSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(DataSyncService.self) private var dataSyncService
    /// Wide enough for the widest badge ("Shtle"), as on the Routes tab.
    @ScaledMetric(relativeTo: .caption) private var badgeColumn: CGFloat = 50
    @State private var day = ServiceDay.today

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Day", selection: $day) {
                        ForEach(ServiceDay.allCases) { day in
                            Text(day.title).tag(day)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                } footer: {
                    Text("First and last bus of the day. Holidays and IU breaks can change service.")
                }

                ForEach(sections, id: \.agency.id) { section in
                    Section(section.agency.displayName) {
                        ForEach(section.routes, id: \.route.route_id) { item in
                            NavigationLink {
                                RouteWeekHoursView(route: item.route, hours: item.hours)
                            } label: {
                                row(item)
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .overlay {
                if sections.isEmpty {
                    ContentUnavailableView("No Service Hours", systemImage: "clock", description: Text("Service hours are still loading."))
                }
            }
            .navigationTitle("Service Hours")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        // A solid sheet, not glass: glass is for controls (DESIGN.md).
        .presentationBackground(Color.canvas)
        .presentationDragIndicator(.visible)
    }

    private func row(_ item: RouteHours) -> some View {
        let hours = day.hours(in: item.hours)
        return HStack(spacing: Space.md) {
            RouteIdentityBadge(shortName: item.route.route_short_name, colorHex: item.route.route_color, compact: true)
                .frame(minWidth: badgeColumn, alignment: .leading)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(item.route.route_long_name)
                    .font(.body)
                    .foregroundStyle(Color.primary)
                if let hours {
                    Text(hours.rangeText)
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(Color.primary)
                } else {
                    Text(day.isToday ? "No service today" : "No service")
                        .font(.subheadline)
                        .foregroundStyle(Color(.secondaryLabel))
                }
            }
        }
        .padding(.vertical, Space.xxs)
        .accessibilityElement(children: .combine)
    }

    // MARK: - Data

    private struct RouteHours {
        let route: Route
        let hours: ServiceHours
    }

    private struct AgencySection {
        let agency: TransitAgency
        let routes: [RouteHours]
    }

    private var sections: [AgencySection] {
        let hoursById = Dictionary(
            dataSyncService.routeServiceHours.map { ($0.route_id, $0.service_hours) },
            uniquingKeysWith: { first, _ in first }
        )
        return APIConfig.agencies
            .sorted { lhs, _ in lhs.id == TransitAgency.iuCampusBus.id }
            .compactMap { agency in
                let routes = dataSyncService.listedRoutes
                    .filter { $0.agency_id == agency.id }
                    .compactMap { route in hoursById[route.route_id].map { RouteHours(route: route, hours: $0) } }
                    .sorted { $0.route.route_short_name.localizedStandardCompare($1.route.route_short_name) == .orderedAscending }
                return routes.isEmpty ? nil : AgencySection(agency: agency, routes: routes)
            }
    }
}

// MARK: - Week detail

/// The full week for one route. Days with the same hours stay separate rows
/// so a rider can find their day without reading a range.
struct RouteWeekHoursView: View {
    let route: Route
    let hours: ServiceHours

    var body: some View {
        List {
            Section {
                HStack(spacing: Space.md) {
                    RouteIdentityBadge(shortName: route.route_short_name, colorHex: route.route_color)
                    Text(route.route_long_name)
                        .font(.headline)
                }
                .padding(.vertical, Space.xs)
            }

            Section {
                ForEach(Weekday.allCases) { weekday in
                    LabeledContent {
                        if let dayHours = weekday.hours(in: hours) {
                            Text(dayHours.rangeText)
                                .monospacedDigit()
                                .foregroundStyle(Color.primary)
                        } else {
                            Text("No service")
                        }
                    } label: {
                        Text(weekday.name)
                            .fontWeight(weekday.isToday ? .semibold : .regular)
                    }
                    .accessibilityLabel(weekday.isToday ? "\(weekday.name), today" : weekday.name)
                }
            } footer: {
                Text("First and last bus of the day. Holidays and IU breaks can change service.")
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Route \(route.route_short_name)")
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Days

/// The three day types riders think in. Weekday service is the same on
/// every weekday for every route today; if it ever differs, "Weekdays"
/// shows the current weekday (or Monday on a weekend).
enum ServiceDay: String, CaseIterable, Identifiable {
    case weekdays, saturday, sunday

    var id: String { rawValue }

    var title: String {
        switch self {
        case .weekdays: "Weekdays"
        case .saturday: "Saturday"
        case .sunday: "Sunday"
        }
    }

    static var today: ServiceDay {
        switch Weekday.today {
        case .saturday: .saturday
        case .sunday: .sunday
        default: .weekdays
        }
    }

    var isToday: Bool { self == Self.today }

    func hours(in hours: ServiceHours) -> DayHours? {
        switch self {
        case .weekdays:
            let weekday = Weekday.today.isWeekend ? Weekday.monday : Weekday.today
            return weekday.hours(in: hours)
        case .saturday: return hours.saturday
        case .sunday: return hours.sunday
        }
    }
}

enum Weekday: Int, CaseIterable, Identifiable {
    case monday, tuesday, wednesday, thursday, friday, saturday, sunday

    var id: Int { rawValue }

    var name: String {
        // Monday-first order, localized names.
        Calendar.current.standaloneWeekdaySymbols[(rawValue + 1) % 7]
    }

    var isWeekend: Bool { self == .saturday || self == .sunday }

    static var today: Weekday {
        // Calendar weekday: 1 = Sunday … 7 = Saturday.
        let value = Calendar.current.component(.weekday, from: .now)
        return Weekday(rawValue: (value + 5) % 7) ?? .monday
    }

    var isToday: Bool { self == Self.today }

    func hours(in hours: ServiceHours) -> DayHours? {
        switch self {
        case .monday: hours.monday
        case .tuesday: hours.tuesday
        case .wednesday: hours.wednesday
        case .thursday: hours.thursday
        case .friday: hours.friday
        case .saturday: hours.saturday
        case .sunday: hours.sunday
        }
    }
}

extension DayHours {
    /// "7:25 AM – 10:00 PM", in the rider's time format.
    var rangeText: String {
        "\(Self.display(start)) – \(Self.display(end))"
    }

    private static func display(_ time: String) -> String {
        let parts = time.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2,
              let date = Calendar.current.date(bySettingHour: parts[0] % 24, minute: parts[1], second: 0, of: .now)
        else { return time }
        return date.formatted(date: .omitted, time: .shortened)
    }
}

#Preview {
    ServiceHoursSheet()
}
