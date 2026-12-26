import Foundation
import Photos

struct Album: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
}

enum Destination: Sendable {
    case existing(Album)
    case create(String)
}

enum AlbumError: LocalizedError {
    case unavailable, denied, missing, name
    var errorDescription: String? {
        switch self {
        case .unavailable: return "Этот альбом недоступен. Выберите другой или создайте новый."
        case .denied: return "Не удалось изменить альбом. Проверьте доступ к «Фото» и попробуйте ещё раз."
        case .missing: return "Снимок недоступен. Проверьте доступ к «Фото» и обновите ленту."
        case .name: return "Укажите название альбома."
        }
    }
}

/// Keep PhotoKit calls off the main actor. Only regular, editable user albums
/// are destinations. Shared, smart, and synced albums are deliberately excluded.
actor AlbumShelf {
    private var samples = [Album(id: "trips", name: "Путешествия"), Album(id: "cozy", name: "Уютные моменты")]
    private var exampleIDs: [String: Set<String>] = [:]

    private func editable(_ collection: PHAssetCollection) -> Bool {
        collection.assetCollectionType == .album && collection.assetCollectionSubtype == .albumRegular &&
            collection.canPerform(.addContent) && collection.canPerform(.removeContent)
    }

    func albums(demo: Bool) -> [Album] {
        if demo { return samples }
        let result = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil)
        var albums: [Album] = []
        for index in 0..<result.count {
            let item = result.object(at: index)
            if editable(item) {
                albums.append(Album(id: item.localIdentifier, name: item.localizedTitle ?? "Без названия"))
            }
        }
        return albums.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func fetch(_ id: String) throws -> PHAssetCollection {
        let result = PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil)
        guard let album = result.firstObject, editable(album) else { throw AlbumError.unavailable }
        return album
    }

    private func photo(_ id: String) throws -> PHAsset {
        let result = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil)
        guard let photo = result.firstObject, !photo.isHidden, photo.mediaType == .image else {
            throw AlbumError.missing
        }
        return photo
    }

    func add(_ shot: Shot, to destination: Destination, demo: Bool) throws -> AlbumPlacement {
        guard demo == (shot.sample != nil) else { throw AlbumError.missing }
        if case .create(let name) = destination,
           name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw AlbumError.name }
        if demo {
            let album: Album
            switch destination {
            case .existing(let item):
                guard samples.contains(item) else { throw AlbumError.unavailable }
                album = item
            case .create(let name):
                album = Album(id: UUID().uuidString, name: name)
                samples.insert(album, at: 0)
            }
            let added = exampleIDs[album.id, default: []].insert(shot.id).inserted
            return AlbumPlacement(albumID: album.id, name: album.name, added: added)
        }

        let asset = try photo(shot.id)
        switch destination {
        case .existing(let choice):
            let target = try fetch(choice.id)
            let members = PHAsset.fetchAssets(in: target, options: nil)
            let placement = AlbumPlacement(albumID: choice.id, name: choice.name, added: !members.contains(asset))
            guard placement.added else { return placement }
            try PHPhotoLibrary.shared().performChangesAndWait {
                PHAssetCollectionChangeRequest(for: target)?.addAssets([asset] as NSArray)
            }
            guard PHAsset.fetchAssets(in: target, options: nil).contains(asset) else { throw AlbumError.denied }
            return placement
        case .create(let name):
            // Both the album and its first member belong to the same transaction.
            let result = CreatedAlbum()
            try PHPhotoLibrary.shared().performChangesAndWait {
                let request = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: name)
                request.addAssets([asset] as NSArray)
                result.id = request.placeholderForCreatedAssetCollection.localIdentifier
            }
            guard let id = result.id else { throw AlbumError.denied }
            return AlbumPlacement(albumID: id, name: name, added: true)
        }
    }

    /// Never remove a pre-existing membership. Even for a newly created album,
    /// undo changes only that one membership, never the album or the image.
    func undo(_ placement: AlbumPlacement, shot: Shot, demo: Bool) throws {
        guard placement.added else { return }
        guard demo == (shot.sample != nil) else { throw AlbumError.missing }
        if demo {
            exampleIDs[placement.albumID]?.remove(shot.id)
            return
        }
        let asset = try photo(shot.id)
        let target = try fetch(placement.albumID)
        let members = PHAsset.fetchAssets(in: target, options: nil)
        guard members.contains(asset) else { return }
        try PHPhotoLibrary.shared().performChangesAndWait {
            PHAssetCollectionChangeRequest(for: target, assets: members)?.removeAssets([asset] as NSArray)
        }
        guard !PHAsset.fetchAssets(in: target, options: nil).contains(asset) else { throw AlbumError.denied }
    }

    // One writer inside the synchronous performChangesAndWait block, read only after it returns.
    private final class CreatedAlbum: @unchecked Sendable { var id: String? }
}
