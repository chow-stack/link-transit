import SwiftUI

/// Main container view managing tab-based navigation
struct MainContainerView: View {
    @Environment(NotificationService.self) private var notificationService
    @Environment(DataSyncService.self) private var dataSyncService
    @State private var selectedTab: MainTab = .map
    @State private var mapNavigationService = MapNavigationService()
    
    enum MainTab {
        case map
        case routes
        case favorites
        case notifications
        case settings
    }

    var body: some View {
        // The system tab bar: Liquid Glass on iOS 26, the standard bar before.
        // TabView keeps each tab alive, so the map camera and navigation
        // state survive tab changes.
        TabView(selection: $selectedTab) {
            ContentView(selectedTab: $selectedTab)
                .environment(mapNavigationService)
                .tabItem { Label("Map", systemImage: "map") }
                .tag(MainTab.map)

            // Which routes show on the map, and favorite routes. Next to the
            // map because riders switch between the two most.
            RoutesView()
                .tabItem { Label("Routes", systemImage: "point.topleft.down.to.point.bottomright.curvepath") }
                .tag(MainTab.routes)

            FavoritesView()
                .environment(mapNavigationService)
                .tabItem { Label("Favorites", systemImage: "heart") }
                .tag(MainTab.favorites)

            NotificationsManagementView()
                .environment(mapNavigationService)
                .tabItem { Label("Notifications", systemImage: "bell") }
                .tag(MainTab.notifications)

            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
                .tag(MainTab.settings)
        }
        .onAppear {
            // Set up tab switching callback for navigation service
            mapNavigationService.switchToMapTab = {
                selectedTab = .map
            }
            openPendingNotificationIfPossible()
        }
        .onChange(of: notificationService.pendingNavigationStopId) { _, _ in
            openPendingNotificationIfPossible()
        }
        .onChange(of: dataSyncService.isStaticDataReady) { _, _ in
            openPendingNotificationIfPossible()
        }
    }

    private func openPendingNotificationIfPossible() {
        guard let stopId = notificationService.pendingNavigationStopId,
              let stop = dataSyncService.stops.first(where: { $0.id == stopId }) else {
            return
        }

        _ = notificationService.consumePendingNavigationStopId()
        mapNavigationService.requestNavigation(to: stop)
    }
}

#Preview {
    MainContainerView()
        .environment(LocationManager())
        .environment(DataSyncService())
        .environment(RouteFilterStore())
        .environment(FavoriteStore())
        .environment(NotificationService())
        .environment(AlertsService())
        .environment(ThemePreference())
}
