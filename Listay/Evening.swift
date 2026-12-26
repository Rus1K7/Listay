import SwiftUI
import UserNotifications

enum EveningReminder {
    static let id = "listay.daily-review"

    static func request() -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = "Пять минут для фото"
        content.body = "Что оставить, а что убрать? Нажмите, чтобы начать разбор."
        content.sound = .default
        // A floating local time follows the device when its time zone changes.
        let time = DateComponents(hour: 22, minute: 0, second: 0)
        let trigger = UNCalendarNotificationTrigger(dateMatching: time, repeats: true)
        return UNNotificationRequest(identifier: id, content: content, trigger: trigger)
    }
}

@MainActor
protocol ReminderScheduling {
    func permission() async -> UNAuthorizationStatus
    func requestPermission() async throws
    func scheduled() async -> Bool
    func schedule() async throws
    func cancel()
}

private struct DeviceReminders: ReminderScheduling {
    private var center: UNUserNotificationCenter { .current() }

    func permission() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    func requestPermission() async throws {
        _ = try await center.requestAuthorization(options: [.alert, .sound])
    }

    func scheduled() async -> Bool {
        await center.pendingNotificationRequests().contains { $0.identifier == EveningReminder.id }
    }

    func schedule() async throws {
        // The same identifier replaces an earlier request without duplicating it.
        try await center.add(EveningReminder.request())
    }

    func cancel() {
        center.removePendingNotificationRequests(withIdentifiers: [EveningReminder.id])
        center.removeDeliveredNotifications(withIdentifiers: [EveningReminder.id])
    }
}

/// One shared instance is installed before launch completes. A notification
/// tap stays pending until the SwiftUI root has appeared and consumed it.
@MainActor
final class Evening: NSObject, ObservableObject {
    static let shared = Evening(reminders: DeviceReminders(), defaults: .standard)
    static let duration = 300

    @Published private(set) var reminderEnabled = false
    @Published private(set) var reminderDenied = false
    @Published private(set) var updatingReminder = false
    @Published private(set) var reminderError: String?
    @Published var openRequested = false
    @Published private(set) var waitingForPhoto = false
    @Published private(set) var finishedEarly = false
    @Published private(set) var running = false
    @Published private(set) var remaining = duration
    @Published private(set) var sessionStart: Date?
    @Published var finished = false {
        didSet {
            if !finished && !running {
                sessionStart = nil
                remaining = Self.duration
                finishedEarly = false
                completionDate = nil
            }
        }
    }

    var timeText: String {
        String(format: "%02d:%02d", remaining / 60, remaining % 60)
    }

    private let reminders: ReminderScheduling
    private let defaults: UserDefaults
    private let now: () -> Date
    private let preferenceKey = "listay.dailyReview.enabled"
    private let deadlineKey = "listay.dailyReview.deadline"
    private var revision = 0
    private var deadline: Date?
    private var completionDate: Date?
    private var ticker: Task<Void, Never>?
    private var backgrounded = false

    init(reminders: ReminderScheduling, defaults: UserDefaults, now: @escaping () -> Date = Date.init) {
        self.reminders = reminders
        self.defaults = defaults
        self.now = now
        super.init()
        if let saved = defaults.object(forKey: deadlineKey) as? Date {
            if saved > now() {
                deadline = saved
                sessionStart = saved.addingTimeInterval(-TimeInterval(Self.duration))
                running = true
                tick()
            } else {
                // Don't present a stale completion from yesterday on a cold launch.
                defaults.removeObject(forKey: deadlineKey)
            }
        }
    }

    func install() {
        UNUserNotificationCenter.current().delegate = self
    }

    /// Existing preferences (including an explicit opt-out) always win.
    var canOfferReminder: Bool {
        defaults.object(forKey: preferenceKey) == nil && !updatingReminder && !reminderDenied
    }

