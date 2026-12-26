import SwiftUI
import Photos
#if os(iOS)
import UIKit
#endif

enum Library {
    static func eligible(_ asset: PHAsset) -> Bool {
        asset.mediaType == .image && !asset.isHidden && !asset.isFavorite &&
            asset.burstIdentifier == nil && asset.canPerform(.delete)
    }

    static func shot(_ asset: PHAsset) -> Shot {
        Shot(id: asset.localIdentifier, date: asset.creationDate,
             isScreenshot: asset.mediaSubtypes.contains(.photoScreenshot), modified: asset.modificationDate,
             burstID: asset.burstIdentifier, pixelWidth: asset.pixelWidth, pixelHeight: asset.pixelHeight)
    }

    static func photos() -> [Shot] {
        let options = PHFetchOptions()
        options.includeHiddenAssets = false
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        let result = PHAsset.fetchAssets(with: .image, options: options)
        var shots = [Shot]()
        shots.reserveCapacity(result.count)
        result.enumerateObjects { asset, _, _ in
            if eligible(asset) { shots.append(shot(asset)) }
        }
        return shots
    }

    // Reject the whole request if even one item changed eligibility during review.
    static func validatedAssets(_ selection: BasketSelection) -> [PHAsset]? {
        let ids = selection.all.map(\.id)
        let requested = Set(selection.ids)
        guard !requested.isEmpty, requested.count == selection.selected.count,
              ids.count == Set(ids).count else { return nil }
        let result = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var assets: [String: PHAsset] = [:]
        result.enumerateObjects { asset, _, _ in
            if eligible(asset) { assets[asset.localIdentifier] = asset }
        }
        guard assets.count == ids.count, selection.all.allSatisfy({ item in
            guard let asset = assets[item.id] else { return false }
            return shot(asset) == item
        }) else { return nil }
        // Check the whole basket, but hand PhotoKit only the explicitly confirmed subset.
        let chosen = selection.ids.compactMap { assets[$0] }
        guard chosen.count == requested.count, Set(chosen.map(\.localIdentifier)) == requested else { return nil }
        return chosen
    }
}

private enum LocalProgress {
    static let queue = DispatchQueue(label: "Listay.progress", qos: .utility)
    static var url: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("selection-v1.json")
    }

    static func load() -> ProgressRecord? {
        ProgressRecord.read(from: url)
    }

    static func save(_ record: ProgressRecord, failure: @escaping () -> Void) {
        queue.async {
            do {
                var folder = url.deletingLastPathComponent()
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try folder.setResourceValues(values)
                let data = try JSONEncoder().encode(record)
                try data.write(to: url, options: .atomic)
            } catch {
                DispatchQueue.main.async(execute: failure)
            }
        }
    }
}

@MainActor
final class PhotoRoom: ObservableObject {
    enum Screen { case welcome, loading, photos, demo, progressIssue }
    @Published private(set) var screen: Screen = .welcome
    @Published private(set) var deck = ReviewDeck()
    private var search = SimilarSearch([])
    @Published private(set) var access: PHAuthorizationStatus = .notDetermined
    @Published private(set) var busy = false
    @Published private(set) var checkingLibrary = false
    @Published private(set) var undoingAlbum = false
    @Published var notice: String?
    enum Panel: Identifiable {
        case basket, settings, album(Shot), inspect(Shot), compare([Shot])
        var id: String {
            switch self {
            case .basket: return "basket"
            case .settings: return "settings"
            case .album(let shot): return "album-" + shot.id
            case .inspect(let shot): return "inspect-" + shot.id
            case .compare(let shots): return "compare-" + (shots.first?.id ?? "")
            }
        }
    }

    @Published var panel: Panel? {
        didSet {
            if oldValue?.id != panel?.id {
                basketRevision = UUID()
                restoreUndo = nil
            }
        }
    }
    @Published var basketSessionOnly = false {
        didSet {
            if oldValue != basketSessionOnly { basketRevision = UUID() }
        }
    }
    @Published private(set) var previewFailures: Set<String> = []
    @Published private(set) var basketRevision = UUID()
    private struct RestoreUndo {
        let deck: ReviewDeck
        let session: SessionLog
        let sessionOnly: Bool
        let count: Int
    }
    private var restoreUndo: RestoreUndo?
    var reversibleCount: Int { restoreUndo?.count ?? 0 }

    var basketSelection: BasketSelection {
        BasketSelection(all: deck.basket, marks: session.markedIDs,
                        sessionOnly: basketSessionOnly, revision: basketRevision)
    }
    @Published var toast: String?
    @Published private(set) var session = SessionLog()
    @Published private(set) var albumError: String?
    let shelf = AlbumShelf()
    private var demoAlbumID: String?
    private var toastTask: Task<Void, Never>?
    private let statsKey = "listay.current.session.v1"
    private let recentKey = "listay.recent.album"
    var lastAlbumID: String? { demo ? demoAlbumID : UserDefaults.standard.string(forKey: recentKey) }
    var reviewing: Bool {
        get { if case .basket = panel { return true }; return false }
        set {
            if newValue {
                basketSessionOnly = false
                panel = .basket
            } else if reviewing {
                panel = nil
            }
        }
    }

