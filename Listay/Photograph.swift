import SwiftUI
import Photos
#if os(iOS)
import UIKit
private typealias Bitmap = UIImage
#else
import AppKit
private typealias Bitmap = NSImage
#endif

private enum PhotoProblem {
    case permission, limited, excluded, missing, network, interrupted, unknown

    var title: String {
        switch self {
        case .permission, .limited: return "Нет доступа"
        case .excluded: return "Фото исключено"
        case .missing: return "Фото недоступно"
        case .network: return "Ошибка сети"
        case .interrupted: return "Загрузка прервана"
        case .unknown: return "Сбой загрузки"
        }
    }

    var detail: String {
        switch self {
        case .permission: return "Проверьте доступ к медиатеке в настройках устройства."
        case .limited: return "Проверьте, есть ли этот снимок среди доступных приложению фото."
        case .excluded: return "Скрытые снимки и фото из Избранного в разбор не входят."
        case .missing: return "Проверьте, есть ли этот снимок в приложении «Фото»."
        case .network: return "Проверьте подключение к интернету и попробуйте ещё раз."
        case .interrupted, .unknown: return "Не удалось получить снимок из медиатеки. Попробуйте ещё раз."
        }
    }

    var canShowPreview: Bool {
        switch self {
        case .network, .interrupted, .unknown: return true
        case .permission, .limited, .excluded, .missing: return false
        }
    }

    static func diagnose(_ error: NSError?, cancelled: Bool) -> Self {
        if error?.domain == PHPhotosErrorDomain, let code = error?.code {
            switch PHPhotosError.Code(rawValue: code) {
            case .networkError, .networkAccessRequired: return .network
            case .accessRestricted, .accessUserDenied: return .permission
            case .identifierNotFound, .missingResource: return .missing
            case .userCancelled, .operationInterrupted: return .interrupted
            default: break
            }
        }
        if cancelled { return .interrupted }
        if let error, error.domain == NSURLErrorDomain {
            switch error.code {
            case NSURLErrorNotConnectedToInternet, NSURLErrorTimedOut,
                 NSURLErrorNetworkConnectionLost, NSURLErrorCannotConnectToHost: return .network
            default: break
            }
        }
        return .unknown
    }
}

@MainActor
private final class ImageLoader: ObservableObject {
    @Published private(set) var image: Bitmap?
    @Published private(set) var problem: PhotoProblem?
    @Published private(set) var slow = false
    @Published private(set) var loading = false
    private var request: PHImageRequestID?
    private var generation = 0
    private var delay: Task<Void, Never>?

    // In-memory only. A preview is used only after rechecking the asset and its edit date.
    private static let previews: NSCache<NSString, Bitmap> = {
        let cache = NSCache<NSString, Bitmap>()
        cache.countLimit = 48
        cache.totalCostLimit = 32 * 1024 * 1024
        return cache
    }()

    func cancel() {
        generation += 1
        delay?.cancel()
        if let request { PHImageManager.default().cancelImageRequest(request) }
        request = nil
    }

    private func asset(_ id: String) -> PHAsset? {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else {
            problem = .permission
            Self.previews.removeAllObjects()
            return nil
        }
        guard let item = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else {
            problem = status == .limited ? .limited : .missing
            return nil
        }
        guard !item.isHidden, !item.isFavorite else {
            problem = .excluded
            return nil
        }
        return item
    }

