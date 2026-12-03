import SwiftUI

struct AlertsBannerView: View {
    let alertsService: AlertsService
    let onTap: () -> Void
    let onDismiss: () -> Void
    
    /// Whether the banner is on screen. Decided once per new set of
    /// alerts, never while drawing: `shouldShowBanner()` records that the
    /// banner was shown, so calling it from `body` used up the one showing
    /// before any alerts had loaded.
    @State private var isShowing = false
    @State private var autoDismissTask: Task<Void, Never>?
    @State private var dragOffset: CGFloat = 0

    var body: some View {
        Group {
            if isShowing && hasActiveAlerts {
                bannerContent
                    .onAppear(perform: startAutoDismiss)
                    .onDisappear(perform: cancelAutoDismiss)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        // Only real alerts earn a banner. "No alerts" is not news; the
        // alerts control on the map already says it.
        .onChange(of: activeAlerts.map(\.id), initial: true) { _, ids in
            guard !ids.isEmpty else {
                isShowing = false
                return
            }
            if !isShowing && alertsService.shouldShowBanner() {
                withAnimation(.spring(response: 0.5, dampingFraction: 0.75)) {
                    isShowing = true
                }
            }
        }
    }

    // MARK: - Auto Dismiss Logic
    
    private func startAutoDismiss() {
        // Cancel any existing auto-dismiss task
        cancelAutoDismiss()
        
        // VoiceOver users need time to reach the banner; it stays until
        // they dismiss it. Everyone else gets 8 seconds, enough to read a
        // two-line headline while walking.
        guard !UIAccessibility.isVoiceOverRunning else { return }
        autoDismissTask = Task {
            try? await Task.sleep(for: .seconds(8))
            
            if !Task.isCancelled && isShowing {
                // No haptic: the rider did not touch anything.
                await MainActor.run { dismissBanner() }
            }
        }
    }
    
    /// Hides the banner and records these alerts as seen, so they do not
    /// come back until there is a new alert or a new day.
    private func dismissBanner() {
        withAnimation(.spring(response: 0.5, dampingFraction: 0.8)) {
            isShowing = false
        }
        
        // Call onDismiss after a short delay to allow animation to complete
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            onDismiss()
        }
    }
    
    private func cancelAutoDismiss() {
        autoDismissTask?.cancel()
        autoDismissTask = nil
    }
    
    private var bannerContent: some View {
        HStack(alignment: .center, spacing: Space.md) {
            Button(action: onTap) {
                HStack(alignment: .firstTextBaseline, spacing: Space.md) {
                    Image(systemName: topAlert?.level.icon ?? "exclamationmark.triangle.fill")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(topAlert?.level.color ?? Color.statusWarning)

                    VStack(alignment: .leading, spacing: Space.xxs) {
                        Text(topAlert?.headerText ?? "Service Alert")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color.primary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)

                        Text(subtitleText)
                            .font(.footnote)
                            .foregroundStyle(Color.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Shows all service alerts")

            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                cancelAutoDismiss()
                dismissBanner()
            } label: {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Color.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss")
        }
        .padding(.leading, Space.lg)
        .padding(.vertical, Space.xs)
        .floatingPanel()
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .offset(y: dragOffset)
        .gesture(
            DragGesture(minimumDistance: 10)
                .onChanged { value in
                    // Only an upward swipe dismisses.
                    if value.translation.height < 0 {
                        dragOffset = value.translation.height
                    }
                }
                .onEnded { value in
                    if value.translation.height < -50 {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        cancelAutoDismiss()
                        dismissBanner()
                    } else {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                            dragOffset = 0
                        }
                    }
                }
        )
    }

    // MARK: - Content

    private var activeAlerts: [Alert] {
        alertsService.alerts.filter(\.isActive).sortedBySeverity()
    }

    private var hasActiveAlerts: Bool { !activeAlerts.isEmpty }

    /// The banner leads with the most severe alert.
    private var topAlert: Alert? { activeAlerts.first }

    private var subtitleText: String {
        let others = activeAlerts.count - 1
        let agency = topAlert?.agency?.displayName
        switch (others, agency) {
        case (0, let agency?): return agency
        case (0, nil): return "Tap for details"
        case (let n, let agency?): return "\(agency) · \(n) more alert\(n == 1 ? "" : "s")"
        case (let n, nil): return "\(n) more alert\(n == 1 ? "" : "s")"
        }
    }
}

#Preview {
    VStack(spacing: 20) {
        // Preview with alerts
        AlertsBannerView(
            alertsService: {
                let service = AlertsService()
                // Mock alert data would go here
                return service
            }(),
            onTap: {},
            onDismiss: {}
        )
        
        Spacer()
    }
    .padding()
    .background(Color.black)
}

