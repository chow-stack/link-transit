import Foundation

/// Short status lines about one agency's service, shared by the route filter
/// and the no-buses screen so both say the same thing.
enum AgencyServiceText {
    /// For example "Next service today at 5:30 PM", "Next service Monday at
    /// 7:00 AM" or "Next service Jan 12 at 7:00 AM".
    static func nextService(_ start: Date?, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let start else { return "No service scheduled in the next 60 days" }
        let time = start.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(start, inSameDayAs: now) {
            return "Next service today at \(time)"
        }
        let today = calendar.startOfDay(for: now)
        let startDay = calendar.startOfDay(for: start)
        let days = calendar.dateComponents([.day], from: today, to: startDay).day ?? 0
        if days == 1 {
            return "Next service tomorrow at \(time)"
        }
        if days < 7 {
            return "Next service \(start.formatted(.dateTime.weekday(.wide))) at \(time)"
        }
        return "Next service \(start.formatted(.dateTime.month(.abbreviated).day())) at \(time)"
    }
}