    func load(_ shot: Shot, size: CGFloat, expanded: Bool, completion: @escaping (Bool) -> Void) {
        cancel()
        image = nil
        problem = nil
        slow = false
        loading = false
        if let name = shot.sample {
            #if os(iOS)
            image = UIImage(named: name)
            #else
            image = NSImage(named: NSImage.Name(name))
            #endif
            if image == nil { problem = .missing }
            completion(image != nil)
            return
        }
        guard let item = asset(shot.id) else {
            completion(false)
            return
        }
        let key = "\(shot.id):\(item.modificationDate?.timeIntervalSinceReferenceDate ?? 0)" as NSString
        if expanded { image = Self.previews.object(forKey: key) }
        loading = true
        let ticket = generation
        delay = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 5_000_000_000) } catch { return }
            guard let self, self.generation == ticket, self.loading else { return }
            self.slow = true
        }
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = expanded ? .opportunistic : .highQualityFormat
        options.resizeMode = .fast
        request = PHImageManager.default().requestImage(
            for: item, targetSize: CGSize(width: size, height: size),
            contentMode: .aspectFit, options: options
        ) { [weak self] bitmap, info in
            let cancelled = info?[PHImageCancelledKey] as? Bool == true
            let degraded = info?[PHImageResultIsDegradedKey] as? Bool == true
            let error = info?[PHImageErrorKey] as? NSError
            DispatchQueue.main.async {
                guard let self, self.generation == ticket, self.loading else { return }
                // A temporary PhotoKit result must never mark a feed card as ready.
                if degraded && error == nil && !cancelled {
                    if expanded, self.image == nil, let bitmap {
                        self.image = bitmap
                        Self.cache(bitmap, key: key)
                    }
                    return
                }
                self.request = nil
                self.delay?.cancel()
                self.loading = false
                self.slow = false
                guard let bitmap, !cancelled, error == nil else {
                    if self.asset(shot.id) != nil {
                        self.problem = .diagnose(error, cancelled: cancelled)
                    }
                    if self.problem?.canShowPreview != true {
                        self.image = nil
                        Self.previews.removeObject(forKey: key)
                    }
                    completion(false)
                    return
                }
                self.image = bitmap
                if !expanded { Self.cache(bitmap, key: key) }
                completion(true)
            }
        }
    }

    private static func cache(_ bitmap: Bitmap, key: NSString) {
        #if os(iOS)
        let pixels = bitmap.size.width * bitmap.size.height * bitmap.scale * bitmap.scale
        #else
        let pixels = bitmap.size.width * bitmap.size.height
        #endif
        if let old = previews.object(forKey: key), old.size.width > bitmap.size.width { return }
        previews.setObject(bitmap, forKey: key, cost: Int(pixels * 4))
    }
}

struct Photograph: View {
    let shot: Shot
    var thumbnail = false
    var wholeThumbnail = false
    var expanded = false
    var postpone: (() -> Void)? = nil
    var onPreviewFailure: ((Bool) -> Void)? = nil
    var ready: () -> Void = {}
    @StateObject private var loader = ImageLoader()

    private func load() {
        let size: CGFloat = expanded ? 2400 : (thumbnail && !wholeThumbnail ? 380 : 1500)
        loader.load(shot, size: size, expanded: expanded) { success in
            onPreviewFailure?(!success)
            if success { ready() }
        }
    }

    var body: some View {
        VStack(spacing: 6) {
            GeometryReader { area in
                ZStack {
                    if expanded { Color.black } else { Ink.raised }
                    if let image = loader.image {
                        if expanded {
                            EnlargedPhoto(bitmap: image, caption: shot.accessibleCaption).id(shot.id)
                        } else {
                            picture(image, in: area.size).accessibilityHidden(true)
                        }
                    } else if loader.problem != nil || loader.slow {
                        if thumbnail { thumbnailStatus(in: area.size) }
                        else { status(in: area.size) }
                    } else {
                        ProgressView().tint(Ink.accent).accessibilityLabel("Загружаем фото")
                    }
                }.frame(width: area.size.width, height: area.size.height).clipped()
            }
            if expanded && loader.image != nil && (loader.loading || loader.problem != nil) {
                HStack(spacing: 12) {
                    if loader.loading { ProgressView().tint(Ink.accent) }
                    Text(loader.problem.map { "\($0.title). Доступна уменьшенная копия." } ?? "Загружаем фото в высоком качестве…")
                        .font(.footnote).foregroundStyle(Ink.muted)
                    if loader.slow || loader.problem != nil { retry }
                }.padding(.horizontal, 16)
            }
        }
        .onAppear(perform: load)
        .onChange(of: shot) { _ in load() }
        .onDisappear { loader.cancel() }
    }

