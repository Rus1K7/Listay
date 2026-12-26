import SwiftUI
import Photos

struct PanelTitle: View {
    let title: String
    var close = "Готово"
    var count: Int? = nil
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 9) {
                Text(title)
                    .font(.system(.title, design: .rounded, weight: .bold))
                    .tracking(-0.5).minimumScaleFactor(0.82)
                if let count {
                    Text("\(count)").monospacedDigit()
                        .font(.system(.subheadline, design: .rounded, weight: .bold))
                        .foregroundStyle(Ink.accent)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Ink.accent.opacity(0.11), in: Capsule())
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Button { dismiss() } label: {
                Text(close).font(.body.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            .layoutPriority(1).foregroundStyle(Ink.accent)
        }
        .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 8)
    }
}

private extension View {
    func panelSurface() -> some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return background(Ink.surface, in: shape)
            .overlay(shape.strokeBorder(Ink.line, lineWidth: 0.75).allowsHitTesting(false))
    }
}

private struct PanelIcon: View {
    let symbol: String
    var tint = Ink.accent

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 18, weight: .medium))
            .foregroundStyle(tint).frame(width: 38, height: 38)
            .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityHidden(true)
    }
}

struct AlbumPicker: View {
    @EnvironmentObject private var room: PhotoRoom
    let shot: Shot
    @State private var choices: [Album]?
    @State private var newName = ""
    @State private var search = ""
    @State private var creating = false
    @State private var submitting = false
    @FocusState private var nameFocused: Bool

