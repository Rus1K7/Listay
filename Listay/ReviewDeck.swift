import Foundation

struct Shot: Identifiable, Equatable, Sendable {
    let id: String
    let date: Date?
    var sample: String? = nil
    var isScreenshot = false
    var modified: Date? = nil
    var burstID: String? = nil
    var pixelWidth = 0
    var pixelHeight = 0

    static let samples = ["village", "cat", "tram", "latte", "forest", "canoe"]
        .enumerated().map { index, name in
            Shot(id: "sample-\(index)", date: Date(timeIntervalSince1970: 1752321600 - Double([0, 372, 1040, 7, 717, 234][index] * 86400)), sample: name)
        }

    // A real, exact duplicate in the practice deck exercises the same matcher as the library.
    static let practice = samples + [
        Shot(id: "sample-copy", date: samples[0].date?.addingTimeInterval(2), sample: samples[0].sample)
    ]

    var context: String {
        if sample != nil { return "Демо" }
        if isScreenshot { return "Снимок экрана" }
        guard let date else { return "Из медиатеки" }
        let cal = Calendar.current
        let now = Date()
        if cal.component(.year, from: date) < cal.component(.year, from: now),
           cal.component(.month, from: date) == cal.component(.month, from: now),
           cal.component(.day, from: date) == cal.component(.day, from: now) {
            return "В этот день"
        }
        return "Подборка дня"
    }

    var caption: String {
        guard let date else { return "Без даты" }
        return date.formatted(Date.FormatStyle(date: .long, time: .omitted, locale: Locale(identifier: "ru_RU")))
    }

    var accessibleCaption: String {
        let kind = sample != nil ? "Пример" : (isScreenshot ? "Снимок экрана" : "Фотография")
        guard let date else { return "\(kind), без даты" }
        let timestamp = date.formatted(Date.FormatStyle(date: .long, time: .shortened, locale: Locale(identifier: "ru_RU")))
        return "\(kind), \(timestamp)"
    }
}

enum Choice: Equatable {
    case keep, mark, album

    static func intent(x: Double, y: Double) -> Choice? {
        if y > abs(x) * 1.25 { return .album }
        guard abs(x) > abs(y) * 1.25 else { return nil }
        return x > 0 ? .keep : .mark
    }

    static func swipe(x: Double, y: Double, width: Double) -> Choice? {
        guard width > 0, let direction = intent(x: x, y: y) else { return nil }
        let threshold = min(width * (direction == .album ? 0.235 : 0.25), 100)
        return (direction == .album ? y : abs(x)) >= threshold ? direction : nil
    }
}

struct AlbumPlacement: Equatable, Sendable {
    let albumID: String
    let name: String
    let added: Bool
}

struct Decision: Equatable, Sendable {
    let shot: Shot
    let choice: Choice
    let placement: AlbumPlacement?
    var peers: [Shot] = []
    var markedPeers: Set<String> = []

    var members: [Shot] { [shot] + peers }
    func marks(_ id: String) -> Bool { id == shot.id ? choice == .mark : markedPeers.contains(id) }
    var containsMarks: Bool { choice == .mark || !markedPeers.isEmpty }
}

struct ProgressRecord: Codable, Equatable, Sendable {
    var kept: Set<String> = []
    var marked: [String] = []

    // A read failure must not let the next swipe overwrite earlier decisions.
    static func read(from file: URL) -> ProgressRecord? {
        do {
            return try JSONDecoder().decode(Self.self, from: Data(contentsOf: file))
        } catch CocoaError.fileReadNoSuchFile {
            return Self()
        } catch {
            return nil
        }
    }
}

/// One immutable snapshot drives the grid, both counts and the confirmation.
/// The revision also distinguishes two visits with exactly the same contents.
struct BasketSelection: Equatable, Sendable {
    let all: [Shot]
    let recent: [Shot]
    let sessionOnly: Bool
    let revision: UUID

    init(all: [Shot], marks: Set<String>, sessionOnly: Bool, revision: UUID) {
        self.all = all
        recent = all.filter { marks.contains($0.id) }
        self.sessionOnly = sessionOnly
        self.revision = revision
    }

    var selected: [Shot] { sessionOnly ? recent : all }
    var ids: [String] { selected.map(\.id) }
}

