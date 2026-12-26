import SwiftUI

struct Basket: View {
    @EnvironmentObject private var room: PhotoRoom
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var inspecting: Shot?
    @State private var confirming = false
    @State private var requested: BasketSelection?
    // Lazy grids do not request off-screen previews. Distinguish those from
    // visible images that have not resolved and from genuine load failures.
    @State private var visibleIDs = Set<String>()
    @State private var displayedIDs = Set<String>()
    @State private var unshown = 0

    var body: some View {
        let selection = room.basketSelection
        let split = selection.recent.count < selection.all.count
            && (room.session.start != nil || selection.sessionOnly)
        let failures = selection.selected.filter { room.previewFailures.contains($0.id) }
        return VStack(spacing: 0) {
            PanelTitle(title: "Корзина", count: split || selection.all.isEmpty ? nil : selection.all.count)
            GeometryReader { geo in
                let pin = geo.size.height >= 510 && typeSize <= .xxLarge && failures.isEmpty
                ScrollViewReader { reader in
                    VStack(spacing: 0) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                if split { switcher(selection, width: geo.size.width) }
                                if selection.selected.isEmpty {
                                    empty(selection)
                                        .frame(minHeight: max(0, geo.size.height - (split ? 160 : 20)))
                                } else {
                                    instructions(selection, split: split)
                                    photos(selection, split: split)
                                }
                            }.padding(.horizontal, 18).padding(.bottom, 16)
                            if !pin && !selection.selected.isEmpty {
                                actions(selection, failures: failures, reader: reader)
                            }
                        }
                        if pin && !selection.selected.isEmpty {
                            actions(selection, failures: failures, reader: reader)
                        }
                    }
                }
            }
        }
        .background(Ink.base.ignoresSafeArea()).foregroundStyle(Ink.paper)
        .tint(Ink.accent).buttonStyle(.plain)
        .interactiveDismissDisabled(room.busy).disabled(room.busy)
        .sheet(item: $inspecting) { shot in
            Inspection(shot: shot, onPreviewFailure: { failed in
                room.previewChanged(shot, failed: failed)
            }) { room.restore(shot.id) }
                .disabled(room.busy)
        }
        .onChange(of: room.basketRevision) { _ in
            confirming = false
            requested = nil
        }
        .onChange(of: visibleIDs) { visible in
            if confirming, !visible.isSubset(of: displayedIDs) {
                confirming = false
                requested = nil
            }
        }
        .confirmationDialog(confirmationTitle, isPresented: $confirming,
                            titleVisibility: .visible, presenting: requested) { snapshot in
            Button(room.demo ? "Убрать примеры (\(snapshot.selected.count))" : "Удалить (\(snapshot.selected.count))",
                   role: .destructive) {
                Task { await room.confirmDeletion(snapshot) }
            }
            Button("Отмена", role: .cancel) {}
        } message: { snapshot in
            Text(confirmationMessage(snapshot))
        }
    }

    private var confirmationTitle: String {
        let count = requested?.selected.count ?? 0
        return room.demo ? "Убрать отмеченные примеры?" : "Удалить \(count) фото из медиатеки?"
    }

    private func confirmationMessage(_ selection: BasketSelection) -> String {
        let scope = selection.sessionOnly && selection.recent.count < selection.all.count
            ? "Только за этот сеанс (\(selection.recent.count)). Ранее отмеченные фото останутся в корзине."
            : "Вся корзина (\(selection.all.count))."
        let effect = room.demo ? "Ваши фотографии не изменятся." :
            "Фото обычно остаются в альбоме «Недавно удалённые» 30 дней. Место может освободиться позже."
        let pending = unshown > 0 ? "\nВ эту группу входят фото, которые ещё не показывались при проверке (\(unshown))." : ""
        return "\(scope)\(pending)\n\(effect)"
    }

    private func switcher(_ selection: BasketSelection, width: CGFloat) -> some View {
        let vertical = typeSize > .xLarge || width < 350 || selection.all.count >= 1000
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            scopeButton("За сеанс (\(selection.recent.count))", sessionOnly: true)
            scopeButton("Вся корзина (\(selection.all.count))", sessionOnly: false)
        }
        .padding(4).background(Ink.raised, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func scopeButton(_ title: String, sessionOnly: Bool) -> some View {
        let selected = room.basketSessionOnly == sessionOnly
        return Button {
            room.basketSessionOnly = sessionOnly
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold)).monospacedDigit()
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 6).padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(selected ? Color.white : Ink.paper)
                .background(selected ? Ink.primaryFill : Color.clear,
                            in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                .contentShape(Rectangle())
        }.accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var returnMarks: some View {
        if room.reversibleCount > 0 {
            Button { room.returnMarks() } label: {
                Label(room.reversibleCount == 1 ? "Вернуть отметку" : "Вернуть отметки (\(room.reversibleCount))",
                      systemImage: "arrow.uturn.backward")
                    .font(.body.weight(.semibold)).foregroundStyle(Ink.accent)
                    .frame(minHeight: 48).contentShape(Rectangle())
            }
        }
    }

    private func empty(_ selection: BasketSelection) -> some View {
        let hasOlder = !selection.all.isEmpty
        return VStack(spacing: 12) {
            Image(systemName: hasOlder ? "checkmark" : "trash")
                .font(.system(size: 36, weight: .medium))
                .frame(width: 88, height: 88).foregroundStyle(Ink.accent)
                .background(Ink.accent.opacity(0.10), in: Circle())
                .padding(.bottom, 6).accessibilityHidden(true)
            Text(hasOlder ? "За сеанс отметок нет" : "Корзина пуста")
                .font(.system(.title2, design: .rounded, weight: .bold))
            if hasOlder {
                Text("Ранее отмеченные фото остались в корзине.").foregroundStyle(Ink.muted)
            } else if room.reversibleCount == 0 {
                Text("Смахните фото влево, чтобы добавить его сюда. Перед удалением можно ещё раз всё проверить.")
                    .foregroundStyle(Ink.muted)
            } else {
                Text(room.demo ? "Примеры сохранены." : "Все фото остались в медиатеке.").foregroundStyle(Ink.muted)
            }
            returnMarks
            if hasOlder {
                Button("Проверить всю корзину (\(selection.all.count))") { room.basketSessionOnly = false }
                    .buttonStyle(FilmButton())
            } else if room.reversibleCount == 0 {
                Button("Закрыть корзину") { room.reviewing = false }
                    .font(.body.weight(.semibold)).foregroundStyle(Ink.accent).frame(minHeight: 44)
            }
        }
        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        .padding(16).frame(maxWidth: .infinity)
    }

    private func instructions(_ selection: BasketSelection, split: Bool) -> some View {
        let earlier = selection.all.count - selection.recent.count
        return VStack(alignment: .leading, spacing: 2) {
            if split {
                Text(selection.sessionOnly
                     ? "Ранее отмеченные фото (\(earlier)) останутся в корзине."
                     : "Включены и прежние отметки (\(earlier)).")
                    .font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
            }
            Text("Нажмите на фото, чтобы рассмотреть его целиком.")
                .font(.subheadline).foregroundStyle(Ink.muted)
                .fixedSize(horizontal: false, vertical: true)
            returnMarks
            if selection.selected.count > 1 {
                Button { room.restoreAll(selection) } label: {
                    Label("Оставить все (\(selection.selected.count))", systemImage: "checkmark.circle")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Ink.accent)
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityHint(selection.sessionOnly ? "Снять только отметки этого сеанса" : "Снять все отметки в корзине")
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func photos(_ selection: BasketSelection, split: Bool) -> some View {
        let shots = selection.selected
        let single = shots.count == 1
        let oneColumn = typeSize.isAccessibilitySize || single
        let columns = oneColumn ? [GridItem(.flexible())] : [GridItem(.adaptive(minimum: 132), spacing: 12)]
        let marks = room.session.markedIDs
        return LazyVGrid(columns: columns, spacing: 12) {
            ForEach(Array(shots.enumerated()), id: \.element.id) { index, shot in
                BasketCard(shot: shot, whole: single, position: "\(index + 1) из \(shots.count)",
                           origin: split && !selection.sessionOnly ? (marks.contains(shot.id) ? "За сеанс" : "Ранее") : nil,
                           inspect: { inspecting = shot },
                           loaded: { displayedIDs.insert(shot.id) })
                    .id(shot.id)
                    .onAppear { visibleIDs.insert(shot.id) }
                    .onDisappear { visibleIDs.remove(shot.id) }
            }
        }
        .frame(maxWidth: single ? 360 : .infinity)
        .frame(maxWidth: .infinity)
    }

    private func actions(_ selection: BasketSelection, failures: [Shot], reader: ScrollViewProxy) -> some View {
        let count = selection.selected.count
        let waiting = failures.isEmpty && (displayedIDs.isDisjoint(with: selection.ids) ||
            selection.selected.contains { visibleIDs.contains($0.id) && !displayedIDs.contains($0.id) })
        return VStack(spacing: 10) {
            Divider()
            if let first = failures.first {
                VStack(spacing: 3) {
                    Text("Не удалось загрузить фото (\(failures.count))").font(.subheadline.bold())
                    Text("Повторите загрузку или нажмите «Оставить» под недоступным фото.")
                        .font(.subheadline).foregroundStyle(Ink.muted)
                    Button("Перейти к фото с ошибкой") { reader.scrollTo(first.id, anchor: .center) }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Ink.accent).frame(minHeight: 44)
                }.padding(.horizontal, 18)
            }
            if room.demo {
                Text("В демо ваши фото не изменятся.").font(.footnote).foregroundStyle(Ink.muted)
            } else {
                VStack(spacing: 4) {
                    Text("С «Фото iCloud» снимки удалятся на всех ваших устройствах.")
                        .font(.subheadline.weight(.semibold))
                    Text("В общей медиатеке они исчезнут у всех участников.")
                        .font(.footnote).foregroundStyle(Ink.muted)
                }.padding(.horizontal, 20)
            }
            Button {
                unshown = selection.selected.filter { !displayedIDs.contains($0.id) }.count
                requested = selection
                confirming = true
            } label: {
                if room.busy {
                    ProgressView().tint(.white).accessibilityLabel("Проверяем доступ к снимкам")
                } else if waiting {
                    Label("Загружаем фото…", systemImage: "icloud.and.arrow.down")
                } else {
                    Label(room.demo ? "Убрать примеры (\(count))" : "Удалить из «Фото» (\(count))",
                          systemImage: "trash")
                }
            }
            .buttonStyle(FilmButton(fill: room.demo ? Ink.primaryFill : Ink.dangerFill, ink: .white))
            .disabled(!failures.isEmpty || waiting)
            .accessibilityHint(selection.sessionOnly ? "Только за сеанс. Потребуется подтверждение" :
                                "Вся корзина. Потребуется подтверждение")
            .padding(.horizontal, 18)
        }
        .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        .padding(.bottom, 12)
    }
}

private struct BasketCard: View {
    @EnvironmentObject private var room: PhotoRoom
    let shot: Shot
    let whole: Bool
    let position: String
    let origin: String?
    let inspect: () -> Void
    let loaded: () -> Void
    @State private var ready = false

    private var spoken: String {
        [shot.accessibleCaption, position, origin].compactMap { $0 }.joined(separator: ", ")
    }

    var body: some View {
        let failed = room.previewFailures.contains(shot.id)
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return VStack(spacing: 0) {
            // The retry button belongs to Photograph. Only overlay an inspection
            // button when an image is actually available to tap.
            Photograph(shot: shot, thumbnail: true, wholeThumbnail: whole, onPreviewFailure: { failed in
                ready = !failed
                if !failed { loaded() }
                room.previewChanged(shot, failed: failed)
            })
            .id(whole).aspectRatio(1, contentMode: .fit)
            .onDisappear { ready = false }
            .overlay {
                if ready {
                    Button(action: inspect) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(Color.black.opacity(0.56), in: Circle())
                            .padding(9)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Рассмотреть фото, \(spoken)")
                }
            }
            if let origin {
                Text(origin).font(.caption.weight(.medium)).foregroundStyle(Ink.muted)
                    .padding(.top, 8).accessibilityHidden(true)
            }
            if failed {
                Text(shot.caption).font(.caption).foregroundStyle(Ink.muted).padding(.top, 8)
                if ready {
                    Button("Повторить просмотр", action: inspect)
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Ink.accent).frame(minHeight: 44)
                }
            }
            Button { room.restore(shot.id) } label: {
                Label("Оставить", systemImage: "checkmark").font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 6)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .foregroundStyle(Ink.accent).contentShape(Rectangle())
            }
            .accessibilityLabel("Оставить фото, \(spoken)")
        }
        .multilineTextAlignment(.center).background(Ink.surface)
        .clipShape(shape)
        .overlay { shape.strokeBorder(Ink.line, lineWidth: 0.75).allowsHitTesting(false) }
    }
}