    private var name: String { newName.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var blocked: Bool { room.busy || submitting }
    private var duplicate: Bool {
        choices?.contains { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame } == true
    }

    private func submit(_ destination: Destination) {
        guard !blocked else { return }
        nameFocused = false
        submitting = true
        Task {
            await room.file(shot, to: destination)
            submitting = false
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            PanelTitle(title: "В альбом", close: "Отмена")
            if blocked {
                ProgressView(room.checkingLibrary ? "Проверяем доступ…" : "Добавляем фото…").tint(Ink.accent)
                    .frame(maxWidth: .infinity, minHeight: 56)
            } else if let error = room.albumError {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.subheadline).foregroundStyle(Ink.coral)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 20).padding(.bottom, 12)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    photoDetails
                    if room.access == .limited && !room.demo {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("При ограниченном доступе видны только альбомы, созданные в «Листай».")
                                .font(.subheadline).foregroundStyle(Ink.muted)
                            SettingsLink().foregroundStyle(Ink.accent).frame(minHeight: 44)
                        }
                    }
                    if let choices {
                        creator
                        if !choices.isEmpty { destinations(choices) }
                    } else {
                        ProgressView().tint(Ink.accent).frame(maxWidth: .infinity, minHeight: 60)
                            .accessibilityLabel("Загружаем альбомы")
                    }
                }
                .padding(.horizontal, 20).padding(.vertical, 12)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .foregroundStyle(Ink.paper).background(Ink.base.ignoresSafeArea())
        .disabled(blocked).interactiveDismissDisabled(blocked).buttonStyle(.plain)
        .tint(Ink.accent)
        .task {
            var results = await room.shelf.albums(demo: room.demo)
            if let index = results.firstIndex(where: { $0.id == room.lastAlbumID }) {
                let recent = results.remove(at: index)
                results.insert(recent, at: 0)
            }
            choices = results
            if results.isEmpty { creating = true }
        }
    }

    private var photoDetails: some View {
        HStack(spacing: 15) {
            Photograph(shot: shot, thumbnail: true)
                .frame(width: 78, height: 86)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            VStack(alignment: .leading, spacing: 5) {
                Text(shot.caption).font(.headline)
                Text(room.demo ? "В демо меняются только примеры." :
                        "Фото останется в медиатеке. Копии не будет.")
                    .foregroundStyle(Ink.muted).font(.subheadline)
            }.fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var creator: some View {
        if creating {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Image(systemName: "folder.badge.plus").foregroundStyle(Ink.accent)
                    TextField("Название альбома", text: $newName).textFieldStyle(.plain)
                        .focused($nameFocused)
                        .submitLabel(.done).onSubmit {
                            if !name.isEmpty && !duplicate { submit(.create(name)) }
                        }
                    if choices?.isEmpty == false {
                        Button {
                            nameFocused = false
                            creating = false
                            newName = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(Ink.muted)
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }.accessibilityLabel("Отменить создание альбома")
                    }
                }
                .padding(.leading, 16).padding(.trailing, 6)
                .frame(minHeight: 54).panelSurface()
                if duplicate {
                    Text("Такой альбом уже есть. Выберите его в списке ниже.")
                        .foregroundStyle(Ink.muted).font(.footnote)
                }
                Button("Создать и добавить") { submit(.create(name)) }
                    .buttonStyle(FilmButton()).disabled(name.isEmpty || duplicate)
            }
        } else {
            Button {
                search = ""
                creating = true
                nameFocused = true
            } label: {
                Label("Новый альбом", systemImage: "plus")
            }.buttonStyle(FilmButton(fill: Ink.accent.opacity(0.11), ink: Ink.accent))
        }
    }

    private func destinations(_ albums: [Album]) -> some View {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = query.isEmpty ? albums : albums.filter { $0.name.localizedStandardContains(query) }
        return VStack(alignment: .leading, spacing: 10) {
            if albums.count > 6 && !creating {
                HStack(spacing: 9) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Ink.muted)
                    TextField("Найти альбом", text: $search)
                        .textFieldStyle(.plain).submitLabel(.search)
                        .autocorrectionDisabled()
                    if !search.isEmpty {
                        Button { search = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(Ink.muted)
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }.accessibilityLabel("Очистить поиск")
                    }
                }.padding(.leading, 16).padding(.trailing, 6)
                    .frame(minHeight: 48).panelSurface()
            }
            if matches.isEmpty {
                Text("Альбом не найден").font(.subheadline).foregroundStyle(Ink.muted)
                    .frame(maxWidth: .infinity, minHeight: 52)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(matches) { album in
                        if album.id != matches.first?.id {
                            Divider().padding(.leading, 66)
                        }
                        Button { submit(.existing(album)) } label: {
                            HStack(spacing: 12) {
                                PanelIcon(symbol: "rectangle.stack")
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(album.name).font(.body.weight(.medium))
                                        .multilineTextAlignment(.leading)
                                    if album.id == room.lastAlbumID {
                                        Text("Недавний").font(.footnote).foregroundStyle(Ink.muted)
                                    }
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "plus").foregroundStyle(Ink.accent)
                                    .font(.body.weight(.medium)).accessibilityHidden(true)
                            }.padding(.horizontal, 16).padding(.vertical, 12)
                                .contentShape(Rectangle())
                        }
                        .accessibilityHint("Добавить фото в этот альбом")
                    }
                }.panelSurface()
            }
        }
    }
}

private struct SettingsRowStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 12) {
            configuration.icon.foregroundStyle(Ink.accent).frame(width: 24)
            configuration.title.multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .font(.body.weight(.medium))
        .frame(minHeight: 52).padding(.horizontal, 16).padding(.vertical, 2)
        .contentShape(Rectangle())
    }
}

struct Preferences: View {
    @EnvironmentObject private var room: PhotoRoom
    @EnvironmentObject private var evening: Evening
    @Environment(\.dynamicTypeSize) private var typeSize
    @AppStorage("listay.appearance") private var appearance = "system"
    @AppStorage("listay.suggestSimilar") private var suggestSimilar = true
    @State private var confirmReset = false