/// This layer only manipulates local decisions. It has no access to the Photos library.
struct ReviewDeck: Sendable {
    private var waiting: [Shot] = []
    private var kept: Set<String> = []
    private var history: [Decision] = []
    // Includes completed deletions until the next library fetch retires the matching index.
    private(set) var decidedIDs = Set<String>()
    // Limited access can temporarily hide previously reviewed assets. Only the
    // persistence layer sees these IDs. They never enter a basket selection.
    private var unavailableKept: Set<String> = []
    private var unavailableMarks: Set<String> = []
    private var previousOrder: [String] = []
    var latest: Decision? { history.last }
    private(set) var basket: [Shot] = []

    var current: Shot? { waiting.last }
    var next: Shot? { waiting.dropLast().last }
    var canUndo: Bool { !history.isEmpty }
    var reviewed: Int { kept.count + basket.count }
    var total: Int { reviewed + waiting.count }
    var record: ProgressRecord { ProgressRecord(kept: kept, marked: basket.map(\.id)) }

    var persistenceRecord: ProgressRecord {
        let visible = record
        guard !unavailableKept.isEmpty || !unavailableMarks.isEmpty else { return visible }
        var pending = unavailableMarks.union(visible.marked)
        // Consume once in the saved order, then append newly marked visible shots.
        let retained = previousOrder.filter { pending.remove($0) != nil }
        return ProgressRecord(kept: kept.union(unavailableKept),
                              marked: retained + visible.marked.filter { pending.contains($0) })
    }

    init(_ shots: [Shot] = [], record: ProgressRecord = ProgressRecord(), limited: Bool = false) {
        // A missing identifier, revoked permission or changed album must never
        // transfer a decision to a different photo in the same position.
        var seen = Set<String>()
        let marked = Set(record.marked)
        var savedShots: [String: Shot] = [:]
        for shot in shots where seen.insert(shot.id).inserted {
            if record.kept.contains(shot.id) {
                kept.insert(shot.id)
            } else if marked.contains(shot.id) {
                savedShots[shot.id] = shot
            } else {
                waiting.append(shot)
            }
        }
        // A new daily mix must not reshuffle an existing basket or duplicate a corrupt ID.
        basket = record.marked.compactMap { savedShots.removeValue(forKey: $0) }
        if limited {
            unavailableKept = record.kept.subtracting(seen)
            unavailableMarks = marked.subtracting(seen).subtracting(record.kept)
            if !unavailableMarks.isEmpty { previousOrder = record.marked }
        }
        decidedIDs = kept.union(basket.map(\.id))
        waiting.reverse()
    }

    /// Keep a postponed queue intact on return, even if the fetch order changes.
    func containsSamePhotos(_ shots: [Shot]) -> Bool {
        guard shots.count == total else { return false }
        var byID: [String: Shot] = [:]
        for shot in shots { byID[shot.id] = shot }
        return byID.count == total && kept.allSatisfy { byID[$0] != nil }
            && history.allSatisfy { $0.members.allSatisfy { byID[$0.id] == $0 } }
            && waiting.allSatisfy { byID[$0.id] == $0 }
            && basket.allSatisfy { byID[$0.id] == $0 }
    }

    mutating func resume(at shot: Shot?) {
        guard let shot, current != shot, let index = waiting.firstIndex(of: shot) else { return }
        let previous = waiting.remove(at: index)
        waiting.append(previous)
    }

    // Refreshing after a brief trip to the background may reorder the next
    // photos, but it should not break undo for choices that are still valid.
    mutating func carryHistory(_ old: ReviewDeck, verifying snapshot: [Shot]? = nil) {
        // Undo must never put an earlier edit back in the working deck.
        let prior = Set(old.history.flatMap { $0.members.map(\.id) })
        var refreshed: [String: Shot] = [:]
        if let snapshot {
            for item in snapshot where prior.contains(item.id) { refreshed[item.id] = item }
        }
        let marked = Set(basket.map(\.id))
        history = old.history.filter { decision in
            decision.members.allSatisfy {
                (snapshot == nil || refreshed[$0.id] == $0) &&
                    (decision.marks($0.id) ? marked.contains($0.id) : kept.contains($0.id))
            }
        }
    }

