import SwiftUI
import Photos
#if os(iOS)
import UIKit
#endif

// The named assets carry matching light and dark variants, including launch.
enum Ink {
    static let base = Color("Canvas")
    static let surface = Color("Sheet")
    static let raised = Color("Inset")
    static let paper = Color("Text")
    static let muted = Color("Hint")
    static let accent = Color("Accent")
    static let primaryFill = Color("PrimaryFill")
    static let coral = Color("Danger")
    static let dangerFill = Color("DangerFill")
    static let apricot = Color("Apricot")
    static let line = Color("Hairline")
    static let depth = Color("Depth")
    static let lilac = Color("Lilac")
}

struct FilmButton: ButtonStyle {
    var fill = Ink.primaryFill
    var ink = Color.white
    var horizontalPadding: CGFloat = 12
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 19, style: .continuous)
        return configuration.label
            .font(.system(.body, design: .rounded, weight: .semibold))
            .multilineTextAlignment(.center)
            .padding(.horizontal, horizontalPadding).padding(.vertical, 11)
            .frame(maxWidth: .infinity, minHeight: 55)
            .foregroundStyle(ink)
            .background {
                shape.fill(fill)
                    .overlay(shape.fill(Color.black.opacity(configuration.isPressed && enabled ? 0.10 : 0)))
            }
            .contentShape(shape)
            .opacity(enabled ? 1 : 0.46)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.975 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct Brand: View {
    var body: some View {
        HStack(spacing: 7) {
            Image("Emblem").resizable().scaledToFit().frame(width: 38, height: 38)
                .accessibilityHidden(true)
            Text("Листай")
                .font(.system(size: 28, weight: .bold, design: .rounded)).tracking(-0.9)
                .foregroundStyle(Ink.paper)
        }.accessibilityElement(children: .combine)
    }
}

struct SettingsLink: View {
    var title = "Доступ к фото"
    @Environment(\.openURL) private var openURL
    var body: some View {
        Button {
            #if os(iOS)
            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            #endif
        } label: { Label(title, systemImage: "gearshape") }
    }
}

@main
@MainActor
struct ListayApp: App {
    @StateObject private var room = PhotoRoom()
    @StateObject private var evening = Evening.shared
    @Environment(\.scenePhase) private var scene

    init() {
        Evening.shared.install()
    }

    var body: some Scene {
        WindowGroup {
            Root().environmentObject(room).environmentObject(evening)
                .environment(\.locale, Locale(identifier: "ru_RU"))
                .onChange(of: scene) { phase in
                    room.sceneChanged(phase)
                    evening.sceneChanged(phase)
                }
        }
    }
}

struct Root: View {
    @AppStorage("listay.appearance") private var appearance = "system"
    @State private var offerReminder = false
    @State private var hasReviewedPhoto = false
    private var preferredTheme: ColorScheme? {
        switch appearance { case "light": return .light; case "dark": return .dark; default: return nil }
    }
    @EnvironmentObject private var room: PhotoRoom
    @EnvironmentObject private var evening: Evening

    private func consumeTap() {
        guard evening.openRequested, !room.busy else { return }
        evening.openRequested = false
        if room.demo { evening.stop() }
        room.notificationOpened()
        evening.prepareForPhoto()
        reconcileContent()
    }

    private func reconcileContent() {
        guard !room.busy else { return }
        switch room.screen {
        case .loading: return
        case .welcome, .progressIssue:
            if evening.running || evening.waitingForPhoto || evening.finished { evening.stop() }
        case .photos, .demo:
            if room.deck.current == nil { evening.endIfNeeded() }
        }
    }

    private func considerReminder() {
        guard room.screen == .photos, hasReviewedPhoto, room.panel == nil,
              !room.busy, room.notice == nil, !evening.waitingForPhoto,
              !evening.running, evening.canOfferReminder else { return }
        // Let a new user finish a short untimed set or their first timed round.
        if evening.finished || room.deck.current == nil || room.deck.reviewed >= 5 {
            offerReminder = true
        }
    }

