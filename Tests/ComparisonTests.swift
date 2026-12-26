import SwiftUI
import ImageIO

// Standalone executable run from the project directory. Only bundled JPEGs
// and explicit demo rooms are used, including for all deletion scenarios.
@main @MainActor
struct ComparisonTests {
    private static let start = Date(timeIntervalSinceReferenceDate: 750_001_400)
    private static var checks = 0

    private static func check(_ condition: Bool, line: Int = #line) {
        precondition(condition, "Comparison test failed at line \(line)")
        checks += 1
    }

    private static func shot(_ id: String, _ seconds: Int, sample: String = "village") -> Shot {
        Shot(id: id, date: start.addingTimeInterval(Double(seconds)), sample: sample,
             pixelWidth: 1200, pixelHeight: 1600)
    }

    nonisolated private static func loadExample(_ shot: Shot) -> VisualSignature? {
        guard let name = shot.sample, Shot.samples.contains(where: { $0.sample == name }) else { return nil }
        let url = URL(fileURLWithPath: "Listay/Assets.xcassets/\(name).imageset/\(name).jpg")
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 224
              ] as CFDictionary) else { return nil }
        return VisualSignature(image)
    }

    private static func searchAndSwipe() async {
        let practice = Shot.practice
        check(practice.allSatisfy { $0.sample != nil })
        let practiceSearch = SimilarSearch(practice, loadExample: { loadExample($0) })
        let match = await practiceSearch.find(practice[0], excluding: [])
        check(match.count >= 2 && match.first == practice[0])
        check(match.dropFirst().contains(where: { $0.sample == practice[0].sample }))

        let a = shot("a", 0), b = shot("b", 2), c = shot("c", -5)
        let unavailable = shot("offline", 1, sample: "missing")
        let other = shot("other", 1, sample: "cat")
        let examples = [a, other, c, unavailable, b]
        check(examples.allSatisfy { $0.sample != nil } && loadExample(other) != nil)
        let search = SimilarSearch(examples, loadExample: { loadExample($0) })
        var deck = ReviewDeck(examples)
        let group = await search.find(a, excluding: deck.decidedIDs)
        check(group == [a, b, c])
        check(await search.find(unavailable, excluding: []) == [])
        check(await search.find(a, excluding: [a.id]) == [])
        check(await search.find(a, excluding: [b.id]) == [a, c])
        check(await search.find(a, excluding: [b.id, c.id]) == [])
        deck.bringTogether(group)
        check(deck.current == a && deck.next == b && deck.reviewed == 0)
        check(deck.choose(.mark, for: a.id))
        check(!deck.accepts(group) && !deck.accepts([b, a]))
        check(await search.find(b, excluding: deck.decidedIDs) == [b, c])
        check(deck.choose(.keep, for: b.id))
        check(await search.find(c, excluding: deck.decidedIDs) == [])
        check(deck.choose(.keep, for: c.id) && deck.current == other && deck.next == unavailable)
        check(deck.undo() && deck.undo() && deck.undo())
        check(deck.current == a && deck.next == b && deck.decidedIDs.isEmpty)
    }

    private static func validationAndRefresh() {
        let a = shot("a", 0), b = shot("b", 1), c = shot("c", 2)
        let rest = (3...9).map { shot("other-\($0)", $0) }
        let shots = [a, b, c] + rest
        var deck = ReviewDeck(shots)
        var edited = b
        edited.modified = start
        for invalid in [[], [a], [b, a], [a, a], [a, b, b], [a, edited],
                        [a, shot("not-in-deck", 0)], Array(shots.prefix(9))] {
            check(!deck.accepts(invalid))
            deck.bringTogether(invalid)
            check(!deck.compare(invalid, marking: []))
            check(deck.current == a && deck.next == b && deck.reviewed == 0 && !deck.canUndo)
        }
        let group = [a, b, c]
        check(!deck.compare(group, marking: [a.id, b.id, c.id]))
        check(!deck.compare(group, marking: [b.id, rest[0].id]))
        check(deck.compare(group, marking: [a.id, c.id]))
        check(deck.record == ProgressRecord(kept: [b.id], marked: [a.id, c.id]))
        check(!deck.compare(group, marking: []) && deck.current == rest[0])
        let reordered = Array(shots.reversed())
        var refreshed = ReviewDeck(reordered, record: deck.persistenceRecord)
        refreshed.carryHistory(deck, verifying: reordered)
        check(refreshed.undo() && refreshed.reviewed == 0 && refreshed.decidedIDs.isEmpty)
        check(refreshed.current == a && refreshed.next == b && refreshed.total == shots.count)

        // A kept member edited while the sheet was in the background has the
        // same identifier, but undo must not reinsert its stale metadata.
        for index in 0..<3 {
            var changed = shots
            changed[index].modified = start
            check(!deck.containsSamePhotos(changed))
            var updated = ReviewDeck(changed, record: deck.record)
            updated.carryHistory(deck, verifying: changed)
            check(!updated.undo() && updated.record == deck.record)
        }
        let limitedShots = shots.filter { $0.id != c.id }
        var limited = ReviewDeck(limitedShots, record: deck.record, limited: true)
        limited.carryHistory(deck, verifying: limitedShots)
        check(!limited.canUndo && limited.basket == [a] && limited.persistenceRecord == deck.record)

        // Even when just one mark is removed, an old group undo cannot
        // resurrect the deleted item or override a newly kept decision.
        let subset = BasketSelection(all: deck.basket, marks: [c.id], sessionOnly: true, revision: UUID())
        for keep in [true, false] {
            var partial = deck
            check(partial.remove(subset, keeping: keep) && !partial.remove(subset, keeping: keep))
            check(!partial.undo() && partial.current == rest[0] && partial.basket == [a])
            check(partial.record.kept == (keep ? [b.id, c.id] : [b.id]))
            check(partial.decidedIDs == [a.id, b.id, c.id])
        }
    }

    private static func compareAndUndo() {
        let a = shot("a", 0), b = shot("b", 1), c = shot("c", 2)
        let group = [a, b, c], ids = group.map(\.id)
        let next = shot("other", 3, sample: "forest")
        let room = PhotoRoom()
        room.showDemo([a, next, c, b])
        room.syncSession(start)
        check(room.demo && !room.permitted)
        check(!room.applyComparison(group, marking: []))
        room.compare([a, a])
        check(room.panel == nil)
        room.compare(group)
        room.panel = nil
        check(!room.applyComparison(group, marking: [a.id]) && room.deck.reviewed == 0)

        // Every legal mix of marked and kept frames, including keeping all
        // and marking the anchor. A single undo reverses the entire group.
        for mask in 0..<7 {
            let marks = Set(ids.indices.filter { mask & (1 << $0) != 0 }.map { ids[$0] })
            room.compare(group)
            check(room.panel?.id == "compare-" + a.id)
            room.sceneChanged(.inactive)
            check(!room.applyComparison(group, marking: marks))
            room.sceneChanged(.active)
            check(!room.applyComparison([a, c, b], marking: marks))
            check(!room.applyComparison(group, marking: Set(ids)))
            check(room.applyComparison(group, marking: marks))
            check(!room.applyComparison(group, marking: marks))
            room.panel = nil
            check(room.deck.current == next && room.deck.reviewed == 3)
            check(room.deck.record == ProgressRecord(kept: Set(ids).subtracting(marks),
                                                      marked: ids.filter(marks.contains)))
            check(room.session.total == 3 && room.session.kept == 3 - marks.count)
            check(room.session.markedIDs == marks && room.deck.decidedIDs == Set(ids))
            room.undo()
            check(room.deck.current == a && room.deck.next == b && room.deck.accepts(group))
            check(room.session.total == 0 && room.deck.record == ProgressRecord())
            check(room.deck.decidedIDs.isEmpty && !room.deck.canUndo)
        }
    }

    private static func basketAndConfirmation() async {
        let old = shot("old", -10), a = shot("a", 0), b = shot("b", 1), c = shot("c", 2)
        let group = [a, b, c]
        let room = PhotoRoom()
        room.showDemo([old] + group)
        room.choose(.mark, for: old.id)
        room.syncSession(start)
        room.compare(group)
        check(room.applyComparison(group, marking: [a.id, c.id]))
        room.panel = nil
        room.reviewing = true
        let whole = room.basketSelection
        check(whole.all == [old, a, c] && whole.recent == [a, c])
        room.basketSessionOnly = true
        let recent = room.basketSelection
        await room.confirmDeletion(whole)
        check(room.basketSelection == recent)
        room.restoreAll(recent)
        check(room.deck.basket == [old] && room.reversibleCount == 2 && room.session.kept == 3)
        room.returnMarks()
        check(room.deck.basket == [old, a, c] && room.session.markedIDs == [a.id, c.id])
        check(room.deck.latest?.members == group && room.basketSelection != recent)
        await room.confirmDeletion(recent)
        check(room.reviewing && room.deck.basket == whole.all)
        room.restore(old.id)
        check(room.deck.basket == whole.all)
        room.restore(a.id)
        check(room.deck.basket == [old, c] && room.reversibleCount == 1)
        check(room.session.kept == 2 && room.session.markedIDs == [c.id])
        room.returnMarks()
        check(room.deck.basket == whole.all && room.session.kept == 1)
        room.restore(a.id)
        room.previewChanged(c, failed: true)
        let failed = room.basketSelection
        await room.confirmDeletion(failed)
        check(room.reviewing && room.deck.basket == [old, c])
        room.previewChanged(c, failed: false)
        await room.confirmDeletion(failed)
        check(room.reviewing && room.deck.basket == [old, c])
        check(room.demo && !room.permitted && room.basketSelection.ids == [c.id])
        await room.confirmDeletion(room.basketSelection)
        check(!room.reviewing && room.deck.basket == [old] && room.reversibleCount == 0)
        check(room.session.total == 3 && room.session.kept == 2 && room.session.deleted == 1)
        check(room.session.markedIDs.isEmpty && room.deck.total == 3)
        room.returnMarks()
        room.undo()
        check(room.deck.current == old && room.deck.next == nil && !room.deck.canUndo)
        check(room.deck.record == ProgressRecord(kept: [a.id, b.id], marked: []))
        check(room.deck.decidedIDs == [a.id, b.id, c.id] && room.session.deleted == 1)
    }

    static func main() async {
        await searchAndSwipe()
        validationAndRefresh()
        compareAndUndo()
        await basketAndConfirmation()
        print("OK — \(checks) comparison checks. Bundled examples only.")
    }
}
