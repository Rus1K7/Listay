import SwiftUI

// Standalone executable with the same sources as AlbumTests. Only value models
// and built-in demo shots are used. Never request permissions or start PhotoKit.
@main @MainActor
struct BasketTests {
    private static let shots = Shot.samples
    private static let ids = shots.map(\.id)
    private static let start = Date(timeIntervalSinceReferenceDate: 750_123_456)
    private static var checks = 0

    private static func check(_ condition: Bool, line: Int = #line) {
        precondition(condition, "Basket test failed at line \(line)")
        checks += 1
    }

    private static func mixedRoom() -> PhotoRoom {
        let room = PhotoRoom()
        room.showDemo(Shot.samples)
        room.choose(.mark, for: ids[0])
        room.choose(.mark, for: ids[1])
        room.syncSession(start)
        room.choose(.keep, for: ids[2])
        room.choose(.mark, for: ids[3])
        room.choose(.keep, for: ids[4])
        room.basketSessionOnly = true
        room.panel = .basket
        return room
    }

    private static func scopeAndDeletion() async {
        let room = mixedRoom()
        let current = room.basketSelection
        check(current.all == [shots[0], shots[1], shots[3]])
        check(current.selected == [shots[3]] && current.recent == current.selected)
        check(room.session.markedIDs == [ids[3]] && room.session.total == 3)
        room.restore(ids[0])
        check(room.basketSelection == current)
        await room.confirmDeletion(current.all.map(\.id))
        check(room.basketSelection == current)
        // Neither the caller nor a stale screen may substitute a different subset.
        let forged = BasketSelection(all: current.all, marks: [ids[0]], sessionOnly: true, revision: current.revision)
        await room.confirmDeletion(forged)
        check(room.basketSelection == current)
        room.basketSessionOnly = false
        let all = room.basketSelection
        await room.confirmDeletion(current)
        check(room.basketSelection == all)
        room.basketSessionOnly = true
        await room.confirmDeletion(all)
        await room.confirmDeletion(current)
        check(room.reviewing && room.deck.basket.count == 3)
        let reopened = room.basketSelection
        room.reviewing = false
        room.reviewing = true
        check(!room.basketSessionOnly && room.basketSelection.selected == all.all)
        room.basketSessionOnly = true
        await room.confirmDeletion(reopened)
        check(room.reviewing && room.deck.basket.count == 3)
        await room.confirmDeletion(room.basketSelection)
        check(!room.reviewing && room.deck.matches([ids[0], ids[1]]))
        check(room.session.deleted == 1 && room.session.marked == 0)
        check(room.session.kept == 2 && room.session.total == 3)
        check(room.deck.total == 5 && room.deck.current == shots[5])
        room.panel = .basket
        check(room.basketSelection.selected.isEmpty)
        await room.confirmDeletion(room.basketSelection)
        check(room.reviewing && room.deck.matches([ids[0], ids[1]]))
        room.basketSessionOnly = false
        await room.confirmDeletion(room.basketSelection)
        check(room.deck.basket.isEmpty && room.session.deleted == 1)
        check(room.session.total == 3 && room.deck.total == 3)
    }

    private static func reversibleKeeps() async {
        let room = mixedRoom()
        let before = room.deck.record
        let current = room.basketSelection
        room.restoreAll(current)
        check(room.deck.matches([ids[0], ids[1]]) && room.reversibleCount == 1)
        check(room.session.kept == 3 && room.session.marked == 0 && room.basketSelection.selected.isEmpty)
        room.returnMarks()
        check(room.deck.record == before && room.session.markedIDs == [ids[3]])
        await room.confirmDeletion(current)
        check(room.reviewing && room.deck.record == before)
        room.basketSessionOnly = false
        let all = room.basketSelection
        room.restoreAll(all)
        check(room.deck.basket.isEmpty && room.deck.reviewed == 5)
        check(room.session.total == 3 && room.session.kept == 3 && room.reversibleCount == 3)
        room.returnMarks()
        check(room.reversibleCount == 0 && room.deck.record == before)
        check(room.session.kept == 2 && room.session.marked == 1)
        room.restoreAll(all)
        check(room.deck.record == before)
        room.reviewing = false
        // Every old decision is in the same position, including intervening keeps.
        for index in (0...4).reversed() {
            check(room.deck.latest?.shot == shots[index])
            room.undo()
            check(room.deck.current == shots[index])
        }
        check(!room.deck.canUndo && room.session.total == 0 && room.deck.reviewed == 0)

        let partial = mixedRoom()
        partial.reviewing = false
        partial.choose(.mark, for: ids[5])
        partial.panel = .basket
        let record = partial.deck.record
        partial.restoreAll(partial.basketSelection)
        check(partial.deck.matches([ids[0], ids[1]]) && partial.session.kept == 4)
        partial.basketSessionOnly = false
        partial.returnMarks()
        check(partial.basketSessionOnly && partial.deck.record == record)
        check(partial.basketSelection.ids == [ids[3], ids[5]] && partial.session.marked == 2)
        partial.restoreAll(partial.basketSelection)
        partial.reviewing = false
        partial.reviewing = true
        partial.returnMarks()
        check(partial.reversibleCount == 0 && partial.deck.matches([ids[0], ids[1]]))
    }