    func setReminder(_ enabled: Bool) async {
        guard !updatingReminder else { return }
        revision += 1
        updatingReminder = true
        defer { updatingReminder = false }
        reminderError = nil
        defaults.set(enabled, forKey: preferenceKey)
        guard enabled else {
            reminders.cancel()
            reminderEnabled = false
            return
        }
        do {
            var status = await reminders.permission()
            if status == .notDetermined {
                try await reminders.requestPermission()
                status = await reminders.permission()
            }
            reminderDenied = status == .denied
            guard !reminderDenied, status != .notDetermined else {
                reminderEnabled = false
                return
            }
            try await reminders.schedule()
            reminderEnabled = true
        } catch {
            reminderEnabled = false
            reminderError = "Не удалось включить напоминание. Попробуйте ещё раз."
        }
    }

    /// Reconcile system Settings changes without re-prompting or undoing an opt-out.
    func refresh() async {
        guard !updatingReminder else { return }
        revision += 1
        let token = revision
        let status = await reminders.permission()
        guard revision == token else { return }
        reminderDenied = status == .denied
        guard defaults.bool(forKey: preferenceKey), !reminderDenied, status != .notDetermined else {
            reminderEnabled = false
            return
        }
        let scheduled = await reminders.scheduled()
        guard revision == token else { return }
        if scheduled {
            reminderError = nil
            reminderEnabled = true
        } else {
            await setReminder(true)
        }
    }

    func sceneChanged(_ phase: ScenePhase) {
        if phase == .active {
            backgrounded = false
            tick()
            if let date = completionDate, !Calendar.current.isDate(date, inSameDayAs: now()) {
                finished = false
            }
            Task { await refresh() }
        } else if phase == .background {
            backgrounded = true
            ticker?.cancel()
            ticker = nil
        }
    }

    /// A notification or a new round only arms the timer. The currently
    /// displayed image, not the next prefetched image, starts the countdown.
    func prepareForPhoto() {
        tick()
        guard !running else { return }
        finished = false
        waitingForPhoto = true
    }

    func photoReady(_ id: String) {
        guard waitingForPhoto, !id.isEmpty, !backgrounded, !running else { return }
        start()
    }

    func endIfNeeded() {
        waitingForPhoto = false
        guard running else { return }
        let end = deadline ?? now()
        complete(early: end > now(), at: min(end, now()))
    }

    private func complete(early: Bool, at date: Date) {
        clearSession()
        finishedEarly = early
        remaining = 0
        completionDate = date
        finished = true
    }

    func start() {
        let current = now()
        if let deadline, deadline > current { return }
        waitingForPhoto = false
        finished = false
        sessionStart = current
        deadline = current.addingTimeInterval(TimeInterval(Self.duration))
        defaults.set(deadline, forKey: deadlineKey)
        running = true
        tick()
    }

    func stop() {
        waitingForPhoto = false
        clearSession()
        finished = false
    }

    private func clearSession() {
        ticker?.cancel()
        ticker = nil
        deadline = nil
        defaults.removeObject(forKey: deadlineKey)
        running = false
    }

    // Recompute from the deadline after delays and background suspension.
    // Align each wake-up with the next displayed second to avoid drift.
    func tick() {
        ticker?.cancel()
        ticker = nil
        guard let deadline else { return }
        let delta = min(TimeInterval(Self.duration), deadline.timeIntervalSince(now()))
        guard delta > 0 else {
            complete(early: false, at: deadline)
            return
        }
        remaining = Int(ceil(delta))
        guard !backgrounded else { return }
        let interval = delta - Double(remaining - 1)
        ticker = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: UInt64(max(0.001, interval) * 1_000_000_000)) }
            catch { return }
            guard !Task.isCancelled else { return }
            self?.tick()
        }
    }

    func handleTap(id: String, action: String) {
        guard id == EveningReminder.id, action == UNNotificationDefaultActionIdentifier else { return }
        openRequested = true
    }
}

extension Evening: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        guard notification.request.identifier == EveningReminder.id else { return [] }
        return [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        await handleTap(id: response.notification.request.identifier, action: response.actionIdentifier)
    }
}
