import SwiftUI

/// The list of service alerts, opened from the alerts control on the map.
/// One section per bus system, IU Campus Bus first; the most severe alert
/// is on top. A row opens the full alert.
struct AlertsDetailSheet: View {
    let alertsService: AlertsService
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if activeAlerts.isEmpty {
                    ContentUnavailableView(
                        "No Service Alerts",
                        systemImage: "checkmark.circle",
                        description: Text("IU Campus Bus and Bloomington Transit have no alerts right now.")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.canvas)
                } else {
                    alertsList
                }
            }
            .navigationTitle("Service Alerts")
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
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var alertsList: some View {
        List {
            ForEach(sections, id: \.agency.id) { section in
                Section {
                    ForEach(section.alerts) { alert in
                        NavigationLink {
                            AlertDetailView(alert: alert)
                        } label: {
                            AlertRow(alert: alert)
                        }
                    }
                } header: {
                    Text(section.agency.displayName)
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    // MARK: - Data

    private var activeAlerts: [Alert] {
        alertsService.alerts.filter(\.isActive)
    }

    private struct AgencySection {
        let agency: TransitAgency
        let alerts: [Alert]
    }

    /// IU Campus Bus first (most riders are students), then by severity.
    private var sections: [AgencySection] {
        let grouped = Dictionary(grouping: activeAlerts) { $0.agency?.id ?? TransitAgency.bloomingtonTransit.id }
        return APIConfig.agencies
            .sorted { lhs, _ in lhs.id == TransitAgency.iuCampusBus.id }
            .compactMap { agency in
                guard let alerts = grouped[agency.id], !alerts.isEmpty else { return nil }
                return AgencySection(agency: agency, alerts: alerts.sortedBySeverity())
            }
    }
}

// MARK: - Row

/// One alert in the list: severity icon, severity word, headline, and when.
struct AlertRow: View {
    let alert: Alert

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Space.md) {
            Image(systemName: alert.level.icon)
                .foregroundStyle(alert.level.color)
                .font(.body.weight(.semibold))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(alert.kindText)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(alert.level.color)

                Text(alert.headerText)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .lineLimit(3)

                if let period = alert.periodText {
                    Text(period)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, Space.xxs)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Detail

/// The full alert: what, when, the agency's full text, and its link.
struct AlertDetailView: View {
    let alert: Alert

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: Space.sm) {
                    Label(alert.kindText, systemImage: alert.level.icon)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(alert.level.color)

                    Text(alert.headerText)
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.primary)
                }
                .padding(.vertical, Space.xs)

                if let agency = alert.agency {
                    LabeledContent("Bus System", value: agency.displayName)
                }
                if let period = alert.periodText {
                    LabeledContent("When", value: period)
                }
            }

            if !alert.descriptionText.isEmpty {
                Section("Details") {
                    Text(alert.descriptionText)
                        .font(.body)
                        .textSelection(.enabled)
                }
            }

            if let urlString = alert.url, let url = URL(string: urlString) {
                Section {
                    Link(destination: url) {
                        Label("More Information", systemImage: "safari")
                    }
                } footer: {
                    if let host = url.host() {
                        Text("Opens \(host) in Safari.")
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(alert.kindText)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Shared helpers

extension Alert.SeverityLevel {
    /// One status color per meaning (DESIGN.md, The One Meaning Rule).
    /// Info is neutral on purpose: info is not an alarm.
    var color: Color {
        switch self {
        case .severe: Color.statusSevere
        case .warning: Color.statusWarning
        case .info, .unknown: Color.statusInfo
        }
    }

    /// Higher is more urgent.
    var rank: Int {
        switch self {
        case .severe: 3
        case .warning: 2
        case .info: 1
        case .unknown: 0
        }
    }
}

extension Alert {
    /// The feed's GTFS effect, normalized ("DETOUR", "detour" → "detour").
    private var effectKey: String {
        effect.lowercased().replacingOccurrences(of: "_", with: "")
    }

    /// The severity riders should see. Many feeds leave severity unset, so
    /// an unknown severity is read from the effect: no service is severe;
    /// detours, delays and moved stops are warnings (DESIGN.md); the rest
    /// is info.
    var level: SeverityLevel {
        guard severityLevel == .unknown else { return severityLevel }
        switch effectKey {
        case "noservice": return .severe
        case "detour", "significantdelays", "reducedservice", "modifiedservice", "stopmoved", "accessibilityissue":
            return .warning
        default: return .info
        }
    }

    /// What kind of alert this is, in one or two words: "Detour",
    /// "No Service". Falls back to the severity word.
    var kindText: String {
        switch effectKey {
        case "noservice": "No Service"
        case "detour": "Detour"
        case "significantdelays": "Delays"
        case "reducedservice": "Reduced Service"
        case "modifiedservice": "Service Change"
        case "additionalservice": "Extra Service"
        case "stopmoved": "Stop Moved"
        case "accessibilityissue": "Accessibility"
        default: level == .info ? "Notice" : level.displayName
        }
    }

    /// When the alert applies, in plain words. `nil` when the feed gives no
    /// dates, so the row does not say "Ongoing" for every alert.
    var periodText: String? {
        let now = Date()
        // The period that applies now, else the next one.
        let period = activePeriods.first { ($0.start ?? .distantPast) <= now && now <= ($0.end ?? .distantFuture) }
            ?? activePeriods.first
        guard let period, period.start != nil || period.end != nil else { return nil }

        let style = Date.FormatStyle(date: .abbreviated, time: .shortened)
        switch (period.start, period.end) {
        case let (start?, end?) where start > now:
            return "\(start.formatted(style)) to \(end.formatted(style))"
        case let (_, end?):
            return "Until \(end.formatted(style))"
        case let (start?, nil) where start > now:
            return "Starts \(start.formatted(style))"
        default:
            return "Until further notice"
        }
    }
}

extension Array where Element == Alert {
    /// Most severe first; the feed order is kept inside one severity.
    func sortedBySeverity() -> [Alert] {
        enumerated()
            .sorted { lhs, rhs in
                lhs.element.level.rank != rhs.element.level.rank
                    ? lhs.element.level.rank > rhs.element.level.rank
                    : lhs.offset < rhs.offset
            }
            .map(\.element)
    }
}

#Preview {
    AlertsDetailSheet(alertsService: AlertsService())
}