    @ViewBuilder private func picture(_ bitmap: Bitmap, in size: CGSize) -> some View {
        #if os(iOS)
        let picture = Image(uiImage: bitmap)
        #else
        let picture = Image(nsImage: bitmap)
        #endif
        if !thumbnail {
            picture.resizable().scaledToFill()
                .frame(width: size.width, height: size.height)
                .clipped().blur(radius: 30).opacity(0.55)
        }
        picture.resizable()
            .aspectRatio(contentMode: thumbnail && !wholeThumbnail ? .fill : .fit)
            .frame(width: size.width, height: size.height)
    }

    private var retry: some View {
        Button(action: load) {
            ViewThatFits(in: .horizontal) {
                Text("Повторить").font(thumbnail ? .caption.weight(.semibold) : .body.weight(.semibold))
                    .fixedSize()
                Image(systemName: "arrow.clockwise")
            }.frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
        }.buttonStyle(.plain).foregroundStyle(Ink.accent)
            .accessibilityLabel("Повторить загрузку. \(shot.accessibleCaption)")
    }

    private func thumbnailStatus(in size: CGSize) -> some View {
        VStack(spacing: 0) {
            if size.height > 112 {
                Image(systemName: loader.problem == nil ? "clock" : "exclamationmark.triangle")
                    .accessibilityHidden(true).padding(.bottom, 5)
            }
            Text(loader.problem?.title ?? "Загружается…")
                .font(.caption).foregroundStyle(Ink.muted)
                .multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.8)
            retry
        }.padding(.horizontal, 4)
    }

    private func status(in size: CGSize) -> some View {
        ScrollView {
            VStack(spacing: 8) {
                if loader.slow { ProgressView().tint(Ink.accent) }
                else { Image(systemName: "photo.badge.exclamationmark").font(.title).accessibilityHidden(true) }
                Text(loader.problem?.title ?? "Фото загружается…").font(.headline)
                if let issue = loader.problem {
                    Text(issue.detail).foregroundStyle(Ink.muted).font(.subheadline)
                }
                retry
                if let postpone {
                    Button(action: postpone) {
                        Text("Посмотреть позже").font(.body.weight(.medium)).frame(minHeight: 44)
                    }
                }
            }.multilineTextAlignment(.center).padding(16)
                .frame(maxWidth: .infinity, minHeight: size.height)
        }
    }
}

@MainActor
private final class PhotoZoom: ObservableObject {
    @Published var scale: CGFloat = 1
    let maximum: CGFloat = 6
    #if os(iOS)
    weak var canvas: PhotoCanvas?
    #endif

    func set(_ value: CGFloat) {
        let target = min(maximum, max(1, value))
        #if os(iOS)
        canvas?.zoom(toScale: target)
        #else
        scale = target
        #endif
    }
}

private struct EnlargedPhoto: View {
    let bitmap: Bitmap
    let caption: String
    @StateObject private var zoom = PhotoZoom()
    #if !os(iOS)
    @GestureState private var pinch: CGFloat = 1
    #endif

    private var percentage: String { "\(Int((zoom.scale * 100).rounded()))%" }

