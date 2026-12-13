import Foundation
import Photos
import UIKit

/// 存進相簿「Looks」。權限拒絕時回報，由畫面提示開啟設定。
enum PhotoLibrarySaver {
    static let albumTitle = "Looks"

    enum SaveError: Error { case denied, failed }

    static func authorize() async -> Bool {
        // 除錯與測試用：`-fakePhotosDenied` 直接當作權限被拒。
        if ProcessInfo.processInfo.arguments.contains("-fakePhotosDenied") { return false }
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        switch status {
        case .authorized, .limited: return true
        case .notDetermined:
            let new = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            return new == .authorized || new == .limited
        default: return false
        }
    }

    /// 存一個檔進相簿，並放進「Looks」相簿（沒有就建立）。
    static func save(_ url: URL, toAlbum: Bool = true) async throws {
        guard await authorize() else { throw SaveError.denied }
        let title = albumTitle
        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            request.addResource(with: .photo, fileURL: url, options: nil)
            guard toAlbum, let placeholder = request.placeholderForCreatedAsset else { return }
            let options = PHFetchOptions()
            options.predicate = NSPredicate(format: "title = %@", title)
            let existing = PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: options)
            if let album = existing.firstObject, let change = PHAssetCollectionChangeRequest(for: album) {
                change.addAssets([placeholder] as NSArray)
            } else {
                PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
                    .addAssets([placeholder] as NSArray)
            }
        }
    }

    @MainActor static func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }
}
