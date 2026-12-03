import SwiftUI
import CoreLocation

/// The first-run welcome: one screen, one tap.
///
/// A new rider is often at a stop with a bus on the way, so the guide stays
/// out of their way. It says what Link does (IU Campus Bus and Bloomington
/// Transit in one place), explains the location prompt that comes next, and
/// opens the map. Notifications are asked for later, when the rider saves
/// their first alert. Bus data loads behind this screen (`AppRootView`).
struct OnboardingView: View {
    @Environment(LocationManager.self) private var locationManager
    @Environment(OnboardingStore.self) private var onboardingStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var isVisible = false

    var body: some View {
        GeometryReader { geometry in
            let compactHeight = geometry.size.height < 700
            // The art is a welcome, not content: it gives way to text on
            // small screens and at accessibility text sizes.
            let showsArtwork = !typeSize.isAccessibilitySize && geometry.size.height >= 640
            let artworkHeight = min(compactHeight ? 150 : 210, geometry.size.height * 0.24)

            ScrollView {
                VStack(spacing: compactHeight ? Space.xl : Space.xxxl) {
                    if showsArtwork {
                        Image("OnboardingWelcome")
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 420, maxHeight: artworkHeight)
                            .accessibilityHidden(true)
                            .padding(.top, compactHeight ? Space.lg : Space.xxxl)
                    }

                    VStack(spacing: Space.md) {
                        Text("Welcome to Link")
                            .scaledFont(size: compactHeight ? 30 : 34, weight: .bold, design: .rounded, relativeTo: .largeTitle)
                            .multilineTextAlignment(.center)
                            .accessibilityAddTraits(.isHeader)

                        Text("IU Campus Bus and Bloomington Transit, live in one app.")
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 340)
                    }
                    .padding(.top, showsArtwork ? 0 : Space.xxxl)

                    VStack(alignment: .leading, spacing: compactHeight ? Space.lg : Space.xxl) {
                        FeatureRow(
                            systemImage: "bus.fill",
                            title: "Live buses",
                            message: "Watch every IU and BT bus move on the map."
                        )
                        FeatureRow(
                            systemImage: "clock.fill",
                            title: "Next arrivals",
                            message: "Tap a stop to see when the next bus comes."
                        )
                        FeatureRow(
                            systemImage: "bell.badge.fill",
                            title: "Leave on time",
                            message: "Set an alert, and Link tells you before your bus gets close."
                        )
                    }
                    .frame(maxWidth: 420, alignment: .leading)
                }
                .padding(.horizontal, Space.xxxl)
                .padding(.bottom, Space.xl)
                .frame(maxWidth: .infinity)
                .opacity(isVisible ? 1 : 0)
                .offset(y: isVisible || reduceMotion ? 0 : 12)
            }
            .scrollBounceBehavior(.basedOnSize)
            .safeAreaInset(edge: .bottom) {
                footer
            }
        }
        .background(Color.canvas.ignoresSafeArea())
        .onAppear {
            withAnimation(reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.85)) {
                isVisible = true
            }
        }
    }

    private var footer: some View {
        VStack(spacing: Space.lg) {
            if asksForLocation {
                Label {
                    Text("Next, Link asks for your location so the map opens on the stops near you.")
                } icon: {
                    Image(systemName: "location.fill")
                        .foregroundStyle(Color.brand)
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 420, alignment: .leading)
            }

            Button(action: finish) {
                Text("Continue")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: 420, minHeight: 50)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.roundedRectangle(radius: 14))
            .tint(Color.brand)
        }
        .padding(.horizontal, Space.xxxl)
        .padding(.top, Space.md)
        .padding(.bottom, Space.sm)
        .background(Color.canvas)
    }

    private var asksForLocation: Bool {
        locationManager.authorizationStatus == .notDetermined
    }

    /// Opens the map. On first run iOS shows its location prompt over the
    /// map, so the rider sees where the answer applies, and either answer
    /// keeps them on the map.
    private func finish() {
        if asksForLocation {
            locationManager.requestPermission()
        }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.35)) {
            onboardingStore.complete()
        }
    }
}

/// One thing Link does: a symbol, a short title, and one sentence.
private struct FeatureRow: View {
    let systemImage: String
    let title: String
    let message: String

    @ScaledMetric(relativeTo: .title2) private var iconWidth: CGFloat = 36

    var body: some View {
        HStack(alignment: .top, spacing: Space.lg) {
            Image(systemName: systemImage)
                .font(.title2)
                .foregroundStyle(Color.brand)
                .frame(width: iconWidth)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Space.xxs) {
                Text(title)
                    .font(.headline)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    OnboardingView()
        .environment(LocationManager())
        .environment(OnboardingStore(defaults: UserDefaults(suiteName: "OnboardingPreview")!))
}
