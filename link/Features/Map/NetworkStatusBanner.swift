import SwiftUI

/// The one notice under the map's top controls when live data is not live.
/// It shows at most one message, the most important first:
/// 1. no internet, 2. the live feed cannot be reached, 3. the feed is paused.
/// It sits below the controls, not over them, because these states can last
/// a long time. Live ETAs are hidden in all three, and stop sheets show
/// scheduled times instead.
struct MapStatusNotice: View {
    @Environment(NetworkMonitor.self) private var networkMonitor
    @Environment(DataSyncService.self) private var dataSyncService

    private enum Kind: Equatable {
        case noInternet, unreachable, paused
    }

    private var kind: Kind? {
        if !networkMonitor.isConnected { return .noInternet }
        if dataSyncService.isOffline { return .unreachable }
        if dataSyncService.isLiveFeedStale { return .paused }
        return nil
    }

    var body: some View {
        Group {
            if let kind {
                notice(kind)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: kind)
    }

    private func notice(_ kind: Kind) -> some View {
        HStack(spacing: Space.sm) {
            Image(systemName: symbol(kind))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(kind == .paused ? Color.statusWarning : Color.statusSevere)

            Text(message(kind))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .floatingPanel()
        .padding(.horizontal, Space.lg)
        .padding(.bottom, Space.xs)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Showing scheduled times until live data returns")
    }

    private func symbol(_ kind: Kind) -> String {
        switch kind {
        case .noInternet: "wifi.slash"
        case .unreachable: "exclamationmark.icloud"
        case .paused: "pause.circle.fill"
        }
    }

    private func message(_ kind: Kind) -> String {
        switch kind {
        case .noInternet:
            return "No internet · showing scheduled times"
        case .unreachable:
            return "Can't reach live bus data"
        case .paused:
            guard let age = dataSyncService.staleFeedAge else { return "Live data paused" }
            let minutes = Int(age / 60)
            if minutes >= 60 { return "Live data paused · updated over 1 hr ago" }
            return "Live data paused · updated \(minutes) min ago"
        }
    }
}
