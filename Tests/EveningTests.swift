import SwiftUI
import UserNotifications

// Standalone tests. Never call Evening.install() or ask for system permissions.
@MainActor
private final class FakeReminders: ReminderScheduling {
    var status = UNAuthorizationStatus.notDetermined
    var permissionAfterPrompt = UNAuthorizationStatus.authorized
    var fail = false
    var active = false
    var promptCount = 0
    var addedCount = 0
    func permission() async -> UNAuthorizationStatus { status }
    func requestPermission() async throws {
        promptCount += 1
        status = permissionAfterPrompt
    }
    func scheduled() async -> Bool { active }
    func schedule() async throws {
        if fail { throw CocoaError(.fileWriteUnknown) }
        addedCount += 1
        active = true
    }
    func cancel() { active = false }
}

@main
struct EveningTests {
    @MainActor static func main() async {
        let suite = "app.listay.evening.tests." + UUID().uuidString
        let store = UserDefaults(suiteName: suite)!
        defer { store.removePersistentDomain(forName: suite) }
        let client = FakeReminders()
        var now = Date(timeIntervalSinceReferenceDate: 700_000_000)
        let evening = Evening(reminders: client, defaults: store) { now }

        let request = EveningReminder.request()
        let trigger = request.trigger as! UNCalendarNotificationTrigger
        let components = trigger.dateComponents
        precondition(trigger.repeats && components.hour == 22 && components.minute == 0)
        precondition(components.second == 0 && components.timeZone == nil)
        precondition(components.weekday == nil && components.day == nil)
        precondition(!request.content.body.isEmpty && !request.content.title.isEmpty)
        precondition(!evening.running && evening.timeText == "05:00")
        await evening.refresh()
        precondition(client.promptCount == 0 && !client.active)
        precondition(evening.canOfferReminder)
        await evening.setReminder(true)
        precondition(!evening.canOfferReminder)
        await evening.refresh()
        precondition(client.promptCount == 1 && client.active && client.addedCount == 1)
        precondition(evening.reminderEnabled && !evening.reminderDenied)
        client.active = false
        await evening.refresh()
        precondition(client.addedCount == 2 && evening.reminderEnabled)
        await evening.setReminder(false)
        precondition(!evening.canOfferReminder)
        await evening.refresh()
        precondition(!client.active && !evening.reminderEnabled && client.addedCount == 2)

        client.status = .notDetermined
        client.permissionAfterPrompt = .denied
        await evening.setReminder(true)
        await evening.refresh()
        precondition(evening.reminderDenied && !client.active && client.promptCount == 2)
        client.status = .authorized
        client.fail = true
        await evening.refresh()
        precondition(!evening.reminderEnabled && !evening.reminderDenied && evening.reminderError != nil)
        client.fail = false
        await evening.refresh()
        precondition(evening.reminderEnabled && evening.reminderError == nil && client.active)

        evening.handleTap(id: request.identifier, action: UNNotificationDismissActionIdentifier)
        evening.handleTap(id: "other", action: UNNotificationDefaultActionIdentifier)
        precondition(!evening.openRequested && !evening.running)
        evening.handleTap(id: request.identifier, action: UNNotificationDefaultActionIdentifier)
        precondition(evening.openRequested && !evening.running)
        evening.openRequested = false
        evening.prepareForPhoto()
        precondition(!evening.running && evening.waitingForPhoto)
        now = now.addingTimeInterval(68)
        evening.tick()
        precondition(evening.sessionStart == nil && evening.remaining == 300)
        evening.photoReady("")
        precondition(!evening.running)
        evening.sceneChanged(.background)
        evening.photoReady("a")
        precondition(!evening.running)
        evening.sceneChanged(.active)
        evening.photoReady("a")
        let first = now
        precondition(!evening.waitingForPhoto && evening.running && evening.sessionStart == first)
        now = first.addingTimeInterval(0.9)
        evening.tick()
        precondition(evening.remaining == 300)
        now = first.addingTimeInterval(67.4)
        evening.tick()
        precondition(evening.timeText == "03:53")
        evening.prepareForPhoto()
        evening.photoReady("b")
        evening.start()
        precondition(evening.sessionStart == first && evening.remaining == 233)
        evening.sceneChanged(.background)
        now = first.addingTimeInterval(259.7)
        evening.sceneChanged(.active)
        precondition(evening.remaining == 41)
        evening.sceneChanged(.background)
        let restored = Evening(reminders: client, defaults: store) { now }
        precondition(restored.running && restored.remaining == 41 && restored.sessionStart == first)
        restored.sceneChanged(.background)
        now = first.addingTimeInterval(299.99)
        restored.tick()
        precondition(restored.timeText == "00:01")
        now = first.addingTimeInterval(300)
        restored.sceneChanged(.active)
        precondition(restored.finished && !restored.running && restored.remaining == 0)
        precondition(!restored.finishedEarly)
        precondition(restored.sessionStart == first)
        restored.finished = false
        precondition(restored.sessionStart == nil && restored.timeText == "05:00")
        restored.start()
        restored.stop()
        now = now.addingTimeInterval(901)
        restored.tick()
        precondition(!restored.running && !restored.finished && restored.sessionStart == nil)
        precondition(!Evening(reminders: client, defaults: store, now: { now }).running)
        restored.prepareForPhoto()
        restored.endIfNeeded()
        restored.photoReady("late")
        precondition(!restored.waitingForPhoto && !restored.running && !restored.finished)
        restored.prepareForPhoto()
        restored.photoReady("only-photo")
        let started = restored.sessionStart
        now = now.addingTimeInterval(22)
        restored.endIfNeeded()
        precondition(restored.finished && restored.finishedEarly && !restored.running && restored.sessionStart == started)
        restored.prepareForPhoto()
        precondition(restored.waitingForPhoto && restored.sessionStart == nil && !restored.finished && !restored.finishedEarly)
        restored.stop()
        restored.photoReady("stale")
        precondition(!restored.waitingForPhoto && !restored.running)
        restored.start()
        restored.sceneChanged(.background)
        now = now.addingTimeInterval(172_800)
        restored.sceneChanged(.active)
        precondition(!restored.finished && !restored.running && restored.sessionStart == nil)
        print("OK — 22:00 opt-in, no countdown during loading, 5 min, empty and exhausted decks, foreground, expiry and next day.")
    }
}
