import Foundation

/// Rebuild the same order for a given local day, then let ReviewDeck skip decided IDs.
/// Only uses metadata already fetched from PhotoKit.
enum DailyMix {
    private struct Day: Hashable {
        let year: Int
        let month: Int
        let day: Int

        init(_ date: Date?, _ calendar: Calendar) {
            let parts = date.map { calendar.dateComponents([.year, .month, .day], from: $0) }
            year = parts?.year ?? 0
            month = parts?.month ?? 0
            day = parts?.day ?? 0
        }

        func anniversary(of today: Day) -> Bool {
            year < today.year && month == today.month && day == today.day
        }
    }

    private typealias Piles = [Day: [Shot]]

    static func arrange(_ shots: [Shot], now: Date = Date(), calendar: Calendar = .current) -> [Shot] {
        guard shots.count > 1 else { return shots }
        let today = Day(now, calendar)
        // Change the order at local midnight, including on daylight-saving days.
        let localTime = now.timeIntervalSince1970 + Double(calendar.timeZone.secondsFromGMT(for: now))
        let offset = Int((localTime / 86_400).rounded(.down))
        var memories = Piles(), photos = Piles(), screens = Piles()
        for shot in shots {
            let day = Day(shot.date, calendar)
            if shot.isScreenshot {
                screens[day, default: []].append(shot)
            } else if day.anniversary(of: today) {
                memories[day, default: []].append(shot)
            } else {
                photos[day, default: []].append(shot)
            }
        }

        var previousYears = ordered(memories, offset: offset)[...]
        var ordinary = ordered(photos, offset: offset)[...]
        var screenshots = ordered(screens, offset: offset)[...]
        var result: [Shot] = []
        result.reserveCapacity(shots.count)

        // Prefer a memory first and a screenshot fourth. If a category runs
        // out, let the other categories fill the slot. Never truncate the deck.
        let screenFirst = shots.count < 5 && previousYears.isEmpty && offset % 2 == 0
        for position in shots.indices {
            let pick: Shot?
            switch position % 5 {
            case 0: pick = screenFirst ? screenshots.popFirst() : previousYears.popFirst()
            case 3: pick = screenshots.popFirst()
            default: pick = nil
            }
            if let shot = pick ?? ordinary.popFirst() ?? previousYears.popFirst() ?? screenshots.popFirst() {
                result.append(shot)
            }
        }
        return result
    }

    private static func ordered(_ piles: Piles, offset: Int) -> [Shot] {
        let years = Dictionary(grouping: piles.keys, by: \.year)
        let rows = rotate(years.keys.sorted(), by: offset).map { year in
            // Day of month before month spreads a year's photos across seasons.
            let days = (years[year] ?? []).sorted { ($0.day, $0.month) < ($1.day, $1.month) }
            return rotate(days, by: offset + year)
        }
        // Visit different years, then take one photo per date before coming
        // back for another from that day. Undated items form one extra pile.
        let dates = interleave(rows)
        let groups = dates.map { day in
            let items = (piles[day] ?? []).sorted { $0.id < $1.id }
            return rotate(items, by: offset + day.day)
        }
        return interleave(groups)
    }

    private static func rotate<T>(_ items: [T], by offset: Int) -> [T] {
        guard items.count > 1 else { return items }
        let start = ((offset % items.count) + items.count) % items.count
        return Array(items[start...] + items[..<start])
    }

    private static func interleave<T>(_ rows: [[T]]) -> [T] {
        guard rows.count != 1 else { return rows[0] }
        var output: [T] = []
        output.reserveCapacity(rows.reduce(0) { $0 + $1.count })
        var active = rows.indices.filter { !rows[$0].isEmpty }
        var column = 0
        // Retiring each exhausted row keeps work linear even for a very uneven library.
        while !active.isEmpty {
            for index in active { output.append(rows[index][column]) }
            column += 1
            active.removeAll { rows[$0].count == column }
        }
        return output
    }
}
