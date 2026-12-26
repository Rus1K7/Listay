import SwiftUI

// Standalone executable. The complete source list is in scripts/test.sh.
// Never start the live room, request permission or access the Photos library.
@main @MainActor
struct AlbumTests {
    private static var checks = 0

    private static func check(_ condition: Bool, line: Int = #line) {
        precondition(condition, "Album test failed at line \(line)")
        checks += 1
    }

    private static func waitForUndo(_ room: PhotoRoom) async throws {
        for _ in 0..<1_000 where room.busy {
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        check(!room.busy && room.notice == nil)
    }

    static func main() async throws {
        let photos = Shot.samples
        let a = photos[0], b = photos[1], c = photos[2], d = photos[3]
        let start = Date(timeIntervalSinceReferenceDate: 750_000_000)
        check(Choice.swipe(x: 0, y: 90, width: 360) == .album)
        check(Choice.swipe(x: -60, y: 120, width: 360) == .album)
        check(Choice.swipe(x: 0, y: 60, width: 360) == nil)
        check(Choice.swipe(x: 0, y: -150, width: 360) == nil)
        check(Choice.swipe(x: 100, y: 100, width: 360) == nil)
        check(Choice.swipe(x: -130, y: 125, width: 360) == nil)
        check(Choice.swipe(x: 80, y: 100, width: 360) == nil)
        check(Choice.swipe(x: 100, y: 80, width: 360) == nil)
        check(Choice.swipe(x: 120, y: 60, width: 360) == .keep)
        check(Choice.swipe(x: -120, y: 60, width: 360) == .mark)
        check(Choice.swipe(x: 0, y: 200, width: 0) == nil)

        var deck = ReviewDeck(photos)
        let placement = AlbumPlacement(albumID: "one", name: "Один", added: true)
        check(!deck.choose(.album, for: a.id))
        check(!deck.choose(.keep, for: a.id, placement: placement))
        check(!deck.choose(.album, for: b.id, placement: placement))
        check(deck.choose(.album, for: a.id, placement: placement))
        check(!deck.undo() && !deck.undo(removedFrom: "other"))
        check(deck.latest?.placement == placement && deck.current == b)
        var reordered = ReviewDeck(photos.reversed(), record: deck.record)
        reordered.carryHistory(deck)
        check(reordered.latest == deck.latest && reordered.undo(removedFrom: "one"))
        check(reordered.current == a && reordered.reviewed == 0)
        var limited = ReviewDeck([b, c], record: deck.record)
        limited.carryHistory(deck)
        check(!limited.canUndo && limited.current == b)

        let room = PhotoRoom()
        room.showDemo(Shot.samples)
        room.syncSession(start)
        let originals = await room.shelf.albums(demo: true)
        check(room.demo && !room.permitted && !originals.isEmpty)
        let target = Destination.existing(originals[0])

        // Opening and cancelling the chooser must leave the deck untouched.
        room.choose(.album, for: b.id)
        check(room.panel == nil)
        room.choose(.album, for: a.id)
        guard case .album(let shown) = room.panel else { fatalError("Missing album sheet") }
        check(shown == a && room.deck.current == a && room.session.total == 0)
        room.choose(.mark, for: a.id)
        await room.file(b, to: target)
        check(room.deck.basket.isEmpty && room.deck.reviewed == 0)
        room.panel = nil
        await room.file(a, to: .create("Устаревший выбор"))
        check(room.deck.current == a && !room.deck.canUndo)
        check(await room.shelf.albums(demo: true) == originals)

        room.choose(.album, for: a.id)
        await room.file(a, to: .create("  \n "))
        check(room.albumError != nil && room.panel != nil && !room.busy)
        await room.file(a, to: .existing(Album(id: "gone", name: "Альбом удалён")))
        check(room.albumError != nil && room.deck.current == a && room.session.total == 0)
        check(await room.shelf.albums(demo: true) == originals)
        await room.file(a, to: .create("Море"))
        let albums = await room.shelf.albums(demo: true)
        guard let sea = albums.first(where: { $0.name == "Море" }) else { fatalError("Album missing") }
        check(albums.count == originals.count + 1 && room.lastAlbumID == sea.id)
        check(room.panel == nil && room.albumError == nil && !room.busy)
        check(room.deck.current == b && room.deck.record.kept == [a.id])
        check(room.deck.latest?.placement?.added == true && room.deck.basket.isEmpty)
        check(room.session.albums == 1 && room.session.total == 1 && room.session.kept == 0)
        await room.file(a, to: target)
        check(room.deck.current == b && room.session.total == 1)

        // Undo removes only the newly added membership, leaving the album.
        room.undo()
        room.choose(.keep, for: b.id)
        try await waitForUndo(room)
        check(room.deck.current == a && room.session.total == 0 && !room.deck.canUndo)
        check(await room.shelf.albums(demo: true) == albums)
        let seeded = try await room.shelf.add(a, to: .existing(sea), demo: true)
        check(seeded.added)

        // Selecting an album that already contains this image must be reversible
        // without ever removing the existing membership.
        room.choose(.album, for: a.id)
        await room.file(a, to: .existing(sea))
        check(room.deck.latest?.placement?.added == false && room.session.albums == 1)
        room.undo()
        check(!room.busy && room.deck.current == a && room.session.total == 0)
        let untouched = try await room.shelf.add(a, to: .existing(sea), demo: true)
        check(!untouched.added)
        try await room.shelf.undo(untouched, shot: a, demo: true)
        check(try await !room.shelf.add(a, to: .existing(sea), demo: true).added)

        // Mix all three actions and walk backwards through the exact sequence.
        room.choose(.keep, for: a.id)
        room.choose(.album, for: b.id)
        room.undo()
        check(room.deck.current == b && room.session.kept == 1)
        await room.file(b, to: target)
        room.choose(.mark, for: c.id)
        room.choose(.keep, for: d.id)
        check(room.session.total == 4 && room.session.kept == 2)
        check(room.session.albums == 1 && room.session.marked == 1)
        room.undo()
        check(room.deck.current == d && room.session.kept == 1)
        room.undo()
        check(room.deck.current == c && room.session.marked == 0 && room.deck.basket.isEmpty)
        room.undo()
        room.undo()
        try await waitForUndo(room)
        check(room.deck.current == b && room.session.albums == 0 && room.session.total == 1)
        room.undo()
        check(room.deck.current == a && room.session.total == 0 && !room.deck.canUndo)

        // Restoring and deleting items updates the current session, not old decisions.
        room.syncSession(nil)
        room.choose(.mark, for: a.id)
        check(room.session.total == 0)
        room.syncSession(start)
        room.choose(.mark, for: b.id)
        room.choose(.mark, for: c.id)
        room.reviewing = true
        let stale = room.deck.record.marked
        room.restore(b.id)
        await room.confirmDeletion(stale)
        check(room.reviewing && room.deck.matches([a.id, c.id]) && room.session.deleted == 0)
        check(room.session.total == 2 && room.session.kept == 1 && room.session.marked == 1)
        await room.confirmDeletion(room.deck.record.marked)
        check(room.deck.basket.isEmpty && room.session.deleted == 1 && room.session.marked == 0)
        check(room.session.total == 2 && room.session.kept == 1)
        room.sceneChanged(.background)
        let relaunched = PhotoRoom()
        relaunched.showDemo(Shot.samples)
        relaunched.syncSession(start)
        check(relaunched.session.deleted == 1 && relaunched.session.kept == 1)
        relaunched.syncSession(start.addingTimeInterval(301))
        check(relaunched.session.total == 0)
        print("OK — \(checks) album, gesture, stale event, undo and session checks. Demo only.")
    }
}