    @discardableResult
    mutating func choose(_ choice: Choice, for id: String, placement: AlbumPlacement? = nil) -> Bool {
        guard (choice == .album) == (placement != nil) else { return false }
        guard current?.id == id, let shot = waiting.popLast() else { return false }
        if choice == .mark { basket.append(shot) } else { kept.insert(id) }
        decidedIDs.insert(id)
        history.append(Decision(shot: shot, choice: choice, placement: placement))
        if history.count > 100 { history.removeFirst() }
        return true
    }

    /// Hand off a complete, still-current group or make no changes at all.
    func accepts(_ shots: [Shot]) -> Bool {
        guard (2...8).contains(shots.count), shots.first == current else { return false }
        let ids = Set(shots.map(\.id))
        guard ids.count == shots.count, ids.isDisjoint(with: decidedIDs) else { return false }
        var pending = Dictionary(uniqueKeysWithValues: shots.map { ($0.id, $0) })
        for item in waiting.reversed() where pending[item.id] == item {
            pending.removeValue(forKey: item.id)
            if pending.isEmpty { return true }
        }
        return false
    }

    /// Keep the anchor fixed and the rest of the daily mix in its original order.
    /// A person can still swipe through the matches one by one without opening the sheet.
    mutating func bringTogether(_ shots: [Shot]) {
        guard !shots.isEmpty, !waiting.reversed().starts(with: shots), accepts(shots) else { return }
        let ids = Set(shots.map(\.id))
        waiting.removeAll { ids.contains($0.id) }
        waiting.append(contentsOf: shots.reversed())
    }

    @discardableResult
    mutating func compare(_ shots: [Shot], marking marks: Set<String>) -> Bool {
        let ids = Set(shots.map(\.id))
        guard marks.isStrictSubset(of: ids), accepts(shots), let first = shots.first else { return false }
        waiting.removeAll { ids.contains($0.id) }
        kept.formUnion(ids.subtracting(marks))
        decidedIDs.formUnion(ids)
        basket.append(contentsOf: shots.filter { marks.contains($0.id) })
        history.append(Decision(shot: first, choice: marks.contains(first.id) ? .mark : .keep,
                                placement: nil, peers: Array(shots.dropFirst()),
                                markedPeers: marks.subtracting([first.id])))
        if history.count > 100 { history.removeFirst() }
        return true
    }

    /// A delayed iCloud item returns at the end of the queue. No decision is recorded.
    mutating func postpone(_ id: String) {
        guard waiting.count > 1, current?.id == id, let pending = waiting.popLast() else { return }
        waiting.insert(pending, at: 0)
    }

    @discardableResult
    mutating func undo(removedFrom albumID: String? = nil) -> Bool {
        guard let last = latest else { return false }
        if let placement = last.placement, placement.added, albumID != placement.albumID { return false }
        history.removeLast()
        let ids = Set(last.members.map(\.id))
        if last.containsMarks {
            basket.removeAll { ids.contains($0.id) }
            previousOrder.removeAll { ids.contains($0) }
        }
        kept.subtract(ids)
        decidedIDs.subtract(ids)
        waiting.append(contentsOf: last.members.reversed())
        return true
    }

    mutating func restore(_ id: String) {
        guard let index = basket.firstIndex(where: { $0.id == id }) else { return }
        basket.remove(at: index)
        kept.insert(id)
        history.removeAll { $0.members.contains { $0.id == id } }
    }

    mutating func restoreAll() {
        kept.formUnion(basket.map(\.id))
        history.removeAll { $0.containsMarks }
        basket.removeAll()
    }

    /// A subset is valid only in the context of the exact full basket.
    @discardableResult
    mutating func remove(_ selection: BasketSelection, keeping: Bool) -> Bool {
        guard selection.all == basket, !selection.selected.isEmpty else { return false }
        let ids = Set(selection.ids)
        guard ids.count == selection.selected.count else { return false }
        if keeping { kept.formUnion(ids) }
        basket.removeAll { ids.contains($0.id) }
        history.removeAll { $0.members.contains { ids.contains($0.id) } }
        return true
    }

    func matches(_ requested: [String]) -> Bool {
        !requested.isEmpty && requested == basket.map(\.id)
    }

    mutating func completedDeletion(_ ids: [String]) {
        guard matches(ids) else { return }
        basket.removeAll()
        history.removeAll { $0.containsMarks }
    }
}