    func syncSession(_ start: Date?) {
        guard session.start != start else { return }
        basketRevision = UUID()
        restoreUndo = nil
        if let start, let data = UserDefaults.standard.data(forKey: statsKey),
           let saved = try? JSONDecoder().decode(SessionLog.self, from: data),
           let previous = saved.start, abs(start.timeIntervalSince(previous)) < 0.01 {
            session = saved
        } else {
            session = SessionLog(start)
        }
        if screen == .photos || demo { session.reconcileMarks(with: deck.basket) }
        UserDefaults.standard.removeObject(forKey: statsKey)
    }

    func notificationOpened() {
        guard !busy else { return }
        panel = nil
        if demo { refresh() }
    }

    private func announce(_ message: String) {
        toastTask?.cancel()
        toast = message
        #if os(iOS)
        if UIAccessibility.isVoiceOverRunning {
            UIAccessibility.post(notification: .announcement, argument: message)
        }
        #endif
        toastTask = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 6_000_000_000) } catch { return }
            self?.toast = nil
        }
    }
    private var revision = 0
    private var pendingSave: DispatchWorkItem?
    private var needsSave = false
    private var hasLoaded = false
    private var mixDate: Date?
    private var backgrounded = false
    private var sceneActive = true
    private var saveWarningShown = false
    var demo: Bool { screen == .demo }
    var permitted: Bool { access == .authorized || access == .limited }

    func start() {
        guard !hasLoaded else { return }
        hasLoaded = true
        refresh()
    }

    func sceneChanged(_ phase: ScenePhase) {
        sceneActive = phase == .active
        if !sceneActive { basketRevision = UUID() }
        if phase == .background {
            backgrounded = true
            saveNow()
            if session.start != nil, let data = try? JSONEncoder().encode(session) {
                UserDefaults.standard.set(data, forKey: statsKey)
            }
        } else if sceneActive { checkOnReturn() }
    }

    private func finishOperation() {
        busy = false
        if sceneActive { checkOnReturn() }
    }

    private func checkOnReturn() {
        guard !busy else { return }
        let shouldCheck = backgrounded
        backgrounded = false
        guard !demo else { return }
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        if status != access {
            if reviewing { notice = "Доступ к фото изменился. Проверьте корзину ещё раз." }
            refresh()
            return
        }
        let now = Date()
        let newDay = mixDate.map { !Calendar.current.isDate($0, inSameDayAs: now) } ?? true
        guard shouldCheck || newDay, permitted, screen == .photos else { return }
        checkingLibrary = true
        busy = true
        let previous = deck
        let limited = access == .limited
        let preserveCard = !newDay || panel != nil
        // Keep the existing sheet and its @State alive while rechecking access.
        // Do not replace the deck or reset scroll positions on an unchanged fetch.
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> (ReviewDeck, SimilarSearch)? in
                let shots = Library.photos()
                guard newDay || !previous.containsSamePhotos(shots) else { return nil }
                var fresh = ReviewDeck(DailyMix.arrange(shots, now: now),
                                       record: previous.persistenceRecord, limited: limited)
                fresh.carryHistory(previous, verifying: shots)
                if preserveCard { fresh.resume(at: previous.current) }
                return (fresh, SimilarSearch(shots))
            }.value
            checkingLibrary = false
            guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == access else {
                busy = false
                refresh()
                return
            }
            mixDate = now
            if let (result, updatedSearch) = result {
                search = updatedSearch
                restoreUndo = nil
                basketRevision = UUID()
                switch panel {
                case .album(let shot), .inspect(let shot):
                    if result.current != shot {
                        panel = nil
                        notice = "Снимок изменился или больше недоступен. Проверьте подборку ещё раз."
                    }
                case .compare(let shots) where !result.accepts(shots):
                    panel = nil
                    notice = "Состав похожих фото изменился. Откройте сравнение заново."
                case .basket where result.basket != previous.basket:
                    panel = nil
                    notice = "Состав корзины изменился. Проверьте отметки ещё раз."
                default: break
                }
                deck = result
                session.reconcileMarks(with: deck.basket)
                previewFailures.formIntersection(deck.basket.map(\.id))
            }
            finishOperation()
        }
    }

    private func resetBasket() {
        restoreUndo = nil
        previewFailures = []
        basketRevision = UUID()
        basketSessionOnly = false
    }

    func request() async {
        guard !busy else { return }
        busy = true
        _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        busy = false
        refresh()
    }

    func showDemo(_ examples: [Shot] = Shot.practice) {
        guard !busy else { return }
        saveNow()
        resetBasket()
        revision += 1
        deck = ReviewDeck(examples)
        search = SimilarSearch(examples)
        panel = nil
        screen = .demo
    }

    func refresh(resetKept: Bool = false) {
        guard !busy else { return }
        saveNow()
        restoreUndo = nil
        basketRevision = UUID()
        revision += 1
        let expected = revision
        access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        panel = nil
        guard permitted else {
            resetBasket()
            deck = ReviewDeck()
            search = SimilarSearch([])
            screen = .welcome
            return
        }
        let old: ReviewDeck? = screen == .photos ? deck : nil
        let existing = old?.persistenceRecord
        let limited = access == .limited
        let now = Date()
        screen = .loading
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> (ReviewDeck, SimilarSearch)? in
                guard var saved = existing ?? LocalProgress.queue.sync(execute: { LocalProgress.load() }) else { return nil }
                if resetKept { saved.kept.removeAll() }
                let shots = Library.photos()
                var fresh = ReviewDeck(DailyMix.arrange(shots, now: now), record: saved, limited: limited)
                if let old, !resetKept { fresh.carryHistory(old, verifying: shots) }
                return (fresh, SimilarSearch(shots))
            }.value
            guard expected == revision else { return }
            guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == access else {
                refresh()
                return
            }
            guard let (result, updatedSearch) = result else {
                search = SimilarSearch([])
                deck = ReviewDeck()
                screen = .progressIssue
                return
            }
            search = updatedSearch
            deck = result
            mixDate = now
            screen = .photos
            previewFailures.formIntersection(result.basket.map(\.id))
            session.reconcileMarks(with: result.basket)
            if resetKept { changed(); saveNow() }
        }
    }

    func findSimilar(_ shot: Shot) async -> [Shot] {
        guard sceneActive, !busy, panel == nil, deck.current == shot else { return [] }
        let worker = search
        let matches = await worker.find(shot, excluding: deck.decidedIDs)
        guard !Task.isCancelled, worker === search, sceneActive, !busy, panel == nil,
              deck.current == shot, !matches.isEmpty else { return [] }
        deck.bringTogether(matches)
        return matches
    }

    func compare(_ shots: [Shot]) {
        guard sceneActive, !busy, panel == nil, deck.accepts(shots) else { return }
        toast = nil
        panel = .compare(shots)
    }

    func applyComparison(_ shots: [Shot], marking marks: Set<String>) -> Bool {
        guard sceneActive, !busy, case .compare(let original) = panel, original == shots,
              demo || (screen == .photos && permitted && PHPhotoLibrary.authorizationStatus(for: .readWrite) == access),
              deck.compare(shots, marking: marks) else { return false }
        for shot in shots {
            session.record(marks.contains(shot.id) ? .mark : .keep, id: shot.id)
        }
        changed()
        saveNow()
        announce(marks.isEmpty ? "Все фото оставлены" :
            "В корзине +\(marks.count) · Оставлено \(shots.count - marks.count)")
        return true
    }

    func postpone(_ id: String) {
        guard !busy, panel == nil, deck.current?.id == id, deck.next != nil else { return }
        deck.postpone(id)
        announce("Вернёмся к фото позже")
    }

    func choose(_ choice: Choice, for id: String) {
        guard !busy, panel == nil, screen == .photos || demo,
              let shot = deck.current, shot.id == id else { return }
        toast = nil
        if choice == .album {
            albumError = nil
            panel = .album(shot)
        } else if deck.choose(choice, for: id) {
            session.record(choice, id: id)
            changed()
        }
    }

    func undo() {
        guard !busy, panel == nil, let last = deck.latest else { return }
        toast = nil
        if let placement = last.placement, placement.added {
            undoingAlbum = true
            busy = true
            Task {
                defer { undoingAlbum = false; finishOperation() }
                do {
                    try await shelf.undo(placement, shot: last.shot, demo: demo)
                    guard deck.latest == last, deck.undo(removedFrom: placement.albumID) else { return }
                    session.undo(last.shot.id)
                    changed()
                    announce("Фото убрано из альбома")
                } catch {
                    notice = "Не удалось убрать снимок из альбома. Фото осталось в медиатеке."
                }
            }
        } else if deck.undo() {
            for member in last.members { session.undo(member.id) }
            changed()
            if !last.peers.isEmpty { announce("Решения по группе отменены") }
        }
    }

    func file(_ shot: Shot, to destination: Destination) async {
        guard !busy, let current = deck.current, current.id == shot.id,
              case .album(let selected) = panel, selected.id == shot.id else { return }
        busy = true
        albumError = nil
        defer { finishOperation() }
        do {
            let placement = try await shelf.add(current, to: destination, demo: demo)
            guard deck.choose(.album, for: current.id, placement: placement) else { return }
            session.record(.album, id: current.id)
            if demo { demoAlbumID = placement.albumID }
            else { UserDefaults.standard.set(placement.albumID, forKey: recentKey) }
            changed()
            saveNow()
            panel = nil
            announce(placement.added ? "Добавлено в «\(placement.name)»" : "Уже в «\(placement.name)»")
        } catch {
            albumError = (error as? AlbumError)?.errorDescription ?? AlbumError.denied.errorDescription
        }
    }

    func previewChanged(_ shot: Shot, failed: Bool) {
        guard reviewing, previewFailures.contains(shot.id) != failed,
              deck.basket.contains(shot) else { return }
        if failed { previewFailures.insert(shot.id) }
        else { previewFailures.remove(shot.id) }
        basketRevision = UUID()
    }

    func restore(_ id: String) {
        guard !busy, sceneActive, reviewing,
              basketSelection.selected.contains(where: { $0.id == id }) else { return }
        restoreUndo = RestoreUndo(deck: deck, session: session, sessionOnly: basketSessionOnly, count: 1)
        deck.restore(id)
        session.restore(id)
        basketRevision = UUID()
        changed()
    }

    func restoreAll(_ selection: BasketSelection) {
        guard !busy, sceneActive, reviewing, selection == basketSelection else { return }
        // Value copies retain the exact order, bounded undo history and session tally.
        // This checkpoint lives only in this sheet, never in the progress file.
        let previous = RestoreUndo(deck: deck, session: session, sessionOnly: selection.sessionOnly,
                                   count: selection.selected.count)
        guard deck.remove(selection, keeping: true) else { return }
        restoreUndo = previous
        for id in selection.ids { session.restore(id) }
        basketRevision = UUID()
        changed()
    }

    func returnMarks() {
        guard !busy, sceneActive, reviewing, let previous = restoreUndo,
              previous.session.start == session.start else { return }
        restoreUndo = nil
        deck = previous.deck
        session = previous.session
        basketSessionOnly = previous.sessionOnly
        basketRevision = UUID()
        changed()
    }

    private func changed() {
        guard screen == .photos else { return }
        needsSave = true
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func saveNow() {
        pendingSave?.cancel()
        pendingSave = nil
        guard screen == .photos, needsSave else { return }
        needsSave = false
        LocalProgress.save(deck.persistenceRecord) { [weak self] in
            guard let self, !self.saveWarningShown else { return }
            self.saveWarningShown = true
            self.notice = "Не удалось записать прогресс. После перезапуска часть снимков может появиться снова."
        }
    }

    // Older demo callers supply an entire basket. Never accept bare IDs for real assets.
    func confirmDeletion(_ requested: [String]) async {
        guard demo, !basketSessionOnly, deck.matches(requested) else { return }
        await confirmDeletion(basketSelection)
    }

    private func validRequest(_ selection: BasketSelection) -> Bool {
        reviewing && sceneActive && (demo || (screen == .photos && permitted))
            && selection == basketSelection && !selection.selected.isEmpty
            && previewFailures.isDisjoint(with: selection.ids)
    }

    // Recheck the same immutable scope and entire basket on both sides of the await.
    func confirmDeletion(_ selection: BasketSelection) async {
        guard !busy, validRequest(selection) else { return }
        let requested = selection.ids
        if demo {
            guard deck.remove(selection, keeping: false) else { return }
            session.deleted(requested)
            reviewing = false
            notice = "Убрано примеров: \(requested.count). Ваши фотографии не менялись."
            return
        }
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == access else {
            refresh()
            notice = "Доступ к фото изменился. Удаление отменено. Проверьте корзину ещё раз."
            return
        }
        busy = true
        saveNow()
        let assets = await Task.detached(priority: .userInitiated) {
            Library.validatedAssets(selection)
        }.value
        guard let assets, PHPhotoLibrary.authorizationStatus(for: .readWrite) == access else {
            busy = false
            refresh()
            notice = "Состав медиатеки или права доступа изменились. Удаление отменено. Проверьте корзину ещё раз."
            return
        }
        guard validRequest(selection), !Task.isCancelled else {
            finishOperation()
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(assets as NSArray)
            }
            deck.remove(selection, keeping: false)
            session.deleted(requested)
            changed()
            saveNow()
            reviewing = false
            notice = "Удалено фото: \(requested.count). Обычно они ещё 30 дней хранятся в альбоме «Недавно удалённые»."
        } catch {
            reviewing = false
            notice = "Удаление не выполнено. Отметки сохранены. Вы можете проверить корзину и повторить попытку."
        }
        finishOperation()
    }
}
