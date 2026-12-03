import Foundation
import SwiftProtobuf

/// Service for fetching and parsing GTFS-realtime Protocol Buffer feeds
actor GTFSRealtimeService {
    static let shared = GTFSRealtimeService()
    
    private let session: URLSession
    /// Last good snapshot and in-flight request, per agency (`TransitAgency.id`).
    private var cachedVehicles: [String: (data: VehicleFeedSnapshot, timestamp: Date)] = [:]
    private var inFlightFetches: [String: Task<VehicleFeedSnapshot, Error>] = [:]
    private let cacheTimeout: TimeInterval = 3.0 // Shorter than 5s refresh to ensure fresh data
    
    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = APIConfig.requestTimeout
        config.timeoutIntervalForResource = APIConfig.resourceTimeout
        config.waitsForConnectivity = false // Don't wait - fail fast and retry instead
        // Realtime feeds change every ~30s and send no cache headers. Always go
        // to the server so a heuristic cache hit never serves old positions.
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.allowsCellularAccess = true
        config.allowsConstrainedNetworkAccess = true
        config.allowsExpensiveNetworkAccess = true
        
        self.session = URLSession(configuration: config)
    }
    
    /// Fetch one agency's real-time vehicle positions from its GTFS-realtime .pb feed.
    /// IDs in the result are already mapped with the agency's `AgencyIDMapper`.
    /// Returns cached data on timeout/error if available. A cached snapshot keeps
    /// its original server clock and feed time, so callers can still age it.
    func fetchVehicles(for agency: TransitAgency, forceRefresh: Bool = false) async throws -> VehicleFeedSnapshot {
        // Check cache first
        if !forceRefresh,
           let cached = cachedVehicles[agency.id],
           Date().timeIntervalSince(cached.timestamp) < cacheTimeout {
            return cached.data
        }
        
        let fetchTask: Task<VehicleFeedSnapshot, Error>
        if let inFlightFetch = inFlightFetches[agency.id] {
            fetchTask = inFlightFetch
        } else {
            let newTask = Task { try await self.fetchAndParseVehiclePositions(for: agency) }
            inFlightFetches[agency.id] = newTask
            fetchTask = newTask
        }

        do {
            let snapshot = try await fetchTask.value
            inFlightFetches[agency.id] = nil
            
            // Update cache only if we got data
            if !snapshot.vehicles.isEmpty {
                cachedVehicles[agency.id] = (snapshot, Date())
            } else if let cached = cachedVehicles[agency.id] {
                // An empty feed can be a short glitch, so keep the last vehicles.
                // Pair them with the new server clock and feed time: their own
                // timestamps then age, and they leave the map after the
                // ghost-bus limit if the feed stays empty.
                print("⚠️ Received empty vehicle list, using cached data")
                return VehicleFeedSnapshot(
                    agencyId: agency.id,
                    vehicles: cached.data.vehicles,
                    feedTimestamp: snapshot.feedTimestamp,
                    serverClock: snapshot.serverClock
                )
            }
            
            return snapshot
        } catch {
            inFlightFetches[agency.id] = nil
            // Check if error is cancellation (expected when tasks are cancelled)
            let isCancellation = (error as NSError).code == NSURLErrorCancelled
            
            // On error, return cached data if available as fallback
            if let cached = cachedVehicles[agency.id] {
                // Only log non-cancellation errors to reduce console noise
                if !isCancellation {
                    print("⚠️ \(agency.shortName) vehicle fetch failed: \(error.localizedDescription). Using cached data.")
                }
                return cached.data
            }
            
            throw error
        }
    }
    
    /// Fetch and parse vehicle positions from the Protocol Buffer feed
    /// Includes retry logic with exponential backoff and graceful timeout handling
    private func fetchAndParseVehiclePositions(for agency: TransitAgency) async throws -> VehicleFeedSnapshot {
        let url = agency.vehiclePositionsURL
        let ids = agency.idMapper
        
        var lastError: Error?
        
        // Retry up to maxRetries times
        for attempt in 0..<APIConfig.maxRetries {
            do {
                let (data, response) = try await session.data(from: url)
                
                guard let httpResponse = response as? HTTPURLResponse else {
                    throw NetworkError.noData
                }
                
                guard (200...299).contains(httpResponse.statusCode) else {
                    throw NetworkError.serverError(statusCode: httpResponse.statusCode)
                }
                
                let serverClock = ServerClockSample(response: httpResponse)
                let feedMessage = try TransitRealtime_FeedMessage(serializedBytes: data)
                let feedTimestamp: Date? = feedMessage.header.hasTimestamp
                    ? Date(timeIntervalSince1970: TimeInterval(feedMessage.header.timestamp))
                    : nil
                
                let vehicles = feedMessage.entity.compactMap { entity -> Vehicle? in
                    guard entity.hasVehicle else { return nil }
                    
                    let vehiclePos = entity.vehicle
                    guard vehiclePos.hasPosition else { return nil }
                    
                    let position = vehiclePos.position
                    
                    // Get route and trip information from trip descriptor
                    var routeId = ""
                    var tripId = ""
                    var serviceDateKey: String?
                    
                    if vehiclePos.hasTrip {
                        let trip = vehiclePos.trip
                        
                        // Get routeID if available
                        if trip.hasRouteID && !trip.routeID.isEmpty {
                            routeId = ids.stringID(trip.routeID)
                        }
                        
                        // Get tripID - we'll use this to look up route if routeID is missing
                        if trip.hasTripID && !trip.tripID.isEmpty {
                            tripId = ids.stringID(trip.tripID)
                        }

                        if trip.hasStartDate && !trip.startDate.isEmpty {
                            serviceDateKey = trip.startDate
                        }
                    }
                    
                    // Get vehicle ID. Namespaced too: two agencies can both have a bus "101".
                    let vehicleId = ids.stringID(
                        vehiclePos.hasVehicle && vehiclePos.vehicle.hasID
                            ? vehiclePos.vehicle.id
                            : entity.id
                    )
                    let vehicleLabel = vehiclePos.hasVehicle && vehiclePos.vehicle.hasLabel
                        ? vehiclePos.vehicle.label
                        : nil
                    let currentStopId = vehiclePos.hasStopID ? ids.stopID(vehiclePos.stopID) : nil
                    let currentStatus: VehicleProgressStatus = {
                        guard vehiclePos.hasCurrentStatus else { return .unknown }
                        switch vehiclePos.currentStatus {
                        case .incomingAt: return .incomingAt
                        case .stoppedAt: return .stoppedAt
                        case .inTransitTo: return .inTransitTo
                        }
                    }()
                    let updatedAt = vehiclePos.hasTimestamp
                        ? Date(timeIntervalSince1970: TimeInterval(vehiclePos.timestamp))
                        : (feedTimestamp ?? serverClock.serverDate)
                    
                    return Vehicle(
                        id: vehicleId,
                        routeId: routeId,
                        tripId: tripId,
                        routeName: routeId.isEmpty ? tripId : routeId, // Store tripId in name if no routeId
                        latitude: Double(position.latitude),
                        longitude: Double(position.longitude),
                        heading: position.hasBearing ? Double(position.bearing) : nil,
                        speed: position.hasSpeed ? Double(position.speed) : nil,
                        vehicleLabel: vehicleLabel,
                        currentStopSequence: vehiclePos.hasCurrentStopSequence
                            ? Int(vehiclePos.currentStopSequence)
                            : nil,
                        currentStopId: currentStopId,
                        currentStatus: currentStatus,
                        serviceDateKey: serviceDateKey,
                        lastUpdated: updatedAt
                    )
                }
                
                // Success - return vehicles
                return VehicleFeedSnapshot(
                    agencyId: agency.id,
                    vehicles: vehicles,
                    feedTimestamp: feedTimestamp,
                    serverClock: serverClock
                )
                
            } catch let error as URLError {
                lastError = error
                
                // Check if it's a timeout error
                let isTimeout = error.code == .timedOut || error.code == .networkConnectionLost
                
                // If it's the last attempt or not a timeout, throw the error
                if attempt == APIConfig.maxRetries - 1 || !isTimeout {
                    // For timeout on last attempt, return empty array gracefully
                    if isTimeout && attempt == APIConfig.maxRetries - 1 {
                        print("⚠️ \(agency.shortName) vehicle positions fetch timed out after \(APIConfig.maxRetries) attempts. Using empty array.")
                        throw NetworkError.timeout
                    }
                    throw NetworkError.networkError(error)
                }
                
                // Wait before retrying (exponential backoff)
                let delay = APIConfig.retryDelay * pow(2, Double(attempt))
                print("⚠️ Vehicle positions fetch failed (attempt \(attempt + 1)/\(APIConfig.maxRetries)): \(error.localizedDescription). Retrying in \(delay)s...")
                try? await Task.sleep(for: .seconds(delay))
                
            } catch let error as NetworkError {
                // Don't retry on non-network errors
                throw error
            } catch let error as SwiftProtobuf.BinaryDecodingError {
                // Don't retry on decoding errors
                throw NetworkError.decodingError(error)
            } catch {
                lastError = error
                // If it's the last attempt, throw the error
                if attempt == APIConfig.maxRetries - 1 {
                    throw NetworkError.networkError(error)
                }
                
                // Wait before retrying
                let delay = APIConfig.retryDelay * pow(2, Double(attempt))
                print("⚠️ Vehicle positions fetch failed (attempt \(attempt + 1)/\(APIConfig.maxRetries)): \(error.localizedDescription). Retrying in \(delay)s...")
                try? await Task.sleep(for: .seconds(delay))
            }
        }
        
        // Should never reach here, but handle gracefully
        if let lastError = lastError {
            throw NetworkError.networkError(lastError)
        }
        throw NetworkError.noData
    }
    
    /// Clear cache
    func clearCache() {
        cachedVehicles = [:]
    }
}

/// One agency's decoded vehicle-positions feed, with the clocks needed to age it.
struct VehicleFeedSnapshot: Sendable {
    /// `TransitAgency.id` of the feed.
    let agencyId: String
    let vehicles: [Vehicle]
    /// The feed header timestamp: when the publisher built the file.
    let feedTimestamp: Date?
    /// The server's clock when this response arrived.
    let serverClock: ServerClockSample
}