    private static func failuresAndStaleEvents() async {
        let room = mixedRoom()
        let before = room.basketSelection
        room.previewChanged(shots[3], failed: true)
        await room.confirmDeletion(before)
        await room.confirmDeletion(room.basketSelection)
        check(room.reviewing && room.previewFailures == [ids[3]])
        room.restore(ids[3])
        check(room.session.marked == 0 && room.deck.matches([ids[0], ids[1]]))
        room.returnMarks()
        await room.confirmDeletion(room.basketSelection)
        check(room.reviewing && room.deck.record.marked == before.all.map(\.id))
        room.previewChanged(shots[3], failed: false)
        await room.confirmDeletion(before)
        check(room.reviewing && room.previewFailures.isEmpty)
        room.previewChanged(shots[5], failed: true)
        check(room.previewFailures.isEmpty)
        let paused = room.basketSelection
        room.sceneChanged(.inactive)
        room.sceneChanged(.active)
        await room.confirmDeletion(paused)
        check(room.reviewing && room.deck.basket.count == 3)
        // A known failure in the older group blocks "all", not the session.
        // No callback was sent for index 1. Offscreen does not mean unavailable.
        room.previewChanged(shots[0], failed: true)
        room.basketSessionOnly = false
        await room.confirmDeletion(room.basketSelection)
        check(room.reviewing && room.session.deleted == 0)
        room.basketSessionOnly = true
        await room.confirmDeletion(room.basketSelection)
        check(room.deck.matches([ids[0], ids[1]]) && room.session.deleted == 1)
        let expired = mixedRoom()
        let prior = expired.basketSelection
        expired.syncSession(start.addingTimeInterval(3600))
        await expired.confirmDeletion(prior)
        check(expired.reviewing && expired.deck.basket.count == 3 && expired.basketSelection.selected.isEmpty)
    }

    private static func resumeAndPersistence() async {
        let old = ProgressRecord(kept: [], marked: [ids[4], ids[0], ids[2], ids[1]])
        var deck = ReviewDeck(shots.reversed(), record: old)
        check(deck.record == old && !deck.canUndo)
        let snapshot = BasketSelection(all: deck.basket, marks: [ids[1]], sessionOnly: true, revision: UUID())
        var restricted = ReviewDeck(Array(shots.dropFirst()), record: old)
        check(!restricted.remove(snapshot, keeping: false))
        check(restricted.record.marked == [ids[4], ids[2], ids[1]])
        deck.postpone(ids[5])
        check(deck.current == shots[3] && deck.containsSamePhotos(shots))
        var changed = shots
        changed[0].modified = start
        check(!deck.containsSamePhotos(changed))
        check(!deck.containsSamePhotos(Array(shots.dropLast()) + [shots[0]]))
        var fresh = ReviewDeck(changed.reversed(), record: old)
        check(!fresh.remove(snapshot, keeping: false))
        fresh.resume(at: deck.current)
        check(fresh.current == shots[3] && fresh.next == shots[5])
        let first = Shot(id: "a", date: start)
        let second = Shot(id: "b", date: start.addingTimeInterval(120))
        let screen = Shot(id: "c", date: start, isScreenshot: true)
        check(first.accessibleCaption != second.accessibleCaption)
        check(first.accessibleCaption != screen.accessibleCaption)
        let room = PhotoRoom()
        room.showDemo(Shot.samples)
        room.choose(.mark, for: ids[0])
        room.reviewing = true
        let pending = room.basketSelection
        room.restoreAll(pending)
        room.sceneChanged(.background)
        room.sceneChanged(.active)
        check(room.reviewing && room.reversibleCount == 1)
        room.returnMarks()
        await room.confirmDeletion(pending)
        check(room.reviewing && room.deck.matches([ids[0]]))
        room.reviewing = false
        room.choose(.album, for: ids[1])
        room.sceneChanged(.inactive)
        room.sceneChanged(.background)
        room.sceneChanged(.active)
        guard case .album(let shown) = room.panel else { fatalError("Album sheet lost") }
        check(shown == shots[1] && room.deck.current == shown)
    }

    private static func temporaryLimitedAccess() throws {
        let initial = ProgressRecord(kept: [ids[2]], marked: [ids[0]])
        var limited = ReviewDeck([shots[1]], record: initial, limited: true)
        check(limited.basket.isEmpty && limited.total == 1 && limited.reviewed == 0)
        check(limited.record == ProgressRecord() && limited.persistenceRecord == initial)
        check(limited.choose(.mark, for: ids[1]))
        let selection = BasketSelection(all: limited.basket, marks: [ids[0], ids[1]], sessionOnly: false, revision: UUID())
        check(selection.ids == [ids[1]] && selection.recent == [shots[1]])
        check(limited.record.marked == [ids[1]] && limited.record.kept.isEmpty)
        let data = try JSONEncoder().encode(limited.persistenceRecord)
        let persisted = try JSONDecoder().decode(ProgressRecord.self, from: data)
        check(persisted == ProgressRecord(kept: [ids[2]], marked: [ids[0], ids[1]]))
        let restored = ReviewDeck(shots.reversed(), record: persisted)
        check(restored.record == persisted && restored.basket == [shots[0], shots[1]])
        let partial = ReviewDeck([shots[1], shots[0]], record: persisted, limited: true)
        check(partial.basket == restored.basket && partial.persistenceRecord == persisted)
        check(partial.record.kept.isEmpty && partial.total == 2 && partial.reviewed == 2)
        check(limited.remove(selection, keeping: false))
        check(limited.basket.isEmpty && limited.persistenceRecord == initial)
        check(ReviewDeck([shots[1]], record: persisted).persistenceRecord.marked == [ids[1]])
        var remaining = ReviewDeck([shots[1]], record: persisted, limited: true)
        remaining.restoreAll()
        check(remaining.persistenceRecord == ProgressRecord(kept: [ids[1], ids[2]], marked: [ids[0]]))
    }

    static func main() async throws {
        await scopeAndDeletion()
        await reversibleKeeps()
        await failuresAndStaleEvents()
        await resumeAndPersistence()
        try temporaryLimitedAccess()
        print("OK — \(checks) scope, failure, stale event, history, resumption and accessibility checks. Demo only.")
    }
}