    var body: some View {
        VStack(spacing: 0) {
            PanelTitle(title: "Настройки")
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    themes
                    if room.demo { demoNotice } else { reminders }
                    VStack(alignment: .leading, spacing: 10) {
                        Toggle(isOn: $suggestSimilar) {
                            HStack(spacing: 12) {
                                PanelIcon(symbol: "photo.on.rectangle.angled")
                                heading("Похожие фото")
                            }
                        }
                        .toggleStyle(.switch).tint(Ink.primaryFill)
                        Text("Сравниваем соседние кадры на iPhone. Нажмите «Похожие» на фото или листайте их по одному. В корзину попадут только выбранные вами снимки.")
                            .foregroundStyle(Ink.muted).font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true)
                    }.padding(16).panelSurface()
                    VStack(alignment: .leading, spacing: 9) {
                        heading("Подборка дня")
                        Text("Чередуем разные даты, снимки экрана и фото этого дня из прошлых лет. Пропускаем уже просмотренные кадры, избранное, скрытые фото, серии и видео.")
                            .foregroundStyle(Ink.muted).font(.subheadline)
                            .fixedSize(horizontal: false, vertical: true).lineSpacing(2)
                    }
                    if !room.demo { libraryActions }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 22)
            }
        }
        .background(Ink.base.ignoresSafeArea()).foregroundStyle(Ink.paper)
        .buttonStyle(.plain).tint(Ink.accent)
        .confirmationDialog("Снова показать оставленные фотографии?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Показать заново") { evening.stop(); room.refresh(resetKept: true) }
            Button("Отмена", role: .cancel) {}
        } message: { Text("Альбомы, фото и содержимое корзины сохранятся. Текущий таймер остановится.") }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.system(.headline, design: .rounded, weight: .semibold))
            .accessibilityAddTraits(.isHeader)
    }

    private var themes: some View {
        let layout = typeSize > .xLarge ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
        return VStack(alignment: .leading, spacing: 10) {
            heading("Оформление")
            layout {
                themeButton("Системная", "circle.lefthalf.filled", "system")
                themeButton("Светлая", "sun.max.fill", "light")
                themeButton("Тёмная", "moon.fill", "dark")
            }
            .padding(4).panelSurface()
        }
    }

    private func themeButton(_ title: String, _ symbol: String, _ key: String) -> some View {
        let selected = appearance == key
        let layout = typeSize > .xLarge ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 6))
        return Button { appearance = key } label: {
            layout {
                Image(systemName: symbol).font(.body.weight(.medium))
                    .foregroundStyle(selected ? .white : Ink.muted)
                Text(title).font(.subheadline.weight(.semibold))
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(selected ? Color.white : Ink.paper)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(selected ? Ink.primaryFill : Color.clear,
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(Rectangle())
        }
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var demoNotice: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                PanelIcon(symbol: "play.rectangle")
                heading("Деморежим")
            }
            Text("Ваши фотографии не меняются. Чтобы получать напоминания, перейдите к своей медиатеке.")
                .foregroundStyle(Ink.muted).font(.subheadline)
            Button("Выйти из демо") { evening.stop(); room.refresh() }
                .buttonStyle(FilmButton())
        }
        .padding(16).panelSurface()
    }

    private var reminders: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: Binding(get: { evening.reminderEnabled }, set: { value in
                Task { await evening.setReminder(value) }
            })) {
                HStack(spacing: 12) {
                    PanelIcon(symbol: "bell")
                    Text("Каждый день в 22:00")
                        .font(.system(.headline, design: .rounded, weight: .semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.switch).tint(Ink.primaryFill)
            .disabled(evening.updatingReminder || evening.reminderDenied)
            .accessibilityLabel("Ежедневное напоминание в 22:00")
            Text("По местному времени. Нажмите на уведомление. Пять минут начнутся, когда откроется первое фото.")
                .font(.subheadline).foregroundStyle(Ink.muted)
                .fixedSize(horizontal: false, vertical: true)
            if evening.reminderDenied {
                Text("Разрешите уведомления в настройках «Листай» на iPhone.")
                    .font(.footnote).foregroundStyle(Ink.coral)
                SettingsLink(title: "Настройки уведомлений")
                    .frame(minHeight: 44).foregroundStyle(Ink.accent)
            }
            if let error = evening.reminderError {
                Text(error).foregroundStyle(Ink.coral).font(.footnote)
            }
        }
        .padding(16).panelSurface()
    }

    private var libraryActions: some View {
        VStack(spacing: 0) {
            Button { room.refresh() } label: {
                Label("Обновить ленту", systemImage: "arrow.clockwise")
            }
            Divider().padding(.leading, 52)
            SettingsLink()
            Divider().padding(.leading, 52)
            Button { confirmReset = true } label: {
                Label("Снова показать оставленные", systemImage: "arrow.counterclockwise")
            }
            Divider().padding(.leading, 52)
            Button { evening.stop(); room.showDemo() } label: {
                Label("Попробовать на примерах", systemImage: "play.rectangle")
            }
        }.labelStyle(SettingsRowStyle()).panelSurface()
    }
}

