import Foundation

/// Service for fetching real-time transit data directly from GTFS-realtime Protocol Buffer feeds
actor RealtimeService {
    static let shared = RealtimeService()
    
    private let gtfsService: GTFSRealtimeService
    
    private init() {
        self.gtfsService = GTFSRealtimeService.shared
    }
    
    /// Fetch one agency's real-time vehicle positions with caching
    func fetchVehicles(for agency: TransitAgency, forceRefresh: Bool = false) async throws -> VehicleFeedSnapshot {
        // Delegate to GTFS-realtime service which handles caching
        return try await gtfsService.fetchVehicles(for: agency, forceRefresh: forceRefresh)
    }
    
    /// Check if service is available (always true for direct GTFS-RT feeds)
    func isServiceAvailable() -> Bool {
        true
    }
    
    /// Clear cache
    func clearCache() async {
        await gtfsService.clearCache()
    }
}

