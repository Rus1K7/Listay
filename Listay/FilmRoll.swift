import SwiftUI
import Photos
#if os(iOS)
import UIKit
#endif

struct FilmRoll: View {
    @EnvironmentObject private var room: PhotoRoom
    @EnvironmentObject private var evening: Evening
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.scenePhase) private var scene
    @GestureState private var translation = CGSize.zero
    @State private var leaving: CGSize = .zero
    @State private var moving = false
    @State private var loaded: Set<String> = []
    @State private var confirmStop = false
    @AppStorage("listay.suggestSimilar") private var suggestSimilar = true
    @State private var matches: [Shot] = []
    #if targetEnvironment(simulator) && DEBUG
    @State private var previewOpened = false
    #endif

    private var searchTarget: Shot? {
        guard suggestSimilar, scene == .active, !room.busy, room.panel == nil, ready else { return nil }
        return deck.current
    }

    private var deck: ReviewDeck { room.deck }
    private var readyID: String? {
        guard !moving, let id = deck.current?.id, loaded.contains(id) else { return nil }
        return id
    }
    private var ready: Bool { readyID != nil }

    private func notifyReady() {
        guard let id = readyID else { return }
        let previous = evening.sessionStart
        evening.photoReady(id)
        if evening.running, evening.sessionStart != previous {
            room.syncSession(evening.sessionStart)
        }
    }

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.height < 670
            let gutter: CGFloat = geo.size.width < 355 ? 12 : 16
            let width = max(1, geo.size.width - 2 * gutter)
            VStack(spacing: 0) {
                header
                if let shot = deck.current {
                    stack(shot)
                        .frame(height: textSize.isAccessibilitySize ? geo.size.height * 0.39 : nil)
                        .padding(.top, compact ? 8 : 16)
                        .padding(.bottom, compact ? 16 : 24)
                    if textSize.isAccessibilitySize {
                        // Keep the card outside the scroll view so a downward swipe always opens albums.
                        ScrollView {
                            tray(shot, width: width, compact: compact).padding(.vertical, 4)
                        }
                    } else {
                        tray(shot, width: width, compact: compact)
                    }
                } else {
                    finish
                }
            }
            .padding(.horizontal, gutter)
            .padding(.top, compact ? 4 : 8).padding(.bottom, compact ? 4 : 6)
            .overlay(alignment: .top) {
                if let message = room.toast, translation == .zero, !moving {
                    confirmation(message, height: geo.size.height)
                        .padding(.top, compact ? 56 : 68).padding(.horizontal, gutter + 8)
                }
            }
        }
        // The next photo can already be in memory when it becomes the current one.
        .task(id: searchTarget, priority: .utility) {
            matches = []
            guard let target = searchTarget else { return }
            // Let the first full preview and the gesture loop run before speculative work.
            do { try await Task.sleep(nanoseconds: 100_000_000) } catch { return }
            let found = await room.findSimilar(target)
            guard !Task.isCancelled, searchTarget == target, found.count > 1 else { return }
            matches = found
            #if targetEnvironment(simulator) && DEBUG
            if !previewOpened, CommandLine.arguments.contains("-comparePreview") {
                previewOpened = true
                room.compare(found)
            }
            #endif
        }
        .onChange(of: readyID) { _ in notifyReady() }
        .onChange(of: evening.waitingForPhoto) { waiting in if waiting { notifyReady() } }
        .onChange(of: scene) { phase in
            // Let the app reconcile its background state and any PhotoKit permission changes first.
            if phase == .active {
                DispatchQueue.main.async {
                    if room.screen == .photos || room.demo { notifyReady() }
                }
            }
        }
        .disabled(room.busy)
        .confirmationDialog("Остановить таймер?", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("Остановить") { evening.stop() }
            Button("Продолжить разбор", role: .cancel) {}
        } message: { Text("Ваши решения сохранятся.") }
    }

    private func confirmation(_ message: String, height: CGFloat) -> some View {
        let text = Label(message, systemImage: "checkmark.circle.fill")
            .font(.subheadline.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
        return HStack(spacing: 4) {
            ViewThatFits(in: .vertical) {
                text.allowsHitTesting(false)
                ScrollView { text }
            }
            .frame(maxHeight: height * 0.22)
            .padding(.vertical, 10)
            Button { room.toast = nil } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }.accessibilityLabel("Скрыть сообщение")
        }
        .foregroundStyle(.white)
        .padding(.leading, 14).padding(.trailing, 2)
        .background(Ink.primaryFill, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: Ink.depth.opacity(0.18), radius: 8, y: 3)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Brand().minimumScaleFactor(0.78).lineLimit(1)
            Spacer(minLength: 0)
            Button(action: reviewBasket) {
                HStack(spacing: 7) {
                    Image(systemName: deck.basket.isEmpty ? "trash" : "trash.fill")
                        .font(.system(size: 17, weight: .medium))
                    Text("\(deck.basket.count)").monospacedDigit()
                        .font(.system(size: 16, weight: .semibold, design: .rounded))
                }
                .foregroundStyle(deck.basket.isEmpty ? Ink.paper : Ink.coral)
                .padding(.horizontal, 15).frame(minHeight: 44)
                .background(Ink.surface, in: Capsule())
                .shadow(color: Ink.depth.opacity(0.06), radius: 6, y: 2)
                .contentShape(Capsule())
            }
            .accessibilityLabel("Проверить корзину")
            .accessibilityValue("\(deck.basket.count) фото")
            Button { room.panel = .settings } label: {
                Image(systemName: "slider.horizontal.3").font(.system(size: 18, weight: .semibold))
                    .frame(width: 44, height: 44).background(Ink.surface, in: Circle())
                    .shadow(color: Ink.depth.opacity(0.06), radius: 6, y: 2)
                    .contentShape(Circle())
            }.accessibilityLabel("Настройки и напоминания")
        }.disabled(moving)
    }

    private func reviewBasket() {
        room.reviewing = true
    }

    private func tray(_ shot: Shot, width: CGFloat, compact: Bool) -> some View {
        VStack(spacing: compact ? 10 : 20) {
            details(shot, width: width).padding(.horizontal, 4)
            controls(shot, width: width, compact: compact)
        }.fixedSize(horizontal: false, vertical: true)
    }

    private var progress: String? {
        if evening.running { return "\(room.session.total) фото" }
        if room.demo { return "Фото \(deck.reviewed + 1) из \(deck.total)" }
        return nil
    }

    @ViewBuilder
    private func details(_ shot: Shot, width: CGFloat) -> some View {
        let date = Text(shot.caption)
            .font(.system(.title3, design: .rounded, weight: .bold)).tracking(-0.45)
        let context = Label(shot.context, systemImage: shot.isScreenshot ? "iphone" : shot.sample != nil ? "photo.on.rectangle" : "rectangle.stack")
        let secondary = Font.subheadline.weight(.medium)
        if textSize.isAccessibilitySize {
            let summary = VStack(alignment: .leading, spacing: 4) {
                context
                if let progress { Text(progress).monospacedDigit() }
            }
            .font(secondary).foregroundStyle(Ink.muted)
            .accessibilityElement(children: .combine)
            VStack(alignment: .leading, spacing: 8) {
                date
                if textSize <= .accessibility3 && width >= 353 {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) {
                            context
                            if let progress { Text("· \(progress)").monospacedDigit() }
                            Spacer(minLength: 0)
                            timer
                        }
                        .font(secondary).foregroundStyle(Ink.muted)
                        HStack(spacing: 8) {
                            summary
                            Spacer(minLength: 0)
                            timer
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            summary
                            timer
                        }
                    }
                } else {
                    summary
                    timer
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        } else if textSize > .large || width < 345 {
            // Reserve the entire first line for long dates. The timer never squeezes the title.
            VStack(alignment: .leading, spacing: 4) {
                date
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 3) {
                        ViewThatFits(in: .horizontal) {
                            context
                            Text(shot.context)
                        }
                        if let progress { Text(progress).monospacedDigit() }
                    }
                    .font(secondary).foregroundStyle(Ink.muted)
                    .accessibilityElement(children: .combine)
                    Spacer(minLength: 0)
                    timer
                }
            }
        } else {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 5) {
                    date
                    HStack(spacing: 5) {
                        context
                        if let progress { Text("· \(progress)").monospacedDigit() }
                    }
                    .font(secondary).foregroundStyle(Ink.muted)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                timer
            }
        }
    }

    private var timer: some View {
        Button {
            if evening.waitingForPhoto { evening.stop() }
            else if evening.running { confirmStop = true }
            else if ready {
                evening.start()
                room.syncSession(evening.sessionStart)
            }
        } label: {
            HStack(spacing: 8) {
                if evening.waitingForPhoto {
                    ProgressView().tint(Ink.accent).frame(width: 21, height: 21)
                } else {
                    ZStack {
                        Circle().stroke(Ink.accent.opacity(0.2), lineWidth: 2.4)
                        if evening.running {
                            Circle().trim(from: 0, to: CGFloat(evening.remaining) / CGFloat(Evening.duration))
                                .stroke(Ink.accent, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                        }
                        Image(systemName: evening.running ? "stop.fill" : "play.fill")
                            .font(.system(size: 9, weight: .bold))
                            .offset(x: evening.running ? 0 : 0.8)
                    }.frame(width: 21, height: 21)
                }
                Text(evening.waitingForPhoto ? "Отмена" : evening.running ? evening.timeText : "5 мин")
                    .font(.system(.body, design: .rounded, weight: .bold)).monospacedDigit()
            }
            .padding(.vertical, 6)
            .frame(minWidth: 78, minHeight: 46).fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 13).foregroundStyle(Ink.accent)
            .background(evening.running || evening.waitingForPhoto ? Ink.lilac : Ink.surface, in: Capsule())
            .shadow(color: Ink.depth.opacity(0.06), radius: 6, y: 2)
            .contentShape(Capsule())
        }
        .accessibilityLabel(evening.waitingForPhoto ? "Отменить запуск таймера" : evening.running ? "Остановить таймер" : "Начать разбор на пять минут")
        .accessibilityValue(evening.waitingForPhoto ? "Ожидаем загрузки фото" : evening.running ? "Осталось \(evening.timeText)" : "")
        .disabled(moving || (!ready && !evening.running && !evening.waitingForPhoto))
    }

    private func stack(_ shot: Shot) -> some View {
        GeometryReader { area in
            let size = CGSize(width: area.size.width, height: min(area.size.height, (area.size.width * 4 / 3).rounded()))
            ZStack {
                ForEach([deck.next, deck.current].compactMap { $0 }) { item in
                    card(item, isTop: item.id == shot.id, size: size)
                }
            }
            .frame(width: size.width, height: size.height)
            .shadow(color: Ink.depth.opacity(0.13), radius: 13, x: 0, y: 7)
            .overlay {
                if ready {
                    // This gesture surface stays in place while the photograph rotates and moves.
                    inspectOrSwipe(shot, width: size.width)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if suggestSimilar, ready, matches.count > 1, matches.first == shot {
                    similarButton
                        .padding(12)
                        .opacity(translation == .zero ? 1 : 0)
                        .allowsHitTesting(translation == .zero && !moving)
                }
            }
            .overlay(alignment: .top) {
                let move = moving ? leaving : translation
                if let intent = direction(at: move), max(abs(move.width), move.height) > 10 {
                    Stamp(choice: intent, confirmed: moving || committed(size.width) == intent)
                        .padding(.horizontal, 12).padding(.top, 16).allowsHitTesting(false)
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    private var similarButton: some View {
        Button {
            guard matches.first == deck.current, ready else { return }
            room.compare(matches)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 17, weight: .semibold))
                Text("Похожие · \(matches.count)")
                    .font(.system(.subheadline, design: .rounded, weight: .bold)).monospacedDigit()
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
            }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge).lineLimit(1).minimumScaleFactor(0.8)
            .foregroundStyle(.white).padding(.horizontal, 15).frame(minHeight: 44)
            .background(.black.opacity(0.67), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.24), lineWidth: 0.75))
            .contentShape(Capsule())
        }
        .accessibilityLabel("Сравнить похожие фотографии")
        .accessibilityValue("\(matches.count) фото, включая текущее")
        .accessibilityHint("Можно выбрать ненужные кадры для корзины")
        .accessibilityIdentifier("similar.open")
    }

    private func inspectOrSwipe(_ shot: Shot, width: CGFloat) -> some View {
        ZStack(alignment: .bottomTrailing) {
            Color.clear
            Image(systemName: "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white).frame(width: 44, height: 44)
                .background(.black.opacity(0.48), in: Circle())
                .padding(12)
                .opacity(translation == .zero ? 1 : 0)
        }
        .contentShape(RoundedRectangle(cornerRadius: 27, style: .continuous))
        .gesture(swipe(shot, width: width).exclusively(before:
            TapGesture().onEnded { inspect(shot) }
        ))
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { inspect(shot) }
        .accessibilityLabel("Рассмотреть. \(shot.accessibleCaption)")
        .accessibilityValue("\(deck.reviewed + 1) из \(deck.total)")
        .accessibilityHint("Также можно перелистывать кнопками под снимком")
    }

    private func direction(at offset: CGSize) -> Choice? {
        Choice.intent(x: Double(offset.width), y: Double(offset.height))
    }

    private func committed(_ width: CGFloat) -> Choice? {
        Choice.swipe(x: Double(translation.width), y: Double(translation.height), width: Double(width))
    }

    private func offset(for movement: CGSize) -> CGSize {
        guard let intent = direction(at: movement) else { return .zero }
        let factor: CGFloat = reduceMotion ? 0.10 : 1
        if intent == .album { return CGSize(width: 0, height: factor * min(84, movement.height * 0.60)) }
        return CGSize(width: movement.width * factor, height: 0)
    }

    private func card(_ shot: Shot, isTop: Bool, size: CGSize) -> some View {
        let move = moving ? leaving : translation
        let shift = offset(for: move)
        let lift = reduceMotion ? 0 : min(1, (abs(shift.width) + shift.height) / 135)
        let shape = RoundedRectangle(cornerRadius: 27, style: .continuous)
        let canDelay = isTop && deck.next != nil
        return Photograph(shot: shot, postpone: canDelay ? { room.postpone(shot.id) } : nil,
                          onPreviewFailure: { failed in
            if failed { loaded.remove(shot.id) }
        }) {
            guard deck.current?.id == shot.id || deck.next?.id == shot.id else { return }
            loaded.insert(shot.id)
        }
        .frame(width: size.width, height: size.height)
        .overlay {
            if !isTop {
                Ink.surface.opacity(0.64 * (1 - lift))
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(isTop ? 0.22 : 0.36), lineWidth: 1).allowsHitTesting(false))
        .contentShape(shape)
        .scaleEffect(isTop ? 1 : 0.92 + lift * 0.08, anchor: .bottom)
        .rotationEffect(.degrees(isTop && !reduceMotion ? Double(shift.width / max(1, size.width)) * 8 : 0))
        .offset(x: isTop ? shift.width : 0, y: isTop ? shift.height : 8 * (1 - lift))
        .animation(!reduceMotion && translation == .zero && !moving ? .easeOut(duration: 0.16) : nil,
                   value: translation == .zero && !moving)
        .allowsHitTesting(isTop && !moving && !ready)
        .accessibilityHidden(!isTop || moving || ready)
        .onDisappear { loaded.remove(shot.id) }
    }

    private func inspect(_ shot: Shot) {
        guard ready, deck.current?.id == shot.id, room.panel == nil, !room.busy else { return }
        room.panel = .inspect(shot)
    }

    private func swipe(_ shot: Shot, width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .updating($translation) { value, state, _ in state = value.translation }
            .onEnded { value in
                let t = value.translation
                guard let direction = Choice.swipe(x: Double(t.width), y: Double(t.height), width: Double(width)) else { return }
                act(direction, shot, from: t.width)
            }
    }

    private func act(_ choice: Choice, _ shot: Shot, from start: CGFloat = 0) {
        guard ready, deck.current?.id == shot.id, room.panel == nil, !room.busy else { return }
        #if os(iOS)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        #endif
        if reduceMotion || choice == .album {
            room.choose(choice, for: shot.id)
            return
        }
        moving = true
        leaving = CGSize(width: start, height: 0)
        withAnimation(.easeOut(duration: 0.17)) {
            leaving.width = choice == .keep ? 580 : -580
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.175) {
            room.choose(choice, for: shot.id)
            leaving = .zero
            moving = false
        }
    }

    private func controls(_ shot: Shot, width: CGFloat, compact: Bool) -> some View {
        let highlight = committed(width)
        let narrow = width < 325
        let layout = textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 6))
            : AnyLayout(HStackLayout(spacing: narrow ? 6 : 10))
        let rowHeight: CGFloat = textSize >= .xxLarge ? 58 : 46
        return VStack(spacing: compact ? 2 : 8) {
            layout {
                decision(.mark, shot, highlight == .mark, narrow: narrow)
                undoButton(narrow: narrow)
                decision(.keep, shot, highlight == .keep, narrow: narrow)
            }
            layout {
                Button { act(.album, shot) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.down").accessibilityHidden(true)
                        Text("В альбом")
                    }
                    .fixedSize(horizontal: !textSize.isAccessibilitySize, vertical: true)
                    .foregroundStyle(highlight == .album ? .white : Ink.accent)
                    .frame(maxWidth: .infinity, minHeight: rowHeight)
                    .background(highlight == .album ? Ink.primaryFill : .clear, in: Capsule())
                    .contentShape(Rectangle())
                }.opacity(ready ? 1 : 0.4).disabled(!ready)
                if !deck.basket.isEmpty {
                    Button(action: reviewBasket) {
                        Text("Проверить (\(deck.basket.count))")
                            .monospacedDigit().foregroundStyle(Ink.accent)
                            .frame(maxWidth: .infinity, minHeight: rowHeight)
                            .contentShape(Rectangle())
                    }
                    .disabled(moving)
                    .accessibilityLabel("Проверить всю корзину")
                    .accessibilityValue("\(deck.basket.count) фото")
                }
            }
            .font(.system(narrow ? .subheadline : .body, design: .rounded, weight: .semibold))
            .multilineTextAlignment(.center)
        }
    }

    private func undoButton(narrow: Bool) -> some View {
        let side: CGFloat = narrow ? 46 : 52
        return Button { room.undo() } label: {
            Group {
                if room.undoingAlbum {
                    ProgressView().tint(Ink.accent)
                } else {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(Ink.paper.opacity(deck.canUndo ? 1 : 0.35))
                }
            }
            .frame(width: side, height: side)
            .background(Ink.surface.opacity(deck.canUndo ? 1 : 0.66), in: Circle())
            .overlay(Circle().strokeBorder(Ink.line, lineWidth: 1))
            .contentShape(Circle())
        }
        .disabled(!deck.canUndo || moving || room.undoingAlbum)
        .accessibilityLabel(room.undoingAlbum ? "Убираем фото из альбома" : (deck.latest?.peers.isEmpty == false ? "Отменить решения по группе" : "Отменить последнее действие"))
    }

    private func decision(_ choice: Choice, _ shot: Shot, _ active: Bool, narrow: Bool) -> some View {
        let keep = choice == .keep
        let label = keep ? "Оставить" : "В корзину"
        let layout = textSize > .large && !textSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 4))
            : AnyLayout(HStackLayout(spacing: narrow ? 5 : 8))
        return Button { act(choice, shot) } label: {
            layout {
                Image(systemName: keep ? "checkmark" : "trash")
                    .font(.system(size: narrow ? 15 : 18, weight: keep ? .bold : .medium))
                    .foregroundStyle(keep ? .white : Ink.coral)
                    .frame(height: 20)
                Text(label)
                    .font(.system(narrow ? .subheadline : .body, design: .rounded, weight: .semibold))
            }
        }
        .buttonStyle(FilmButton(fill: keep ? Ink.primaryFill : Ink.surface, ink: keep ? .white : Ink.paper,
                                horizontalPadding: narrow ? 4 : 6))
        .overlay(RoundedRectangle(cornerRadius: 19, style: .continuous)
            .strokeBorder(active ? (keep ? Ink.paper : Ink.coral) : .clear, lineWidth: 2))
        .shadow(color: (keep ? Ink.primaryFill : Ink.depth).opacity(keep ? 0.18 : 0.06), radius: 8, y: 4)
        .disabled(!ready).accessibilityLabel(label)
        .accessibilityHint(keep ? "Сохранить фото и перейти к следующему" : "Отметить для проверки. Фото останется в медиатеке")
    }

    private var finish: some View {
        GeometryReader { area in
            ScrollView {
                VStack(spacing: 16) {
                    Image("Emblem").resizable().scaledToFit().frame(width: 96, height: 96).accessibilityHidden(true)
                    Text(deck.total > 0 ? "Всё разобрано" : "Нет новых фото")
                        .font(.system(.title, design: .rounded, weight: .bold))
                    Text(deck.basket.isEmpty
                         ? (room.demo ? "Примеры закончились. Теперь можно перейти к своим снимкам." : "В этой подборке нет избранных, скрытых фото и серий.")
                         : "В корзине \(deck.basket.count) фото. Проверьте их перед удалением.")
                        .foregroundStyle(Ink.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    if !deck.basket.isEmpty {
                        Button("Проверить корзину", action: reviewBasket).buttonStyle(FilmButton())
                    }
                    if deck.canUndo {
                        Button { room.undo() } label: {
                            if room.undoingAlbum {
                                ProgressView("Убираем фото из альбома…").tint(Ink.accent)
                            } else {
                                Text("Отменить последнее действие")
                            }
                        }.frame(minHeight: 44)
                    }
                    if room.demo {
                        Button("К своим фото") { evening.stop(); room.refresh() }.buttonStyle(FilmButton())
                        Button("Повторить демо") { evening.stop(); room.showDemo() }.frame(minHeight: 44).foregroundStyle(Ink.accent)
                    } else {
                        Button("Обновить ленту") { room.refresh() }.frame(minHeight: 44).foregroundStyle(Ink.accent)
                        if deck.reviewed > deck.basket.count {
                            Button("Показать оставленные заново") { room.panel = .settings }.frame(minHeight: 44)
                        }
                    }
                }
                .padding(16).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: area.size.height)
            }
        }
    }
}

private struct Stamp: View {
    let choice: Choice
    let confirmed: Bool
    var body: some View {
        let review = choice == .mark
        let direction = choice == .album ? "arrow.down" : choice == .keep ? "arrow.right" : "arrow.left"
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        Label(choice == .album ? "В альбом" : choice == .keep ? "Оставить" : "На проверку",
              systemImage: confirmed ? "checkmark.circle.fill" : direction)
            .font(.system(.headline, design: .rounded, weight: .bold))
            .foregroundStyle(confirmed && !review ? .white : Ink.paper)
            .padding(.vertical, 12).padding(.horizontal, 18)
            .background {
                shape.fill(confirmed && !review ? Ink.primaryFill : Ink.surface)
                if confirmed && review {
                    shape.fill(Ink.coral.opacity(0.12))
                    shape.strokeBorder(Ink.coral, lineWidth: 2)
                }
            }
            .shadow(color: Color.black.opacity(0.2), radius: 8, y: 2)
            .accessibilityHidden(true)
    }
}
