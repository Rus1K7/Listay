import Foundation

// Standalone executable. Compile with ReviewDeck.swift and DailyMix.swift.
@main
struct MixTests {
    static func main() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 10_800)!
        func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 12) -> Date {
            cal.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
        }
        let today = date(2026, 12, 26, 22)
        let tomorrow = date(2026, 12, 27, 0)
        func arrange(_ shots: [Shot], at now: Date = today) -> [Shot] {
            DailyMix.arrange(shots, now: now, calendar: cal)
        }
        func verify(_ shots: [Shot]) {
            let result = arrange(shots)
            precondition(result.count == shots.count)
            precondition(Set(result.map(\.id)) == Set(shots.map(\.id)))
            precondition(result == arrange(shots.reversed(), at: date(2026, 12, 26, 0)))
        }

        verify([])
        let tiny = [
            Shot(id: "undated", date: nil),
            Shot(id: "screen", date: nil, isScreenshot: true),
            Shot(id: "holiday", date: date(2024, 12, 26)),
            Shot(id: "regular", date: date(2024, 10, 4))
        ]
        for mask in 1..<16 {
            let subset = tiny.indices.compactMap { mask & (1 << $0) != 0 ? tiny[$0] : nil }
            verify(subset)
            let result = arrange(subset)
            if mask & 4 != 0 { precondition(result.first?.id == "holiday") }
        }

        let photos = (0..<48).map { i in
            Shot(id: "photo-\(i)", date: date(2018 + i % 4, (i / 4) % 4 + 1, 3))
        }
        let result = arrange(photos)
        precondition(Set(result.prefix(16).compactMap(\.date)).count == 16)
        precondition(Set(result.prefix(4).map { cal.component(.year, from: $0.date!) }).count == 4)
        precondition(result.first != arrange(photos, at: tomorrow).first)
        let screens = (0..<20).map { Shot(id: "s-\($0)", date: nil, isScreenshot: true) }
        let memories = (0..<20).map { Shot(id: "m-\($0)", date: date(2020 + $0 % 4, 12, 26, 0)) }
        verify(photos)
        verify(memories)
        verify(screens)
        let mixed = photos + screens + memories
        verify(mixed)
        let output = arrange(mixed)
        for i in 0..<80 {
            precondition(output[i].isScreenshot == (i % 5 == 3))
            precondition(output[i].id.hasPrefix("m-") == (i % 5 == 0))
        }
        let leap = Shot(id: "leap", date: date(2020, 2, 29))
        precondition(arrange(photos + [leap], at: date(2024, 2, 29)).first == leap)
        var eastern = cal
        eastern.timeZone = TimeZone(identifier: "America/New_York")!
        for (month, day) in [(3, 8), (11, 1)] {
            func order(_ d: Int, _ h: Int) -> [Shot] {
                let t = eastern.date(from: DateComponents(year: 2026, month: month, day: d, hour: h))!
                return DailyMix.arrange(screens, now: t, calendar: eastern)
            }
            precondition(order(day, 0) == order(day, 23))
            precondition(order(day, 23).first != order(day + 1, 0).first)
        }

        // Reload each intermediate decision, then test a very uneven 50k-item library.
        var deck = ReviewDeck(output)
        for i in output.indices {
            precondition(deck.choose(i % 3 == 0 ? .mark : .keep, for: output[i].id))
            let reloaded = ReviewDeck(arrange(mixed.reversed()), record: deck.record)
            precondition(reloaded.current == deck.current && reloaded.next == deck.next)
        }
        let large = (0..<50_000).map { i in
            Shot(id: "large-\(i)", date: i < 40_000 ? today : today.addingTimeInterval(-Double(i) * 86_400))
        }
        let start = Date()
        let ordered = arrange(large)
        let duration = Date().timeIntervalSince(start)
        precondition(ordered.count == large.count && Set(ordered.map(\.id)) == Set(large.map(\.id)))
        for remaining in 0...4 {
            let seen = ProgressRecord(kept: Set(ordered.dropLast(remaining).map(\.id)))
            let lastFew = ReviewDeck(ordered, record: seen)
            precondition(lastFew.current == ordered.suffix(remaining).first)
            precondition(lastFew.next == ordered.suffix(remaining).dropFirst().first)
            precondition(lastFew.total - lastFew.reviewed == remaining)
        }
        print("OK — tiny, mixed, day rollover, local dates, resumed deck. 50k items in \(duration) s.")
    }
}
