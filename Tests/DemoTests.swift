import Foundation

// Use the sources listed in scripts/test.sh. Do not start the app,
// request authorization, load the user's history, or call PhotoKit for these tests.
@main
struct DemoTests {
    @MainActor static func main() async {
        let room = PhotoRoom()
        precondition(room.screen == .welcome && !room.permitted)
        room.showDemo(Shot.samples)
        let first = Shot.samples[0].id
        let second = Shot.samples[1].id
        precondition(room.demo && room.deck.total == 6)
        room.choose(.mark, for: first)
        await room.confirmDeletion([first]) // no basket presented
        precondition(room.deck.matches([first]))
        room.reviewing = true
        room.choose(.mark, for: second)
        precondition(room.deck.current?.id == second)
        await room.confirmDeletion([first, second]) // stale confirmation
        precondition(room.reviewing && room.deck.total == 6)
        room.restore(first)
        await room.confirmDeletion([first])
        precondition(room.deck.total == 6 && room.deck.basket.isEmpty)
        room.reviewing = false
        room.choose(.mark, for: second)
        room.reviewing = true
        await room.confirmDeletion([second])
        precondition(!room.reviewing && !room.busy && room.demo)
        precondition(room.deck.total == 5 && room.deck.basket.isEmpty && room.notice != nil)
        room.showDemo(Shot.samples)
        precondition(room.deck.total == 6 && room.deck.reviewed == 0)
        print("OK — demo navigation, stale selection and deletion guards. No library access.")
    }
}
