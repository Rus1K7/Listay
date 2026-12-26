import Foundation

/// Tracks just the current five minutes. Restoring a marked photo changes
/// its category without double-counting it. Completed deletions stay in the tally.
struct SessionLog: Codable {
    private enum Action: String, Codable { case kept, album, marked, deleted }
    private var actions: [String: Action] = [:]
    let start: Date?
    init(_ start: Date? = nil) { self.start = start }

    var total: Int { actions.count }
    var kept: Int { actions.values.filter { $0 == .kept }.count }
    var albums: Int { actions.values.filter { $0 == .album }.count }
    var marked: Int { actions.values.filter { $0 == .marked }.count }
    var markedIDs: Set<String> { Set(actions.compactMap { $0.value == .marked ? $0.key : nil }) }
    var deleted: Int { actions.values.filter { $0 == .deleted }.count }

    mutating func record(_ choice: Choice, id: String) {
        guard start != nil else { return }
        switch choice {
        case .keep: actions[id] = .kept
        case .mark: actions[id] = .marked
        case .album: actions[id] = .album
        }
    }

    mutating func undo(_ id: String) { actions[id] = nil }
    mutating func restore(_ id: String) {
        if actions[id] == .marked { actions[id] = .kept }
    }
    mutating func reconcileMarks(with basket: [Shot]) {
        let marks = markedIDs
        guard !marks.isEmpty else { return }
        for id in marks.subtracting(basket.map(\.id)) { actions[id] = nil }
    }
    mutating func deleted(_ ids: [String]) {
        for id in ids where actions[id] == .marked { actions[id] = .deleted }
    }
}
