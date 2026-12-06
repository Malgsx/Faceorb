import CoreGraphics
import FaceOrbCore
import FaceOrbKit
import FaceOrbWeb
import Foundation

/// Lets the web app drive the same AppModel the menu bar uses, so both always agree.
final class AppBackend: FaceOrbBackend, @unchecked Sendable {
    private weak var model: AppModel?
    /// Encoded JPEGs for `/img` and `/face`, so a page of thumbnails isn't decoded and encoded
    /// again on every visit. NSCache is thread-safe and gives memory back under pressure.
    private let jpegs = NSCache<NSString, NSData>()

    init(model: AppModel) {
        self.model = model
        jpegs.totalCostLimit = 64 * 1024 * 1024
    }

    struct Gone: LocalizedError { var errorDescription: String? { "FaceOrb is quitting." } }

    /// Photos were removed: don't keep their encoded copies in memory.
    func clearImageCache() { jpegs.removeAllObjects() }

    func snapshot() async -> BackendSnapshot {
        await MainActor.run {
            guard let m = model else { return BackendSnapshot(lib: Library()) }
            return BackendSnapshot(lib: m.lib, busy: m.activity.isBusy, activity: m.activity.label,
                                   fraction: m.activity.fraction, error: m.lastError, phone: m.phoneLink())
        }
    }

    func perform(_ action: BackendAction) async throws -> String? {
        guard let m = await MainActor.run(body: { model }) else { throw Gone() }
        switch action {
        case .upload(let data, let name, let batch, let title):
            // Saving an upload (maybe a big .zip) happens off the main thread.
            try await m.addUpload(data, name: name, batch: batch, title: title)
            return nil
        case .deleteAll:
            // The files are deleted in the background; answer once they're gone.
            await MainActor.run { m.notice = nil; return m.deleteEverything() }.value
            return await MainActor.run { m.lastError ?? m.notice }
        case .deleteLastExport:
            guard let deleting = await MainActor.run(body: { m.notice = nil; return m.deleteLastExport() }) else {
                return "Nothing to delete."
            }
            await deleting.value
            return await MainActor.run { m.lastError ?? m.notice }
        default:
            return await MainActor.run { Self.perform(action, on: m) }
        }
    }

    @MainActor private static func perform(_ action: BackendAction, on m: AppModel) -> String? {
        m.notice = nil
        switch action {
        case .decide(let id, let v, let face): m.decide(id, v, faceID: face)
        case .undo(let id): m.undo(id)
        case .decideMany(let ids, let v): m.decide(ids, v)
        case .undoMany(let ids): m.undo(ids)
        case .enroll(let id):
            if !m.enroll(clusterID: id) { return "That person is gone; refresh." }
        case .thresholds(let a, let r): m.setThresholds(auto: a, review: r)
        case .autoForget(let on): m.setAutoForget(on)
        case .forgetOthers: m.forgetBystanders()
        case .forgetMe: m.forgetMe()
        case .clearPhotos(let keepMe): m.clearPhotos(keepMe: keepMe)
        case .cancel: m.cancel()
        case .importLink(let link):
            m.importLink(link)   // says so in lastError when FaceOrb is busy
            return m.lastError ?? "Importing… you can watch progress here or in the menu bar."
        case .importFolder(let path):
            let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
            guard AppModel.isFolder(url) else { return "No folder at \(path)." }
            m.importFolder(url)
            return m.lastError ?? "Scanning \(url.lastPathComponent)…"
        case .export(let options, let folder):
            let url = URL(fileURLWithPath: (folder as NSString).expandingTildeInPath)
            m.export(options, to: url)
            return m.lastError ?? "Saving \(m.exportPlan(options).count) photos to \(url.lastPathComponent)…"
        case .uploadDone: return m.scanUploads()
        case .phoneAccess(let on):
            m.phoneAccessEnabled = on
            return on ? "Phone access is on. Scan the code with your phone." : "Phone access is off."
        case .upload, .deleteAll, .deleteLastExport: return nil   // handled in perform(_:)
        }
        return m.notice
    }

    func image(photoID: String, maxPixel: Int) async -> (Data, String)? {
        guard let path = await MainActor.run(body: { model?.photo(photoID)?.localPath }) else { return nil }
        let jpeg = await cachedJPEG(key: "\(path)@\(maxPixel)") {
            Images.load(URL(fileURLWithPath: path), maxPixel: maxPixel)
        }
        return jpeg.map { ($0, "image/jpeg") }
    }

    func faceImage(photoID: String, faceID: String, maxPixel: Int) async -> Data? {
        let found: (path: String, box: NormRect)? = await MainActor.run {
            guard let m = model, let face = m.face(faceID), face.photoID == photoID,
                  let photo = m.photo(photoID) else { return nil }
            return (photo.localPath, face.box)
        }
        guard let (path, box) = found else { return nil }
        return await cachedJPEG(key: "\(path)#\(box.x),\(box.y),\(box.width),\(box.height)@\(maxPixel)") {
            // Decode only as large as the crop needs: a face filling the photo needs few pixels,
            // a small one in a group shot needs the size the photo was analysed at.
            let span = max(box.width, box.height, 0.01) * Self.faceSpan
            let decode = min(1600, max(maxPixel, Int((Double(maxPixel) / span).rounded(.up))))
            return Images.load(URL(fileURLWithPath: path), maxPixel: decode)
                .flatMap { Images.faceCrop($0, box: box, padding: (Self.faceSpan - 1) / 2) }
                .map { Self.fitted($0, maxWidth: maxPixel) }
        }
    }

    /// A face image is a square this many times the longer side of the face's box.
    private static let faceSpan = 1.7

    /// The JPEG for `key` from the cache, or encoded from `render` off the main thread and kept.
    private func cachedJPEG(key: String, render: @Sendable @escaping () -> CGImage?) async -> Data? {
        if let hit = jpegs.object(forKey: key as NSString) { return hit as Data }
        let jpegs = jpegs
        return await Task.detached(priority: .userInitiated) {
            guard let image = render(), let jpeg = Images.jpegData(image) else { return nil }
            jpegs.setObject(jpeg as NSData, forKey: key as NSString, cost: jpeg.count)
            return jpeg
        }.value
    }

    /// Scales an image down to `maxWidth` pixels wide; smaller images are returned as they are.
    private static func fitted(_ image: CGImage, maxWidth: Int) -> CGImage {
        guard image.width > maxWidth, maxWidth > 0 else { return image }
        let height = max(1, Int((Double(image.height) * Double(maxWidth) / Double(image.width)).rounded()))
        guard let ctx = CGContext(data: nil, width: maxWidth, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return image }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: maxWidth, height: height))
        return ctx.makeImage() ?? image
    }

    func enrollSelfie(_ imageData: Data) async throws -> Bool {
        guard let m = await MainActor.run(body: { model }) else { throw Gone() }
        return try await m.enrollSelfie(data: imageData)
    }
}