    var body: some View {
        ZStack {
            Ink.base.ignoresSafeArea()
            switch room.screen {
            case .welcome: Welcome()
            case .loading: ProgressView("Собираем подборку…").tint(Ink.accent)
            case .progressIssue:
                VStack(spacing: 16) {
                    Image(systemName: "tray.and.arrow.down").font(.largeTitle).foregroundStyle(Ink.accent)
                    Text("Не удалось прочитать отметки").font(.title2.bold())
                    Text("Сохранённые данные не изменились. Попробуйте загрузить их ещё раз.")
                        .foregroundStyle(Ink.muted)
                    Button("Повторить") { room.refresh() }.buttonStyle(FilmButton())
                    Button("Попробовать на примерах") { room.showDemo() }
                        .foregroundStyle(Ink.accent).frame(minHeight: 44)
                }
                .multilineTextAlignment(.center).padding(24)
            case .photos, .demo:
                if evening.finished {
                    SessionSummary()
                } else {
                    #if targetEnvironment(simulator) && DEBUG
                    if CommandLine.arguments.contains("-compact") {
                        FilmRoll().frame(width: 320, height: 515).clipped().border(Ink.muted)
                    } else { FilmRoll() }
                    #else
                    FilmRoll()
                    #endif
                }
            }
        }
        .onAppear {
            #if targetEnvironment(simulator) && DEBUG
            if CommandLine.arguments.contains("-sampleRoll") {
                evening.stop()
                room.showDemo()
                let args = CommandLine.arguments
                if args.contains("-history") {
                    for _ in 0..<2 {
                        if let id = room.deck.current?.id { room.choose(.mark, for: id) }
                    }
                }
                if args.contains("-wait") { evening.prepareForPhoto() }
                if args.contains("-startTimer") || args.contains("-showResults") || args.contains("-showCurrent") {
                    evening.start()
                    room.syncSession(evening.sessionStart)
                }
                if CommandLine.arguments.contains("-marked"), let id = room.deck.current?.id { room.choose(.mark, for: id) }
                if CommandLine.arguments.contains("-kept"), let id = room.deck.current?.id { room.choose(.keep, for: id) }
                if CommandLine.arguments.contains("-showSettings") { room.panel = .settings }
                if CommandLine.arguments.contains("-showBasket") { room.panel = .basket }
                if args.contains("-cleared") {
                    room.reviewing = true
                    room.restoreAll(room.basketSelection)
                }
                if CommandLine.arguments.contains("-showPreview"), let shot = room.deck.current { room.panel = .inspect(shot) }
                if CommandLine.arguments.contains("-showAlbums"), let id = room.deck.current?.id {
                    room.choose(.album, for: id)
                }
                if args.contains("-showResults") || args.contains("-showCurrent") {
                    for choice in [Choice.keep, .mark, .keep] {
                        if let id = room.deck.current?.id { room.choose(choice, for: id) }
                    }
                    evening.endIfNeeded()
                    if args.contains("-showCurrent") {
                        room.basketSessionOnly = true
                        room.panel = .basket
                    }
                }
            } else { room.start() }
            #else
            room.start()
            #endif
            room.syncSession(evening.sessionStart)
            consumeTap()
            reconcileContent()
        }
        .onChange(of: evening.sessionStart) { room.syncSession($0) }
        .onChange(of: evening.openRequested) { _ in consumeTap() }
        .onChange(of: room.busy) { _ in consumeTap(); reconcileContent(); considerReminder() }
        .onChange(of: room.deck.current?.id) { _ in reconcileContent() }
        .onChange(of: room.deck.latest?.shot.id) { id in
            if id != nil && room.screen == .photos { hasReviewedPhoto = true; considerReminder() }
        }
        .onChange(of: room.panel?.id) { _ in considerReminder() }
        .onChange(of: evening.finished) { completed in
            if completed { considerReminder() }
        }
        .task(id: room.screen) {
            reconcileContent()
            if room.screen == .photos {
                await evening.refresh()
            }
        }
        .foregroundStyle(Ink.paper).tint(Ink.accent).buttonStyle(.plain)
        .preferredColorScheme(preferredTheme)
        .sheet(item: $room.panel) { panel in
            Group {
                switch panel {
                case .basket: Basket()
                case .settings: Preferences()
                case .album(let shot):
                    AlbumPicker(shot: shot)
                        .presentationDetents([.fraction(0.64), .large])
                case .inspect(let shot): Inspection(shot: shot)
                case .compare(let shots):
                    SimilarReview(shots: shots) { marks in
                        room.applyComparison(shots, marking: marks)
                    }
                    .disabled(room.busy)
                    .interactiveDismissDisabled(room.busy)
                }
            }.environmentObject(room).environmentObject(evening)
                .presentationDragIndicator(.visible)
                .preferredColorScheme(preferredTheme)
        }
        .alert("Листай", isPresented: Binding(get: {
            room.notice != nil && room.panel == nil
        }, set: { showing in
            if !showing { room.notice = nil }
        })) {
            Button("Готово", role: .cancel) { room.notice = nil }
        } message: { Text(room.notice ?? "") }
        .alert("Напоминать в 22:00?", isPresented: $offerReminder) {
            Button("Включить") { Task { await evening.setReminder(true) } }
            Button("Не сейчас", role: .cancel) { Task { await evening.setReminder(false) } }
        } message: {
            Text("Каждый вечер «Листай» предложит разобрать фото за пять минут. Это можно изменить в настройках.")
        }
    }
}

