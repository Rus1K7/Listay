import Foundation

// Standalone executable. Compile with ReviewDeck.swift and NearbyIndex.swift.
@main
struct NearbyIndexTests {
    static func main() {
        let t = Date(timeIntervalSince1970: 1_767_225_599)
        func photo(_ id: String, _ seconds: Double?, screen: Bool = false,
                   burst: String? = nil, width: Int = 1400) -> Shot {
            Shot(id: id, date: seconds.map { t.addingTimeInterval($0) },
                 isScreenshot: screen, burstID: burst, pixelWidth: width, pixelHeight: 1800)
        }
        let card = photo("anchor", 0)
        func ids(_ shots: [Shot]) -> [String] { shots.map(\.id) }
        func accepts(_ other: Shot, _ score: Double, for source: Shot = card) -> Bool {
            NearbyIndex.group(for: source, scored: [(other, score)]) == [source, other]
        }

        let before = photo("before", -13), after = photo("after", 2)
        let excluded = photo("basket", 0.1)
        let screenshot = photo("screen", 1, screen: true)
        let missing = photo("undated", nil)
        let library = [after, missing, card, excluded, screenshot, before, card, after]
        for order in [library, library.reversed().map { $0 }] {
            let index = NearbyIndex(order)
            precondition(index.candidates(for: card, excluding: [excluded.id]) == [after, before])
            precondition(index.candidates(for: missing, excluding: []).isEmpty)
            precondition(index.candidates(for: screenshot, excluding: []).isEmpty)
            precondition(index.candidates(for: card, excluding: Set(ids(library))).isEmpty)
        }
        precondition(NearbyIndex([]).candidates(for: card, excluding: []).isEmpty)
        precondition(!accepts(card, 1))
        precondition(!accepts(screenshot, 1))
        precondition(!accepts(missing, 1))
        precondition(!accepts(before, .nan) && !accepts(before, .infinity) && !accepts(before, 1.1))
        for (seconds, minimum) in [(0.0, 0.8), (-30, 0.8), (30.01, 0.91),
                                   (-900, 0.91), (901, 0.985), (10800, 0.985)] {
            let other = photo("x", seconds)
            precondition(accepts(other, minimum))
            precondition(!accepts(other, minimum.nextDown))
        }
        precondition(!accepts(photo("later", 10801), 1))
        precondition(!accepts(photo("resized", 1000, width: 1401), 1))
        precondition(accepts(photo("cropped", 1, width: 1200), 0.80))
        let copy = photo("copy", 10, screen: true)
        precondition(accepts(copy, 0.985, for: screenshot))
        precondition(!accepts(copy, 0.984, for: screenshot))
        precondition(!accepts(photo("other-size", 2, screen: true, width: 800), 1, for: screenshot))
        precondition(!accepts(photo("late-screen", 902, screen: true), 1, for: screenshot))

        // An explicitly known series outranks a busier event. Missing dates
        // alone never join unrelated imports. Similarity is still required.
        let a = photo("a", 0, burst: "series")
        let b = photo("b", 50, burst: "series")
        let c = photo("c", nil, burst: "series")
        let d = photo("d", nil, burst: "other")
        let busy = (1...35).map { photo("quick-\($0)", Double($0)) }
        let series = NearbyIndex([a, b, c, d] + busy)
        precondition(series.candidates(for: c, excluding: []) == [b, a])
        precondition(series.candidates(for: a, excluding: []).prefix(2) == [b, c][...])
        precondition(series.candidates(for: a, excluding: [c.id]).count == 12)
        precondition(accepts(b, 0.80, for: a) && !accepts(c, 0.79, for: a))

        let far = (1...8).map { photo("far-\($0)", Double($0 * 1000)) }
        let spread = NearbyIndex(far + [before, after]).candidates(for: card, excluding: [])
        precondition(spread == [after, before, far[0], far[1]])
        let nearby = (-100...100).map { photo("n\($0)", Double($0)) }
        let selection = NearbyIndex(nearby).candidates(for: nearby[100], excluding: [])
        precondition(selection.count == 12)
        precondition(Set(selection.map(\.id)) == Set(ids(Array(nearby[94...106]))).subtracting(["n0"]))
        var scored: [(Shot, Double)] = nearby.map { ($0, 0.93) }
        scored += [(after, 0.99), (after, 0.99), (card, 1), (before, 0.95)]
        let group = NearbyIndex.group(for: card, scored: scored)
        precondition(group.count == 8 && group.prefix(3) == [card, after, before][...])
        precondition(group == NearbyIndex.group(for: card, scored: scored.reversed()))
        precondition(Set(ids(group)).count == group.count)
        precondition(NearbyIndex.group(for: card, scored: [(before, 0.79)]).isEmpty)

        // Pathological import: 50k frames at one instant and 50k taken in
        // sequence. Rejected neighbours must not trigger unbounded rescans.
        let huge = (0..<100_000).map { i in photo("large-\(i)", Double(max(i - 50_000, 0))) }
        let start = Date()
        let index = NearbyIndex(huge.reversed())
        let elapsed = Date().timeIntervalSince(start)
        let hidden = Set(ids(huge))
        let lookup = Date()
        for i in stride(from: 0, to: huge.count, by: 73) {
            let selected = index.candidates(for: huge[i], excluding: [])
            precondition(selected.count == 12 && !selected.contains(huge[i]))
            precondition(index.candidates(for: huge[i], excluding: hidden).isEmpty)
        }
        let duration = Date().timeIntervalSince(lookup)
        print("OK — nearby index, boundaries, series, screenshots, exclusions, stable groups. 100k in \(elapsed) s, queries in \(duration) s.")
    }
}
