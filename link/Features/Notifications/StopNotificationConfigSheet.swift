import SwiftUI

/// Sets up the arrival alert for one stop: which routes, and how long
/// before each bus.
///
/// A system `Form` with Cancel and Save in the top bar, like an edit sheet
/// in Apple's own apps. The "Next Alerts" section shows when the next
/// notifications would arrive, so the rider sees what the choice means.
struct StopNotificationConfigSheet: View {
    let stop: Stop
    let servingRoutes: [Route]

    @Environment(\.dismiss) private var dismiss
    @Environment(NotificationService.self) private var notificationService
    @Environment(DataSyncService.self) private var dataSyncService

    @State private var selectedRoutes: Set<String> = []
    @State private var advanceMinutes: Int = 5
    @State private var arrivals: [Arrival] = []
    @State private var isLoadingArrivals = true
    @State private var isSaving = false
    @State private var showingPermissionAlert = false
    @State private var confirmingDelete = false
    /// One badge column, so route names line up whatever the badge width.
    @ScaledMetric(relativeTo: .caption) private var badgeColumn: CGFloat = 36
    @Environment(\.dynamicTypeSize) private var typeSize

    /// Every GTFS stop ID at this place. Alerts saved by earlier versions
    /// can sit under any of them.
    private var memberIds: [Int] {
        dataSyncService.unifiedStop(for: stop.id)?.memberIds ?? [stop.id]
    }

    private var existingPreference: StopNotification? {
        memberIds.lazy.compactMap { notificationService.getNotificationPreference(for: $0) }.first
    }

    /// The ID the alert is saved under: the existing one, or this stop's ID.
    private var preferenceStopId: Int {
        existingPreference?.stopId ?? stop.id
    }

    private var canSave: Bool {
        !selectedRoutes.isEmpty && !isSaving
    }

    /// Routes in route-number order, IU Campus Bus first at shared stops.
    private var sortedRoutes: [Route] {
        servingRoutes.sorted { lhs, rhs in
            let lhsIU = lhs.agency_id == TransitAgency.iuCampusBus.id
            let rhsIU = rhs.agency_id == TransitAgency.iuCampusBus.id
            if lhsIU != rhsIU { return lhsIU }
            return lhs.route_short_name.localizedStandardCompare(rhs.route_short_name) == .orderedAscending
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                headerSection

                if notificationService.authorizationStatus == .denied {
                    permissionSection
                }

                Section {
                    Picker(selection: $advanceMinutes) {
                        ForEach(NotificationsManagementView.leadTimes, id: \.self) { minutes in
                            Text("\(NotificationsManagementView.leadTimeText(minutes)) before").tag(minutes)
                        }
                    } label: {
                        Label("Notify Me", systemImage: "timer")
                    }
                }

                routesSection
                nextAlertsSection

                if existingPreference != nil {
                    Section {
                        Button("Delete Alert", role: .destructive) {
                            confirmingDelete = true
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            .navigationTitle(existingPreference == nil ? "New Arrival Alert" : "Arrival Alert")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if isSaving {
                        ProgressView()
                    } else {
                        Button("Save") {
                            Task { await saveAlert() }
                        }
                        .fontWeight(.semibold)
                        .disabled(!canSave)
                    }
                }
            }
        }
        // A solid sheet, not glass: glass is for controls (DESIGN.md).
        .presentationBackground(Color.canvas)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .onAppear {
            loadExistingPreference()
            loadArrivals()
        }
        .alert("Notifications Are Off", isPresented: $showingPermissionAlert) {
            Button("Not Now", role: .cancel) { }
            Button("Open Settings") { openAppSettings() }
        } message: {
            Text("Allow notifications for Link in iOS Settings, then save this alert again.")
        }
        .confirmationDialog("Delete this arrival alert?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete Alert", role: .destructive) {
                Task {
                    await notificationService.removeNotificationPreference(for: preferenceStopId)
                    dismiss()
                }
            }
        } message: {
            Text("You will stop getting notifications for \(stop.name).")
        }
    }

