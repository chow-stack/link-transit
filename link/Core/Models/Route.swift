import Foundation

struct Route: Codable, Identifiable, Sendable {
    let route_id: String
    let route_short_name: String
    let route_long_name: String
    let route_color: String?
    /// The agency that runs this route, such as "bt" or "iu"
    /// (`TransitAgency.id`). Data built before multi-agency support has no
    /// value, and those routes are Bloomington Transit.
    let agency_id: String
    
    var id: String { route_id }

    var agency: TransitAgency? { TransitAgency.agency(id: agency_id) }
    
    // Memberwise initializer
    init(
        route_id: String,
        route_short_name: String,
        route_long_name: String,
        route_color: String?,
        agency_id: String = TransitAgency.bloomingtonTransit.id
    ) {
        self.route_id = route_id
        self.route_short_name = route_short_name
        self.route_long_name = route_long_name
        self.route_color = route_color
        self.agency_id = agency_id
    }
    
    // Custom decoding to handle numbers as strings
    enum CodingKeys: String, CodingKey {
        case route_id, route_short_name, route_long_name, route_color, agency_id
    }
    
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        
        // Handle route_id as either String or Int
        if let idString = try? container.decode(String.self, forKey: .route_id) {
            route_id = idString
        } else if let idInt = try? container.decode(Int.self, forKey: .route_id) {
            route_id = String(idInt)
        } else {
            route_id = ""
        }
        
        // Handle route_short_name as either String or Int
        if let nameString = try? container.decode(String.self, forKey: .route_short_name) {
            route_short_name = nameString
        } else if let nameInt = try? container.decode(Int.self, forKey: .route_short_name) {
            route_short_name = String(nameInt)
        } else {
            route_short_name = ""
        }
        
        route_long_name = try container.decode(String.self, forKey: .route_long_name)
        route_color = try? container.decode(String.self, forKey: .route_color)
        agency_id = (try? container.decode(String.self, forKey: .agency_id))
            ?? TransitAgency.bloomingtonTransit.id
    }
}