struct SessionSummary: View {
    @EnvironmentObject private var room: PhotoRoom
    @EnvironmentObject private var evening: Evening
    private var recent: Int {
        let ids = room.session.markedIDs
        return room.deck.basket.lazy.filter { ids.contains($0.id) }.count
    }

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 22) {
                    Spacer(minLength: 0)
                    VStack(spacing: 8) {
                        ZStack {
                            Circle().fill(Ink.accent.opacity(0.10)).frame(width: 102, height: 102)
                            Circle().fill(Ink.primaryFill).frame(width: 76, height: 76)
                            Image(systemName: "checkmark").font(.system(size: 33, weight: .bold))
                                .foregroundStyle(.white)
                            Image(systemName: "sparkle").font(.system(size: 24, weight: .bold))
                                .foregroundStyle(Ink.apricot).offset(x: 42, y: -35)
                        }.padding(.bottom, 10).accessibilityHidden(true)
                        Text(evening.finishedEarly ? (room.deck.current == nil ? "Всё разобрано" : "Итоги сеанса") : "Пять минут прошли")
                            .font(.system(.title, design: .rounded, weight: .bold))
                            .accessibilityAddTraits(.isHeader)
                        Text("За сеанс разобрано \(room.session.total) фото").foregroundStyle(Ink.muted)
                    }.multilineTextAlignment(.center)
                    VStack(spacing: 0) {
                        line("Оставлено", "checkmark", room.session.kept, Ink.accent)
                        Divider().padding(.leading, 38)
                        line("В альбомах", "rectangle.stack", room.session.albums, Ink.accent)
                        Divider().padding(.leading, 38)
                        line("В корзину за сеанс", "trash", recent, Ink.coral)
                        if room.session.deleted > 0 {
                            Divider().padding(.leading, 38)
                            line("Удалено", "trash.fill", room.session.deleted, Ink.muted)
                        }
                    }.padding(.horizontal, 18).padding(.vertical, 4).panelSurface()
                    Spacer(minLength: 0)
                    VStack(spacing: 10) {
                        if !room.deck.basket.isEmpty {
                            let old = room.deck.basket.count - recent
                            if old > 0 {
                                Text(recent > 0 ? "Ещё \(old) фото отмечено раньше." : "Все фото в корзине отмечены раньше.")
                                    .font(.subheadline).foregroundStyle(Ink.muted)
                                    .multilineTextAlignment(.center)
                            }
                            Button(recent > 0 ? "Проверить за сеанс (\(recent))" : "Проверить прежние (\(old))") {
                                room.basketSessionOnly = recent > 0
                                room.panel = .basket
                            }.buttonStyle(FilmButton())
                        }
                        if room.deck.current != nil {
                            Button("Ещё пять минут") {
                                evening.prepareForPhoto()
                            }.buttonStyle(FilmButton(fill: room.deck.basket.isEmpty ? Ink.primaryFill : Ink.accent.opacity(0.11),
                                                    ink: room.deck.basket.isEmpty ? Color.white : Ink.accent))
                        }
                        Button(room.deck.current == nil ? "Готово" : "К фото без таймера") {
                            evening.finished = false
                        }
                        .font(.body.weight(.medium)).frame(maxWidth: .infinity, minHeight: 48)
                        .foregroundStyle(Ink.paper)
                    }
                }
                .padding(20).frame(maxWidth: .infinity, minHeight: geo.size.height)
                .disabled(room.busy)
            }
        }
        .foregroundStyle(Ink.paper)
        .background(Ink.base.ignoresSafeArea())
    }

    private func line(_ label: String, _ symbol: String, _ count: Int, _ tint: Color) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).frame(width: 24).foregroundStyle(tint).accessibilityHidden(true)
            Text(label)
            Spacer()
            Text("\(count)").monospacedDigit().font(.system(.title3, design: .rounded, weight: .bold))
        }
        .frame(minHeight: 54).accessibilityElement(children: .combine)
    }
}