    // MARK: - Sections

    private var headerSection: some View {
        Section {
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(stop.name)
                    .font(.headline)
                Text("Link tells you before each bus on the routes you pick.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, Space.xxs)
        } footer: {
            if notificationService.authorizationStatus == .notDetermined {
                Text("Link asks for permission to send notifications when you save.")
            }
        }
    }

    private var permissionSection: some View {
        Section {
            Button {
                openAppSettings()
            } label: {
                Label {
                    Text("Turn On Notifications in iOS Settings")
                        .foregroundStyle(Color.primary)
                } icon: {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(Color.statusWarning)
                }
            }
        } footer: {
            Text("Notifications for Link are off, so this alert cannot reach you yet.")
        }
    }

    private var routesSection: some View {
        Section {
            if sortedRoutes.isEmpty {
                Text("No routes serve this stop.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(sortedRoutes) { route in
                    routeRow(route)
                }
            }
        } header: {
            HStack {
                Text("Routes")
                Spacer()
                if sortedRoutes.count > 1 {
                    Button(allSelected ? "Select None" : "Select All") {
                        withAnimation(.snappy) {
                            selectedRoutes = allSelected ? [] : Set(sortedRoutes.map(\.route_id))
                        }
                    }
                    .font(.footnote.weight(.semibold))
                    .textCase(nil)
                }
            }
        } footer: {
            if selectedRoutes.isEmpty && !sortedRoutes.isEmpty {
                Text("Pick at least one route.")
            }
        }
    }

    private var allSelected: Bool {
        !sortedRoutes.isEmpty && sortedRoutes.allSatisfy { selectedRoutes.contains($0.route_id) }
    }

    /// A checklist row, as in iOS Settings: badge, name, checkmark when on.
    private func routeRow(_ route: Route) -> some View {
        let isOn = selectedRoutes.contains(route.route_id)
        return Button {
            withAnimation(.snappy) {
                if isOn { selectedRoutes.remove(route.route_id) } else { selectedRoutes.insert(route.route_id) }
            }
        } label: {
            HStack(spacing: Space.md) {
                RouteIdentityBadge(shortName: route.route_short_name, colorHex: route.route_color, compact: true)
                    .frame(minWidth: badgeColumn, alignment: .leading)
                Text(route.route_long_name)
                    .foregroundStyle(Color.primary)
                Spacer(minLength: 0)
                Image(systemName: "checkmark")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.brand)
                    .opacity(isOn ? 1 : 0)
            }
            .contentShape(Rectangle())
        }
        .sensoryFeedback(.selection, trigger: isOn)
        .accessibilityLabel("Route \(route.route_short_name), \(route.route_long_name)")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// When the next notifications would come, for the routes picked now.
    private var nextAlertsSection: some View {
        Section {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                let upcoming = upcomingAlerts(now: context.date)
                if isLoadingArrivals {
                    HStack(spacing: Space.sm) {
                        ProgressView()
                        Text("Loading buses…").foregroundStyle(.secondary)
                    }
                } else if selectedRoutes.isEmpty {
                    Text("Pick a route to see your next alerts.")
                        .foregroundStyle(.secondary)
                } else if upcoming.isEmpty {
                    Text("No more buses on these routes today.")
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(upcoming) { item in
                        nextAlertRow(item)
                    }
                }
            }
        } header: {
            Text("Next Alerts")
        } footer: {
            Text("Times can change with live bus data.")
        }
    }