    var body: some View {
        VStack(spacing: 8) {
            surface
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isImage)
                .accessibilityLabel(caption)
                .accessibilityValue("Масштаб \(percentage)")
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: zoom.set(zoom.scale * 2)
                    case .decrement: zoom.set(zoom.scale / 2)
                    @unknown default: break
                    }
                }
                .accessibilityAction(named: Text("Показать целиком")) { zoom.set(1) }
                #if os(iOS)
                .accessibilityScrollAction { edge in zoom.canvas?.pan(toward: edge) }
                #endif
            HStack(spacing: 8) {
                Button { zoom.set(zoom.scale / 2) } label: {
                    Image(systemName: "minus.magnifyingglass").frame(width: 48, height: 48)
                }.accessibilityLabel("Уменьшить").disabled(zoom.scale <= 1)
                Text(percentage).monospacedDigit().foregroundStyle(Ink.paper)
                    .lineLimit(1).minimumScaleFactor(0.7).accessibilityHidden(true)
                Button { zoom.set(zoom.scale * 2) } label: {
                    Image(systemName: "plus.magnifyingglass").frame(width: 48, height: 48)
                }.accessibilityLabel("Увеличить").disabled(zoom.scale >= zoom.maximum)
                Button { zoom.set(1) } label: {
                    ViewThatFits(in: .horizontal) {
                        Text("Сбросить").fixedSize()
                        Image(systemName: "arrow.counterclockwise")
                    }.frame(minWidth: 48, minHeight: 48)
                }.accessibilityLabel("Сбросить масштаб").disabled(zoom.scale <= 1)
            }
            .font(.body.weight(.medium)).buttonStyle(.borderless)
            .padding(.horizontal, 12).background(Ink.raised, in: Capsule())
            .padding(.horizontal, 8)
        }.interactiveDismissDisabled(zoom.scale > 1)
    }

    private var surface: some View {
        #if os(iOS)
        NativePhoto(bitmap: bitmap, zoom: zoom)
        #else
        GeometryReader { area in
            let factor = max(1, min(zoom.maximum, zoom.scale * pinch))
            ScrollView([.horizontal, .vertical]) {
                Image(nsImage: bitmap).resizable().scaledToFit()
                    .frame(width: area.size.width * factor, height: area.size.height * factor)
            }
            .gesture(MagnificationGesture()
                .updating($pinch) { value, state, _ in state = value }
                .onEnded { zoom.set(zoom.scale * $0) })
            .onTapGesture(count: 2) { zoom.set(zoom.scale > 1 ? 1 : 3) }
        }
        #endif
    }
}

#if os(iOS)
private struct NativePhoto: UIViewRepresentable {
    let bitmap: UIImage
    let zoom: PhotoZoom

    func makeUIView(context: Context) -> PhotoCanvas { PhotoCanvas(zoom: zoom) }
    func updateUIView(_ view: PhotoCanvas, context: Context) { view.show(bitmap) }
}

private final class PhotoCanvas: UIScrollView, UIScrollViewDelegate {
    private let photo = UIImageView()
    private let controls: PhotoZoom
    private var viewport = CGSize.zero
    private var needsFit = true
    private var fitting = false
    #if targetEnvironment(simulator) && DEBUG
    private var didTestZoom = false
    #endif

    init(zoom: PhotoZoom) {
        controls = zoom
        super.init(frame: .zero)
        zoom.canvas = self
        delegate = self
        contentInsetAdjustmentBehavior = .never
        maximumZoomScale = zoom.maximum
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        photo.contentMode = .scaleAspectFit
        addSubview(photo)
        let tap = UITapGestureRecognizer(target: self, action: #selector(doubleTap(_:)))
        tap.numberOfTapsRequired = 2
        addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) { nil }

    func show(_ image: UIImage) {
        guard photo.image !== image else { return }
        photo.image = image
        needsFit = true
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !fitting, needsFit || viewport != bounds.size, let size = photo.image?.size,
              size.width > 0, size.height > 0, bounds.width > 0, bounds.height > 0 else { return }

        // Preserve the inspected point during a size change or a preview upgrade.
        let oldFrame = photo.frame
        var focus = CGPoint(x: 0.5, y: 0.5)
        if oldFrame.width > 0, oldFrame.height > 0 {
            focus.x = (contentOffset.x + viewport.width / 2 - oldFrame.minX) / oldFrame.width
            focus.y = (contentOffset.y + viewport.height / 2 - oldFrame.minY) / oldFrame.height
        }
        fitting = true
        needsFit = false
        viewport = bounds.size
        let scale = max(1, min(maximumZoomScale, zoomScale))
        setZoomScale(1, animated: false)
        let fit = min(bounds.width / size.width, bounds.height / size.height)
        photo.frame = CGRect(x: 0, y: 0, width: size.width * fit, height: size.height * fit)
        contentSize = photo.frame.size
        setZoomScale(scale, animated: false)
        centerPhoto()
        contentOffset = CGPoint(
            x: max(0, min(contentSize.width - bounds.width, focus.x * contentSize.width - bounds.width / 2)),
            y: max(0, min(contentSize.height - bounds.height, focus.y * contentSize.height - bounds.height / 2))
        )
        fitting = false
        #if targetEnvironment(simulator) && DEBUG
        if !didTestZoom, CommandLine.arguments.contains("-sampleRoll"), CommandLine.arguments.contains("-cornerZoom") {
            didTestZoom = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                let focus = CGPoint(x: self.photo.bounds.width * 0.18, y: self.photo.bounds.height * 0.36)
                self.zoom(toScale: 3, at: focus)
            }
        }
        #endif
    }

