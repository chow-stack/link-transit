import SwiftUI
import CoreLocation

/// Settings view for app preferences and info
struct SettingsView: View {
    @Environment(NotificationService.self) private var notificationService
    @Environment(ThemePreference.self) private var themePreference
    @Environment(MapAppPreference.self) private var mapAppPreference
    @Environment(LocationManager.self) private var locationManager
    @Environment(OnboardingStore.self) private var onboardingStore
    
    var body: some View {
        @Bindable var themePreference = themePreference
        @Bindable var mapAppPreference = mapAppPreference

        NavigationStack {
            Form {
                Section {
                    Picker(selection: $themePreference.colorScheme) {
                        Text("System").tag(ColorScheme?.none)
                        Text("Light").tag(ColorScheme?.some(.light))
                        Text("Dark").tag(ColorScheme?.some(.dark))
                    } label: {
                        Label("Appearance", systemImage: appearanceSymbol)
                    }

                    Picker(selection: $mapAppPreference.selectedApp) {
                        ForEach(PreferredMapApp.allCases) { app in
                            Text(app.displayName).tag(app)
                        }
                    } label: {
                        Label("Directions", systemImage: "map")
                    }
                } footer: {
                    Text("Choose the app that opens when you ask for directions.")
                }

                Section {
                    // Ask in context when the rider has not chosen yet;
                    // otherwise open iOS Settings, the only place a
                    // decision can change.
                    statusRow(
                        "Location",
                        systemImage: locationManager.isAuthorized ? "location" : "location.slash",
                        status: locationStatusText,
                        action: configureLocation
                    )
                    statusRow(
                        "Notifications",
                        systemImage: notificationService.authorizationStatus == .authorized ? "bell" : "bell.slash",
                        status: notificationStatusText,
                        action: configureNotifications
                    )
                } header: {
                    Text("Permissions")
                } footer: {
                    Text("Location shows buses near you. Notifications tell you when a bus is close to your stop.")
                }

                Section {
                    NavigationLink {
                        PrivacyPolicyView()
                    } label: {
                        Label("Privacy Policy", systemImage: "hand.raised")
                    }

                    Button(action: requestAppReview) {
                        RowLabel("Rate Link", systemImage: "star")
                    }

                    Button {
                        onboardingStore.reset()
                    } label: {
                        RowLabel("View App Guide", systemImage: "sparkles")
                    }

                    LabeledContent {
                        Text(appVersion)
                    } label: {
                        Label("Version", systemImage: "info.circle")
                    }
                } header: {
                    Text("About")
                } footer: {
                    // Required so riders do not take Link for an official agency app.
                    Text("Link is an independent app. It is not affiliated with or endorsed by Bloomington Transit or Indiana University. Bus data comes from their public feeds, and times can change without notice.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.large)
        }
        .onAppear {
            // Refresh in case the rider changed a permission in iOS Settings.
            Task {
                await notificationService.checkAuthorizationStatus()
            }
        }
    }

    // MARK: - Rows

    /// A permission row: name on the left, its state on the right.
    private func statusRow(
        _ title: String,
        systemImage: String,
        status: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            LabeledContent {
                Text(status)
            } label: {
                RowLabel(title, systemImage: systemImage)
            }
        }
    }

    private var appearanceSymbol: String {
        switch themePreference.colorScheme {
        case .dark: "moon"
        case .light: "sun.max"
        default: "circle.lefthalf.filled"
        }
    }

    // MARK: - Computed Properties
    
    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
        return build.map { "\(version) (\($0))" } ?? version
    }
    
    private var notificationStatusText: String {
        switch notificationService.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return "On"
        case .denied:
            return "Off"
        case .notDetermined:
            return "Turn On"
        @unknown default:
            return "Unknown"
        }
    }

    private var locationStatusText: String {
        switch locationManager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: return "On"
        case .denied: return "Off"
        case .restricted: return "Restricted"
        case .notDetermined: return "Turn On"
        @unknown default: return "Unknown"
        }
    }
    
    // MARK: - Actions
    
    private func requestAppReview() {
        AppReviewService.requestInAppReview()
    }
    
    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url)
        }
    }

    private func configureLocation() {
        if locationManager.authorizationStatus == .notDetermined {
            locationManager.requestPermission()
        } else if locationManager.isAuthorized {
            locationManager.startUpdatingLocation()
            locationManager.startUpdatingHeading()
        } else {
            openSettings()
        }
    }

    private func configureNotifications() {
        if notificationService.authorizationStatus == .notDetermined {
            Task {
                _ = await notificationService.requestPermission()
            }
        } else {
            openSettings()
        }
    }
}

/// A row label inside a Button: plain text like a Settings row, with the
/// icon in the tint. Without this, a Button colors its whole label blue.
private struct RowLabel: View {
    let title: String
    let systemImage: String

    init(_ title: String, systemImage: String) {
        self.title = title
        self.systemImage = systemImage
    }

    var body: some View {
        Label {
            Text(title).foregroundStyle(Color.primary)
        } icon: {
            Image(systemName: systemImage).foregroundStyle(.tint)
        }
    }
}

#Preview {
    SettingsView()
        .environment(NotificationService())
        .environment(ThemePreference())
        .environment(MapAppPreference(defaults: UserDefaults(suiteName: "SettingsMapPreview")!))
        .environment(LocationManager())
        .environment(OnboardingStore(defaults: UserDefaults(suiteName: "SettingsPreview")!))
}
