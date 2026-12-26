import Foundation

/// One metadata index per library snapshot. DailyMix shuffles the queue, not
/// the capture times used to find the neighbours of the current card.
struct NearbyIndex: Sendable {
    private static let localWindow: TimeInterval = 15 * 60
    private static let copyWindow: TimeInterval = 3 * 60 * 60
    private static let candidateLimit = 12

    private var photos: [Shot] = []
    private var screens: [Shot] = []
    private var series: [String: [Shot]] = [:]

    init(_ shots: [Shot]) {
        for shot in shots.sorted(by: Self.earlier) {
            if !shot.isScreenshot, let key = shot.burstID, !key.isEmpty {
                series[key, default: []].append(shot)
            }
            guard shot.date != nil else { continue }
            if shot.isScreenshot { screens.append(shot) }
            else { photos.append(shot) }
        }
    }

    private static func earlier(_ a: Shot, _ b: Shot) -> Bool {
        let lhs = a.date ?? .distantFuture, rhs = b.date ?? .distantFuture
        return lhs == rhs ? a.id < b.id : lhs < rhs
    }

    private static func gap(_ a: Shot, _ b: Shot) -> TimeInterval {
        guard let lhs = a.date, let rhs = b.date else { return .infinity }
        return abs(lhs.timeIntervalSince(rhs))
    }

    /// Time and size are only a search prior. Even frames in a known series
    /// must pass a visual check against the actual card.
    private static func threshold(_ a: Shot, _ b: Shot) -> Double? {
        guard a.id != b.id, a.isScreenshot == b.isScreenshot else { return nil }
        if !a.isScreenshot, let key = a.burstID, !key.isEmpty, key == b.burstID { return 0.80 }
        let seconds = gap(a, b)
        let sameSize = a.pixelWidth > 0 && a.pixelHeight > 0 &&
            a.pixelWidth == b.pixelWidth && a.pixelHeight == b.pixelHeight
        if a.isScreenshot {
            // Similar layouts can contain very different messages or receipts.
            return seconds <= localWindow && sameSize ? 0.985 : nil
        }
        if seconds <= 30 { return 0.80 }
        if seconds <= localWindow { return 0.91 }
        return seconds <= copyWindow && sameSize ? 0.985 : nil
    }

    func candidates(for shot: Shot, excluding: Set<String>) -> [Shot] {
        var result: [Shot] = []
        var seen = Set<String>()

        func collect(_ row: [Shot], inSeries: Bool) {
            var lower = 0, upper = row.count
            while lower < upper {
                let mid = (lower + upper) / 2
                if Self.earlier(row[mid], shot) { lower = mid + 1 }
                else { upper = mid }
            }

            // Merge neighbours before/after the card by elapsed time. Bound
            // work even for a large import with identical timestamps and
            // thousands of reviewed IDs. Only two long-range previews at most.
            var left = lower - 1, right = lower
            var distant = 0
            for step in 0..<128 {
                guard result.count < Self.candidateLimit, left >= 0 || right < row.count else { break }
                let before = left >= 0 ? Self.gap(shot, row[left]) : .infinity
                let after = right < row.count ? Self.gap(shot, row[right]) : .infinity
                let takeLeft = left >= 0 && (right == row.count || before < after ||
                    (before == after && step.isMultiple(of: 2)))
                let item = row[takeLeft ? left : right]
                if takeLeft { left -= 1 } else { right += 1 }
                let seconds = min(before, after)
                if !inSeries, seconds > Self.copyWindow { break }
                guard !excluding.contains(item.id), !seen.contains(item.id),
                      Self.threshold(shot, item) != nil else { continue }
                seen.insert(item.id)
                result.append(item)
                if !inSeries, seconds > Self.localWindow {
                    distant += 1
                    if distant == 2 { break }
                }
            }
        }

        if !shot.isScreenshot, let key = shot.burstID, let row = series[key] {
            collect(row, inSeries: true)
        }
        if shot.date != nil { collect(shot.isScreenshot ? screens : photos, inSeries: false) }
        return result
    }

    /// Pairwise to the anchor only: A ≈ B and B ≈ C never admits C on its own.
    static func group(for shot: Shot, scored: [(Shot, Double)]) -> [Shot] {
        let matches = scored.filter { item, score in
            guard let required = threshold(shot, item) else { return false }
            return score >= required && score <= 1
        }.sorted { a, b in
            if a.1 != b.1 { return a.1 > b.1 }
            let lhs = gap(shot, a.0), rhs = gap(shot, b.0)
            return lhs == rhs ? earlier(a.0, b.0) : lhs < rhs
        }
        guard !matches.isEmpty else { return [] }
        var result = [shot]
        var seen = Set<String>()
        for (item, _) in matches where seen.insert(item.id).inserted {
            result.append(item)
            if result.count == 8 { break }
        }
        return result
    }
}
