import AppKit
import CoreGraphics
import CoreImage
import CoreImage.CIFilterBuiltins
import FaceOrbCore
import ImageIO

public enum Images {
    /// Decodes an image with EXIF orientation applied, downsampled so the long side is at most `maxPixel`.
    public static func load(_ url: URL, maxPixel: Int = 1600) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return thumbnail(from: src, maxPixel: maxPixel)
    }

    public static func load(data: Data, maxPixel: Int = 1600) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return thumbnail(from: src, maxPixel: maxPixel)
    }

    /// Decodes right away (not lazily on first draw), so the work happens on the caller's thread.
    static func thumbnail(from source: CGImageSource, maxPixel: Int) -> CGImage? {
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary)
    }

    private static func encode(_ image: CGImage, type: String, properties: [CFString: Any]? = nil) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(out, type as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, properties as CFDictionary?)
        return CGImageDestinationFinalize(dest) ? out as Data : nil
    }

    /// JPEG for the web app (browsers can't show HEIC/TIFF, and originals can be huge).
    public static func jpegData(_ image: CGImage, quality: Double = 0.82) -> Data? {
        encode(image, type: "public.jpeg", properties: [kCGImageDestinationLossyCompressionQuality: quality])
    }

    /// Renders into sRGB as packed RGBX bytes (4 per pixel, the fourth unused), row-major from the
    /// top-left: what `FaceAligner.alignedTensor(pixels:width:height:bytesPerPixel:landmarks:)` reads with 4.
    public static func rgba(_ image: CGImage) -> (bytes: [UInt8], width: Int, height: Int)? {
        let w = image.width, h = image.height
        guard w > 0, h > 0 else { return nil }
        var rgba = [UInt8](repeating: 0, count: w * h * 4)
        let ok: Bool = rgba.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? (rgba, w, h) : nil
    }

    /// A QR code for `text` as PNG, with sharp modules `scale` pixels wide and the quiet zone around it.
    public static func qrPNG(_ text: String, scale: CGFloat = 10) -> Data? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: scale, y: scale)),
              let cg = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return encode(cg, type: "public.png")
    }

    /// A square-ish crop around a face, padded so hair and chin show.
    public static func faceCrop(_ image: CGImage, box: NormRect, padding: Double = 0.35) -> CGImage? {
        let W = Double(image.width), H = Double(image.height)
        let side = max(box.width * W, box.height * H) * (1 + 2 * padding)
        let cx = (box.x + box.width / 2) * W, cy = (box.y + box.height / 2) * H
        let rect = CGRect(x: cx - side / 2, y: cy - side / 2, width: side, height: side)
            .intersection(CGRect(x: 0, y: 0, width: W, height: H)).integral
        return image.cropping(to: rect)
    }
}

/// In-memory thumbnail cache shared by the grids. NSCache is thread-safe, so lookups don't
/// queue behind one another and several images decode at once, off the caller's thread.
public final class ThumbnailCache: @unchecked Sendable {
    public static let shared = ThumbnailCache()
    private let cache = NSCache<NSString, NSImage>()

    init() {
        // Bounded by decoded size, not count: a 1600px preview costs twenty times a grid thumbnail.
        cache.totalCostLimit = 256 * 1024 * 1024
    }

    public func thumbnail(path: String, maxPixel: Int = 360) async -> NSImage? {
        await image(key: "\(path)@\(maxPixel)") {
            Images.load(URL(fileURLWithPath: path), maxPixel: maxPixel)
        }
    }

    /// A crop around one face. The photo is decoded at `maxPixel` (smaller than the analysed
    /// copy: face tiles are small on screen), and only the crop is kept.
    public func face(path: String, box: NormRect, maxPixel: Int = 800) async -> NSImage? {
        await image(key: "\(path)#\(box.x),\(box.y)@\(maxPixel)") {
            Images.load(URL(fileURLWithPath: path), maxPixel: maxPixel).flatMap { Images.faceCrop($0, box: box) }
        }
    }

    /// NSImage isn't Sendable, but these are never changed after they're made.
    private struct Loaded: @unchecked Sendable { let image: NSImage? }

    private func image(key: String, decode: @Sendable @escaping () -> CGImage?) async -> NSImage? {
        if let hit = cache.object(forKey: key as NSString) { return hit }
        let cache = cache
        let task = Task.detached(priority: .userInitiated) { () -> Loaded in
            // A cell scrolled away before its turn came doesn't need decoding.
            guard !Task.isCancelled, let cg = decode() else { return Loaded(image: nil) }
            let image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            cache.setObject(image, forKey: key as NSString, cost: cg.width * cg.height * 4)
            return Loaded(image: image)
        }
        // A detached task doesn't inherit cancellation, so pass it on.
        return await withTaskCancellationHandler { await task.value.image } onCancel: { task.cancel() }
    }
}
