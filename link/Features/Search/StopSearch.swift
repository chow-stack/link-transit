import Foundation

/// Finds stops by name. Works offline: it reads only the bundled stops.
///
/// Every word the rider types must start a word of the stop name, in any
/// order, ignoring case, accents and punctuation. "wells lib" matches
/// "Wells Library"; "kel" matches "Kelley School of Business (OUT)".
enum StopSearch {
    /// Stops whose name matches every typed word, best matches first.
    static func search(_ query: String, in stops: [Stop], limit: Int = 25) -> [Stop] {
        let tokens = words(query)
        guard !tokens.isEmpty else { return [] }
        let phrase = tokens.joined(separator: " ")

        var scored: [(stop: Stop, score: Int)] = []
        for stop in stops {
            let nameWords = words(stop.name)
            guard tokens.allSatisfy({ token in nameWords.contains { $0.hasPrefix(token) } }) else { continue }
            let name = nameWords.joined(separator: " ")
            let score: Int
            if name == phrase { score = 0 }
            else if name.hasPrefix(phrase) { score = 1 }
            else if name.contains(phrase) { score = 2 }
            else { score = 3 }
            scored.append((stop, score))
        }
        return scored
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score < rhs.score }
                return lhs.stop.name.localizedStandardCompare(rhs.stop.name) == .orderedAscending
            }
            .prefix(limit)
            .map(\.stop)
    }

    /// Close spellings, for the "no results" state. "wels librery" suggests
    /// "Wells Library". Each typed word is compared with the closest word of
    /// the stop name; stops that are close on average are returned.
    static func suggestions(_ query: String, in stops: [Stop], limit: Int = 5) -> [Stop] {
        let tokens = words(query).filter { $0.count >= 2 }
        guard !tokens.isEmpty else { return [] }

        var scored: [(stop: Stop, score: Double)] = []
        var seenNames = Set<String>()
        for stop in stops {
            let nameWords = words(stop.name)
            guard !nameWords.isEmpty else { continue }
            let total = tokens.reduce(0.0) { sum, token in
                sum + (nameWords.map { similarity(token, $0) }.max() ?? 0)
            }
            let score = total / Double(tokens.count)
            guard score >= 0.6 else { continue }
            scored.append((stop, score))
        }
        return scored
            .sorted { $0.score > $1.score }
            .filter { seenNames.insert($0.stop.name).inserted }
            .prefix(limit)
            .map(\.stop)
    }

    // MARK: - Text helpers

    /// Lowercased words without accents or punctuation.
    static func words(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    /// 1 for equal words, 0 for nothing in common. A typed word that starts
    /// the name word counts as equal, so short typing is not punished.
    static func similarity(_ typed: String, _ word: String) -> Double {
        if word.hasPrefix(typed) { return 1 }
        // Compare with the start of the word, so "librery" vs "library" is
        // one edit, not a penalty for the rest of a long word.
        let target = String(word.prefix(typed.count + 1))
        let distance = levenshtein(Array(typed), Array(target))
        let longest = max(typed.count, target.count)
        return longest == 0 ? 0 : 1 - Double(distance) / Double(longest)
    }

    private static func levenshtein(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        var current = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }
}