    private func nextAlertRow(_ item: UpcomingAlert) -> some View {
        // At accessibility text sizes the alert time goes under the bus,
        // so the destination does not break mid-word (same as the stop sheet).
        let detailLayout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: Space.xs))
            : AnyLayout(HStackLayout(spacing: Space.sm))

        return HStack(spacing: Space.md) {
            RouteIdentityBadge(shortName: item.arrival.routeShortName, colorHex: item.arrival.routeColor, compact: true)
                .frame(minWidth: badgeColumn, alignment: .leading)
            detailLayout {
                VStack(alignment: .leading, spacing: Space.xxs) {
                    Text(item.arrival.destinationDisplayName)
                        .font(.body)
                    Text("Bus at \(item.arrival.arrivalTime.formatted(date: .omitted, time: .shortened))")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if !typeSize.isAccessibilitySize { Spacer(minLength: Space.sm) }
                HStack(spacing: Space.xs) {
                    Image(systemName: "bell")
                    Text(item.alertTime, format: .dateTime.hour().minute())
                        .monospacedDigit()
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color.primary)
                .fixedSize()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Route \(item.arrival.routeShortName), \(item.arrival.spokenDirection), bus at \(item.arrival.arrivalTime.formatted(date: .omitted, time: .shortened)), alert at \(item.alertTime.formatted(date: .omitted, time: .shortened))")
    }

    // MARK: - Data

    private struct UpcomingAlert: Identifiable {
        let arrival: Arrival
        let alertTime: Date
        var id: String { arrival.id }
    }

    /// Alerts still ahead: a bus whose alert time has passed sends nothing.
    private func upcomingAlerts(now: Date) -> [UpcomingAlert] {
        arrivals
            .filter { selectedRoutes.contains($0.routeId) }
            .map { UpcomingAlert(arrival: $0, alertTime: $0.arrivalTime.addingTimeInterval(-Double(advanceMinutes * 60))) }
            .filter { $0.alertTime > now }
            .prefix(3)
            .map { $0 }
    }

    private func loadExistingPreference() {
        if let preference = existingPreference {
            selectedRoutes = preference.enabledRouteIds
            advanceMinutes = preference.advanceMinutes
        } else {
            // A new alert covers every route; the rider removes the ones
            // they do not take.
            selectedRoutes = Set(servingRoutes.map(\.route_id))
            advanceMinutes = notificationService.defaultAdvanceMinutes
        }
    }

    private func loadArrivals() {
        Task {
            isLoadingArrivals = true
            if let group = dataSyncService.unifiedStop(for: stop.id) {
                arrivals = await dataSyncService.upcomingArrivals(at: group, perMember: 10)
            } else {
                arrivals = await dataSyncService.stopTimesService.getUpcomingArrivals(for: stop.id, maxArrivals: 10)
            }
            arrivals.sort { $0.arrivalTime < $1.arrivalTime }
            isLoadingArrivals = false
        }
    }

    private func saveAlert() async {
        isSaving = true
        defer { isSaving = false }

        if !notificationService.canScheduleNotifications {
            let granted = await notificationService.requestPermission()
            guard granted else {
                showingPermissionAlert = true
                return
            }
        }

        // Saving an alert is an explicit opt-in, including after the in-app
        // switch was turned off.
        notificationService.notificationsEnabled = true
        await notificationService.saveNotificationPreference(
            stopId: preferenceStopId,
            stopName: stop.name,
            enabledRouteIds: selectedRoutes,
            advanceMinutes: advanceMinutes
        )

        UINotificationFeedbackGenerator().notificationOccurred(.success)
        dismiss()
    }

    private func openAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }
}

#Preview {
    let stop = Stop(id: 45121, name: "Kirkwood Ave & Maple St", lat: 39.166595, lon: -86.542137)
    let servingRoutes = [
        Route(route_id: "1", route_short_name: "6", route_long_name: "Campus Shuttle", route_color: "80471C"),
        Route(route_id: "2", route_short_name: "3E", route_long_name: "3 East College Mall", route_color: "0066CC"),
        Route(route_id: "3", route_short_name: "9", route_long_name: "IU Campus Express", route_color: "FF9900")
    ]
    return StopNotificationConfigSheet(stop: stop, servingRoutes: servingRoutes)
        .environment(NotificationService())
        .environment(DataSyncService())
}
