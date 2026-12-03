import SwiftUI

/// The Notifications tab: the arrival alerts the rider set up, and the
/// switch and default lead time that apply to all of them.
///
/// A system `List`, like Settings. Each alert is one row; a tap edits it,
/// swipe or long press for Show on Map and Delete.
struct NotificationsManagementView: View {
    @Environment(NotificationService.self) private var notificationService
    @Environment(DataSyncService.self) private var dataSyncService
    @Environment(MapNavigationService.self) private var mapNavigationService
    @State private var preferenceToEdit: StopNotification?

    /// The lead times a rider can pick, in minutes. Shared with the setup sheet.
    static let leadTimes = [1, 2, 3, 5, 10, 15, 20, 25, 30]

    var body: some View {
        NavigationStack {
            Group {
                if !notificationService.isInitialized {
                    SimpleLoadingView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color.canvas)
                } else {
                    alertsList
                }
            }
            .navigationTitle("Notifications")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                if !preferences.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        EditButton()
                    }
                }
            }
        }
        .task {
            await notificationService.checkAuthorizationStatus()
        }
        .sheet(item: $preferenceToEdit) { preference in
            editSheet(for: preference)
        }
    }

    // MARK: - List

    private var alertsList: some View {
        List {
            settingsSection

            Section {
                if preferences.isEmpty {
                    ContentUnavailableView {
                        Label("No Arrival Alerts", systemImage: "bell.slash")
                    } description: {
                        Text("Open a stop on the map and tap the bell. Link tells you before each bus on the routes you pick.")
                    }
                    .listRowBackground(Color.clear)
                } else {
                    ForEach(preferences) { preference in
                        alertRow(preference)
                    }
                    .onDelete { offsets in
                        let removed = offsets.map { preferences[$0].stopId }
                        Task {
                            for stopId in removed {
                                await notificationService.removeNotificationPreference(for: stopId)
                            }
                        }
                    }
                }
            } header: {
                if !preferences.isEmpty { Text("Stops") }
            } footer: {
                if !preferences.isEmpty, !isDelivering {
                    Text("Arrival notifications are off, so these alerts are paused.")
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    /// The switch for all alerts and the lead time new alerts start with.
    private var settingsSection: some View {
        Section {
            Toggle(isOn: Binding(
                get: { isDelivering },
                set: { on in Task { await setNotificationsEnabled(on) } }
            )) {
                Label("Arrival Notifications", systemImage: isDelivering ? "bell" : "bell.slash")
            }

            if notificationService.authorizationStatus == .denied {
                Button {
                    openAppSettings()
                } label: {
                    Label {
                        Text("Turn On in iOS Settings").foregroundStyle(Color.primary)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle")
                            .foregroundStyle(Color.statusWarning)
                    }
                }
            }

            Picker(selection: defaultLeadTime) {
                ForEach(Self.leadTimes, id: \.self) { minutes in
                    Text(Self.leadTimeText(minutes)).tag(minutes)
                }
            } label: {
                Label("Default Lead Time", systemImage: "timer")
            }
        } footer: {
            Text(settingsFooter)
        }
    }

    /// One alert: stop name, its routes, and the lead time.
    private func alertRow(_ preference: StopNotification) -> some View {
        Button {
            preferenceToEdit = preference
        } label: {
            HStack(spacing: Space.md) {
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(preference.stopName)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.primary)

                    let routes = routes(for: preference)
                    if !routes.isEmpty {
                        FlowLayout(spacing: Space.xs, lineSpacing: Space.xs) {
                            ForEach(routes) { route in
                                RouteIdentityBadge(shortName: route.route_short_name, colorHex: route.route_color, compact: true)
                            }
                        }
                    }

                    // Label colors, not .secondary: inside a Button, .secondary
                    // takes the tint and the line turns blue.
                    Text("\(Self.leadTimeText(preference.advanceMinutes)) before each bus")
                        .font(.footnote)
                        .foregroundStyle(Color(.secondaryLabel))
                }
                .opacity(isDelivering ? 1 : 0.5)

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color(.tertiaryLabel))
            }
            .padding(.vertical, Space.xxs)
            .contentShape(Rectangle())
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(preference.stopName), \(routes(for: preference).map { "route \($0.route_short_name)" }.joined(separator: ", ")), \(Self.leadTimeText(preference.advanceMinutes)) before each bus")
        .accessibilityHint("Edits this alert")
        .swipeActions(edge: .leading) {
            Button {
                showOnMap(preference)
            } label: {
                Label("Show on Map", systemImage: "map")
            }
            .tint(Color.brand)
        }
        .contextMenu {
            Button {
                preferenceToEdit = preference
            } label: {
                Label("Edit Alert", systemImage: "pencil")
            }
            Button {
                showOnMap(preference)
            } label: {
                Label("Show on Map", systemImage: "map")
            }
            Button(role: .destructive) {
                Task { await notificationService.removeNotificationPreference(for: preference.stopId) }
            } label: {
                Label("Delete Alert", systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private func editSheet(for preference: StopNotification) -> some View {
        if let stop = dataSyncService.stops.first(where: { $0.id == preference.stopId }) {
            StopNotificationConfigSheet(
                stop: stop,
                servingRoutes: dataSyncService.unifiedStop(for: preference.stopId)
                    .map { dataSyncService.routes(for: $0) }
                    ?? dataSyncService.stopTimesService.getRoutesForStop(preference.stopId)
            )
            .environment(notificationService)
            .environment(dataSyncService)
        } else {
            // Static data is still loading.
            NavigationStack {
                ProgressView("Loading Stop…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Cancel") { preferenceToEdit = nil }
                        }
                    }
            }
        }
    }

    // MARK: - Data

    private var preferences: [StopNotification] {
        notificationService.getNotificationPreferences()
    }

    /// Alerts reach the rider only when iOS allows it and Link's switch is on.
    private var isDelivering: Bool {
        notificationService.notificationsEnabled && notificationService.canScheduleNotifications
    }

    private var defaultLeadTime: Binding<Int> {
        Binding(
            get: { notificationService.defaultAdvanceMinutes },
            set: { notificationService.defaultAdvanceMinutes = $0 }
        )
    }

    private var settingsFooter: String {
        switch notificationService.authorizationStatus {
        case .denied:
            return "Notifications for Link are off in iOS Settings. New alerts start with the default lead time."
        case .notDetermined:
            return "Link asks for permission when you turn this on. New alerts start with the default lead time."
        default:
            return "Turn off to pause every alert without deleting it. New alerts start with the default lead time."
        }
    }

    /// Routes of an alert in route-number order, so rows read the same way
    /// every time.
    private func routes(for preference: StopNotification) -> [Route] {
        dataSyncService.routes
            .filter { preference.enabledRouteIds.contains($0.route_id) }
            .sorted { $0.route_short_name.localizedStandardCompare($1.route_short_name) == .orderedAscending }
    }

    static func leadTimeText(_ minutes: Int) -> String {
        minutes == 1 ? "1 minute" : "\(minutes) minutes"
    }

    // MARK: - Actions

    private func showOnMap(_ preference: StopNotification) {
        if let stop = dataSyncService.stops.first(where: { $0.id == preference.stopId }) {
            mapNavigationService.requestNavigation(to: stop)
        }
    }

    private func setNotificationsEnabled(_ shouldEnable: Bool) async {
        if !shouldEnable {
            if notificationService.notificationsEnabled {
                notificationService.toggleNotifications()
            }
            return
        }

        if !notificationService.canScheduleNotifications {
            let granted = await notificationService.requestPermission()
            if !granted {
                openAppSettings()
                return
            }
        }

        if !notificationService.notificationsEnabled {
            notificationService.toggleNotifications()
        }
    }

    private func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

#Preview {
    NotificationsManagementView()
        .environment(NotificationService())
}
