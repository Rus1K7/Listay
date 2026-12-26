import SwiftUI

struct SimilarReview: View {
    let shots: [Shot]
    let onApply: (_ marked: Set<String>) -> Bool

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .subheadline) private var noteHeight: CGFloat = 40
    @State private var index = 0
    @State private var marked = Set<String>()
    @State private var displayed = Set<String>()
    @State private var ready = Set<String>()
    @State private var failed = Set<String>()
    @State private var failedThumbnails = Set<String>()
    @State private var inspecting: Shot?
    @State private var stale = false
    @State private var applied = false
    #if targetEnvironment(simulator) && DEBUG
    @State private var previewed = false
    #endif

    private var position: String { "\(index + 1) из \(shots.count)" }
    private var remaining: Int { shots.count - marked.count }
    private var problem: Int? {
        shots.indices.first {
            let id = shots[$0].id
            return failed.contains(id) || (failedThumbnails.contains(id) && !displayed.contains(id))
        }
    }

    private var canApply: Bool {
        !applied && remaining > 0 && problem == nil && shots.indices.contains(index)
            && ready.contains(shots[index].id) && shots.allSatisfy { displayed.contains($0.id) }
    }

    var body: some View {
        VStack(spacing: 0) {
            PanelTitle(title: "Похожие", close: "Отмена")
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            if shots.indices.contains(index) {
                GeometryReader { area in
                    let compact = area.size.height < 600
                    let inset: CGFloat = area.size.width < 355 ? 12 : 18
                    let width = max(1, area.size.width - 2 * inset)
                    let scroll = typeSize >= .xxxLarge || area.size.height < 415
                    VStack(spacing: compact ? 8 : 14) {
                        photo
                            .frame(height: scroll ? area.size.height * 0.44 : nil)
                        if scroll {
                            ScrollView { controls(width, compact: compact) }
                        } else {
                            controls(width, compact: compact)
                        }
                    }
                    .padding(.horizontal, inset).padding(.bottom, compact ? 6 : 12)
                }
            }
        }
        .background(Ink.base.ignoresSafeArea()).foregroundStyle(Ink.paper)
        .tint(Ink.accent).buttonStyle(.plain)
        .sheet(item: $inspecting) { shot in Inspection(shot: shot) }
        .alert("Подборка изменилась", isPresented: $stale) {
            Button("Закрыть") { dismiss() }
        } message: {
            Text("Отметки не применены. Откройте похожие фото заново.")
        }
    }

    // Keep only the neighbours warm. Switching back and forth must not move
    // the frame, dim the subject, or carry a previous photo's readiness over.
    private var photo: some View {
        let current = shots[index]
        let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
        return ZStack {
            ForEach(shots.indices.filter { abs($0 - index) <= 1 }, id: \.self) { i in
                let shot = shots[i]
                Photograph(shot: shot, onPreviewFailure: { error in
                    didLoad(shot, failed: error)
                })
                .opacity(i == index ? 1 : 0)
                .allowsHitTesting(i == index && !ready.contains(shot.id))
                .accessibilityHidden(i != index)
                .simultaneousGesture(swipe)
                .onDisappear { ready.remove(shot.id) }
            }
            if ready.contains(current.id) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.black.opacity(0.55), in: Circle()).padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                    .contentShape(Rectangle())
                    .gesture(swipe.exclusively(before: TapGesture().onEnded { inspecting = current }))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { inspecting = current }
                    .accessibilityLabel("Рассмотреть фото, \(current.accessibleCaption)")
                    .accessibilityValue("\(position), \(state(of: current))")
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment: move(to: index + 1)
                        case .decrement: move(to: index - 1)
                        @unknown default: break
                        }
                    }
            }
        }
        .clipShape(shape).contentShape(shape)
        .shadow(color: Ink.depth.opacity(0.09), radius: 8, y: 4)
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 16).onEnded { value in
            let drag = value.translation
            guard abs(drag.width) > max(38, abs(drag.height) * 1.3) else { return }
            move(to: index + (drag.width < 0 ? 1 : -1))
        }
    }

    private func didLoad(_ shot: Shot, failed error: Bool) {
        if error {
            ready.remove(shot.id)
            failed.insert(shot.id)
            return
        }
        ready.insert(shot.id)
        failed.remove(shot.id)
        displayed.insert(shot.id)
        #if targetEnvironment(simulator) && DEBUG
        if !previewed, shots.count > 1, index == 0, shots.first?.id == shot.id,
           shot.sample != nil, CommandLine.arguments.contains("-previewChoice") {
            previewed = true
            marked.insert(shot.id)
        }
        #endif
    }

    private func move(to destination: Int) {
        if shots.indices.contains(destination) { index = destination }
    }

    private func state(of shot: Shot) -> String {
        marked.contains(shot.id) ? "Отмечено для корзины" : "Оставить"
    }

    private func strip(_ width: CGFloat, compact: Bool) -> some View {
        let side: CGFloat = compact ? 54 : min(80, max(61, (width - 48) / 4))
        return ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(shots.indices, id: \.self) { i in
                        thumbnail(i, side: side).id(i)
                    }
                }.frame(minWidth: width)
            }
            .frame(height: side + 10)
            .onChange(of: index) { i in
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                    reader.scrollTo(i, anchor: .center)
                }
            }
        }
    }

    private func thumbnail(_ i: Int, side: CGFloat) -> some View {
        let shot = shots[i]
        let selected = i == index
        let problem = failedThumbnails.contains(shot.id)
        return ZStack {
            Photograph(shot: shot, thumbnail: true, onPreviewFailure: { error in
                if error {
                    failedThumbnails.insert(shot.id)
                } else {
                    displayed.insert(shot.id)
                    failedThumbnails.remove(shot.id)
                }
            })
            .allowsHitTesting(false).accessibilityHidden(true)
            .overlay {
                if problem {
                    Ink.raised.overlay {
                        Image(systemName: "photo.badge.exclamationmark").foregroundStyle(Ink.muted)
                    }
                }
            }
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .padding(5)
            .overlay {
                if selected {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Ink.accent, lineWidth: 3)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if marked.contains(shot.id) || failed.contains(shot.id) {
                    Image(systemName: failed.contains(shot.id) ? "exclamationmark" : "trash.fill")
                        .font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 24, height: 24).background(Ink.dangerFill, in: Circle())
                        .overlay(Circle().strokeBorder(.white, lineWidth: 1.5)).padding(8)
                }
            }
            Button { move(to: i) } label: {
                Color.clear.contentShape(Rectangle())
            }
            .accessibilityLabel("Кадр \(i + 1) из \(shots.count), \(shot.accessibleCaption)")
            .accessibilityValue(failed.contains(shot.id) ? "Не загрузился" : state(of: shot))
            .accessibilityAddTraits(selected ? .isSelected : [])
        }
        .frame(width: side + 10, height: side + 10)
    }

    private func controls(_ width: CGFloat, compact: Bool) -> some View {
        let current = shots[index]
        let chosen = marked.contains(current.id)
        let canToggle = chosen || (ready.contains(current.id) && remaining > 1)
        let stack = typeSize >= .xxLarge || width < 325
        let layout = stack ? AnyLayout(VStackLayout(spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
        return VStack(spacing: compact ? 6 : 12) {
            strip(width, compact: compact)
            layout {
                HStack(spacing: 8) {
                    Text(position).fontWeight(.semibold)
                    if let date = current.date {
                        Text(date.formatted(Date.FormatStyle(date: .omitted, time: .standard,
                                                             locale: Locale(identifier: "ru_RU"))))
                            .foregroundStyle(Ink.muted)
                    }
                }
                .font(.subheadline).monospacedDigit()
                .frame(maxWidth: .infinity, alignment: stack ? .center : .leading)
                .accessibilityElement(children: .combine)
                Button {
                    if chosen { marked.remove(current.id) }
                    else if ready.contains(current.id), remaining > 1 { marked.insert(current.id) }
                } label: {
                    Label(chosen ? "Снять отметку" : "Отметить", systemImage: chosen ? "arrow.uturn.backward" : "trash")
                        .font(.system(.subheadline, design: .rounded, weight: .semibold))
                        .padding(.horizontal, 14).padding(.vertical, 6).frame(minHeight: 46)
                        .foregroundStyle(chosen ? Ink.accent : Ink.coral).background(Ink.surface, in: Capsule())
                        .contentShape(Capsule())
                }
                .disabled(!canToggle).opacity(canToggle ? 1 : 0.48)
                .accessibilityLabel(chosen ? "Снять отметку с фото \(index + 1)" : "Отметить фото \(index + 1) для корзины")
                .accessibilityHint(remaining == 1 && !chosen ? "Нужно оставить хотя бы один кадр" : "")
            }
            Divider()
            message(current)
                .font(.subheadline).multilineTextAlignment(.center)
                .foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: noteHeight)
            Button(action: apply) {
                if marked.isEmpty {
                    Label("Оставить все", systemImage: "checkmark")
                } else {
                    Label("В корзину · \(marked.count)", systemImage: "trash")
                }
            }
            .buttonStyle(FilmButton()).disabled(!canApply)
            .accessibilityIdentifier("similar.apply")
            .accessibilityHint("Остальные фото останутся. Для удаления потребуется подтверждение в корзине.")
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func message(_ current: Shot) -> some View {
        if let i = problem {
            if i == index {
                Text("Повторите загрузку или нажмите «Отмена».")
            } else {
                Button("Не загрузилось фото \(i + 1). Показать") { move(to: i) }
                    .frame(minHeight: 44).foregroundStyle(Ink.accent)
            }
        } else if !canApply {
            Text("Загружаем фото…")
        } else if marked.isEmpty {
            Text("Отметьте лишние кадры для корзины. Остальные фото останутся.")
        } else if remaining == 1 && !marked.contains(current.id) {
            Text("Нужно оставить хотя бы одно фото.")
        } else {
            Text("Оставим \(remaining) фото. Удаление нужно подтвердить в корзине.")
        }
    }

    private func apply() {
        guard canApply else { return }
        applied = true
        if onApply(marked) { dismiss() } else { stale = true }
    }
}