struct Welcome: View {
    @EnvironmentObject private var room: PhotoRoom
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        GeometryReader { area in
            let compact = area.size.height < 670
            let side = min(area.size.width * 0.4, area.size.height * 0.205, 182)
            ScrollView(showsIndicators: false) {
                VStack(spacing: compact ? 12 : 20) {
                    Brand()
                    Spacer(minLength: 0)
                    ZStack {
                        printPhoto("forest", side * 0.88)
                            .rotationEffect(.degrees(-16)).offset(x: -side * 0.55, y: 7)
                        printPhoto("cat", side * 0.88)
                            .rotationEffect(.degrees(15)).offset(x: side * 0.55, y: 7)
                        printPhoto("village", side).rotationEffect(.degrees(-3))
                    }
                    .padding(.vertical, compact ? 7 : 18)
                    .accessibilityHidden(true)
                    Spacer(minLength: 0)
                    VStack(spacing: 10) {
                        (Text("Пять минут") + Text("\nдля фото").foregroundColor(Ink.accent))
                            .font(.system(.largeTitle, design: .rounded, weight: .bold))
                            .tracking(-0.8).fixedSize(horizontal: false, vertical: true)
                        Text("Листайте снимки по одному. Перед удалением вы сможете проверить корзину.")
                            .foregroundStyle(Ink.muted).font(.body)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    let legend = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 6))
                    legend {
                        hint("arrow.left", "В корзину", Ink.coral)
                        hint("arrow.down", "В альбом", Ink.muted)
                        hint("arrow.right", "Оставить", Ink.accent)
                    }
                    .padding(.vertical, compact ? 2 : 8)
                    Spacer(minLength: 0)
                    VStack(spacing: 8) {
                        switch room.access {
                        case .denied, .restricted:
                            Text("Разрешите доступ к снимкам в настройках iPhone.")
                                .foregroundStyle(Ink.muted).font(.subheadline)
                            SettingsLink().buttonStyle(FilmButton())
                        default:
                            Text("Можно выбрать только часть фотографий.")
                                .foregroundStyle(Ink.muted).font(.footnote)
                                .fixedSize(horizontal: false, vertical: true)
                            Button { Task { await room.request() } } label: {
                                Label("Выбрать доступ к фото", systemImage: "photo.on.rectangle")
                            }.buttonStyle(FilmButton())
                        }
                        Button("Попробовать на примерах") { room.showDemo() }
                            .font(.body.weight(.semibold)).foregroundStyle(Ink.accent)
                            .frame(maxWidth: .infinity, minHeight: 46).contentShape(Rectangle())
                    }
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, compact ? 16 : 24)
                .padding(.top, compact ? 8 : 16).padding(.bottom, 8)
                .frame(maxWidth: .infinity, minHeight: area.size.height)
            }.disabled(room.busy)
        }
    }

    private func hint(_ icon: String, _ text: String, _ ink: Color) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon).foregroundStyle(ink).font(.title3.bold())
            Text(text).font(.system(.subheadline, design: .rounded, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.82)
        }.frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((icon == "arrow.left" ? "Влево, " : icon == "arrow.down" ? "Вниз, " : "Вправо, ") + text)
    }

    private func printPhoto(_ name: String, _ width: CGFloat) -> some View {
        Image(name).resizable().scaledToFill().frame(width: width, height: width * 1.28)
            .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            .padding(6)
            .background(.white, in: RoundedRectangle(cornerRadius: 21, style: .continuous))
            .shadow(color: Ink.depth.opacity(0.18), radius: 11, x: 0, y: 7)
    }
}
