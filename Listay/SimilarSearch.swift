import Foundation
import Photos
#if os(iOS)
import UIKit
#endif

/// Lives for exactly one library snapshot. A serial worker bounds outstanding
/// requests. It never writes thumbnails or descriptors to the progress file.
actor SimilarSearch {
    private let index: NearbyIndex
    private var cache = [String: VisualSignature]()
    private var order = [String]()
    private let loadExample: (@Sendable (Shot) -> VisualSignature?)?

    init(_ shots: [Shot], loadExample: (@Sendable (Shot) -> VisualSignature?)? = nil) {
        index = NearbyIndex(shots)
        self.loadExample = loadExample
    }

    func find(_ anchor: Shot, excluding decided: Set<String>) -> [Shot] {
        guard !Task.isCancelled, !decided.contains(anchor.id) else { return [] }
        let candidates = index.candidates(for: anchor, excluding: decided)
        guard !candidates.isEmpty else { return [] }

        // Recheck identity, edit time and eligibility before using even a cached descriptor.
        var assets: [String: PHAsset] = [:]
        let real = ([anchor] + candidates).filter { $0.sample == nil }
        if !real.isEmpty {
            let access = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            guard access == .authorized || access == .limited else { return [] }
            let fetched = PHAsset.fetchAssets(withLocalIdentifiers: real.map(\.id), options: nil)
            fetched.enumerateObjects { asset, _, _ in
                if Library.eligible(asset) { assets[asset.localIdentifier] = asset }
            }
        }

        func descriptor(_ shot: Shot) -> VisualSignature? {
            guard !Task.isCancelled else { return nil }
            let asset = assets[shot.id]
            if shot.sample == nil {
                guard let asset, Library.shot(asset) == shot else { return nil }
            }
            if let signature = cache[shot.id] { return signature }
            let signature = autoreleasepool { () -> VisualSignature? in
                if shot.sample != nil, let loadExample { return loadExample(shot) }
                #if os(iOS)
                if let sample = shot.sample, let image = UIImage(named: sample) {
                    return Self.descriptor(image)
                }
                guard let asset else { return nil }
                let options = PHImageRequestOptions()
                options.isNetworkAccessAllowed = false
                options.isSynchronous = true
                options.resizeMode = .exact
                options.deliveryMode = .highQualityFormat
                var image: UIImage?
                PHImageManager.default().requestImage(
                    for: asset, targetSize: CGSize(width: 224, height: 224),
                    contentMode: .aspectFit, options: options
                ) { bitmap, info in
                    guard info?[PHImageCancelledKey] as? Bool != true, info?[PHImageErrorKey] == nil else { return }
                    image = bitmap
                }
                return image.flatMap(Self.descriptor)
                #else
                return nil
                #endif
            }
            guard let signature else { return nil }
            if order.count >= 96 { cache[order.removeFirst()] = nil }
            cache[shot.id] = signature
            order.append(shot.id)
            return signature
        }

        guard let source = descriptor(anchor) else { return [] }
        var scored: [(Shot, Double)] = []
        for candidate in candidates {
            guard !Task.isCancelled else { return [] }
            guard let other = descriptor(candidate) else { continue }
            scored.append((candidate, source.similarity(to: other, screenshot: anchor.isScreenshot)))
        }
        return NearbyIndex.group(for: anchor, scored: scored)
    }

    #if os(iOS)
    private static func descriptor(_ image: UIImage) -> VisualSignature? {
        // UIImage.draw applies EXIF rotation/mirroring before we compare two pixel grids.
        guard min(image.size.width, image.size.height) > 0 else { return nil }
        if image.imageOrientation == .up, let source = image.cgImage { return VisualSignature(source) }
        let factor = 224 / max(image.size.width, image.size.height)
        let size = CGSize(width: max(1, (image.size.width * factor).rounded()),
                          height: max(1, (image.size.height * factor).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return image.cgImage.flatMap(VisualSignature.init)
    }
    #endif
}