    private func centerPhoto() {
        photo.center = CGPoint(x: max(bounds.width, contentSize.width) / 2,
                               y: max(bounds.height, contentSize.height) / 2)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { photo }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        guard !fitting else { return }
        centerPhoto()
        let scale = min(maximumZoomScale, max(1, zoomScale))
        if controls.scale != scale { controls.scale = scale }
    }

    @objc private func doubleTap(_ tap: UITapGestureRecognizer) {
        zoom(toScale: zoomScale > 1 ? 1 : 3, at: tap.location(in: photo))
    }

    func pan(toward edge: Edge) {
        guard zoomScale > 1 else { return }
        var target = contentOffset
        switch edge {
        case .top: target.y -= bounds.height * 0.75
        case .bottom: target.y += bounds.height * 0.75
        case .leading: target.x -= bounds.width * 0.75
        case .trailing: target.x += bounds.width * 0.75
        }
        target.x = max(0, min(contentSize.width - bounds.width, target.x))
        target.y = max(0, min(contentSize.height - bounds.height, target.y))
        setContentOffset(target, animated: !UIAccessibility.isReduceMotionEnabled)
    }

    func zoom(toScale scale: CGFloat, at point: CGPoint? = nil) {
        let animated = !UIAccessibility.isReduceMotionEnabled
        if scale <= 1 {
            setZoomScale(1, animated: animated)
            return
        }
        // UIScrollView expects the target rectangle in the unscaled image's coordinates.
        let focus = point ?? convert(CGPoint(x: bounds.midX, y: bounds.midY), to: photo)
        let width = bounds.width / scale
        let height = bounds.height / scale
        let rect = CGRect(x: max(0, min(photo.bounds.width - width, focus.x - width / 2)),
                          y: max(0, min(photo.bounds.height - height, focus.y - height / 2)),
                          width: width, height: height)
        zoom(to: rect, animated: animated)
    }
}
#endif

struct Inspection: View {
    let shot: Shot
    var onPreviewFailure: ((Bool) -> Void)? = nil
    var restore: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        VStack(spacing: 10) {
            HStack {
                Text(shot.caption).font(.headline).accessibilityLabel(shot.accessibleCaption)
                Spacer()
                Button { dismiss() } label: {
                    if textSize.isAccessibilitySize {
                        Image(systemName: "xmark").frame(width: 44, height: 44)
                    } else {
                        Text("Закрыть").frame(minHeight: 44)
                    }
                }.accessibilityLabel("Закрыть").foregroundStyle(Ink.accent)
            }.padding(.horizontal, 20)
            Photograph(shot: shot, expanded: true, onPreviewFailure: onPreviewFailure)
            if let restore {
                Button { restore(); dismiss() } label: {
                    Label("Оставить это фото", systemImage: "checkmark")
                }.buttonStyle(FilmButton()).padding(.horizontal, 16)
            } else if !textSize.isAccessibilitySize {
                Text("Коснитесь дважды или разведите пальцы")
                    .font(.footnote).foregroundStyle(Ink.muted)
                    .multilineTextAlignment(.center).padding(.horizontal, 12)
                    .accessibilityHidden(true)
            }
        }.padding(.vertical, 16).background(Color.black.ignoresSafeArea()).tint(Ink.accent)
            .foregroundStyle(Ink.paper)
            .environment(\.colorScheme, .dark)
            .preferredColorScheme(.dark)
    }
}
