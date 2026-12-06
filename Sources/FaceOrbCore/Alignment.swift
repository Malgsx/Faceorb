import Foundation

/// Packed 8-bit RGB pixels, row-major, origin top-left.
public struct RGBImage: Sendable {
    public let width: Int, height: Int
    public var pixels: [UInt8]   // width * height * 3
    public init(width: Int, height: Int, pixels: [UInt8]) {
        precondition(pixels.count == width * height * 3)
        self.width = width; self.height = height; self.pixels = pixels
    }
}

public struct Point2: Codable, Hashable, Sendable {
    public var x: Double, y: Double
    public init(_ x: Double, _ y: Double) { self.x = x; self.y = y }
}

/// Five facial landmarks in pixel coordinates (origin top-left), in image order:
/// eye on the image's left, eye on the image's right, nose tip, mouth corner left, mouth corner right.
public struct FiveLandmarks: Sendable {
    public var points: [Point2]
    public init(leftEye: Point2, rightEye: Point2, nose: Point2, mouthLeft: Point2, mouthRight: Point2) {
        points = [leftEye, rightEye, nose, mouthLeft, mouthRight]
    }
}

/// 2x3 affine matrix [a -b tx; b a ty].
public struct Similarity: Sendable {
    public var a: Double, b: Double, tx: Double, ty: Double
}

public enum FaceAligner {
    public static let size = 112
    /// ArcFace / SFace 112x112 landmark template (same as OpenCV FaceRecognizerSF.alignCrop).
    public static let template: [Point2] = [
        Point2(38.2946, 51.6963), Point2(73.5318, 51.5014), Point2(56.0252, 71.7366),
        Point2(41.5493, 92.3655), Point2(70.7299, 92.2041),
    ]

    /// Least-squares similarity transform (rotation + uniform scale + translation) src -> dst.
    public static func similarity(from src: [Point2], to dst: [Point2]) -> Similarity {
        let n = Double(src.count)
        let msx = src.map(\.x).reduce(0, +) / n, msy = src.map(\.y).reduce(0, +) / n
        let mdx = dst.map(\.x).reduce(0, +) / n, mdy = dst.map(\.y).reduce(0, +) / n
        var num = 0.0, cross = 0.0, den = 0.0
        for (s, d) in zip(src, dst) {
            let sx = s.x - msx, sy = s.y - msy, dx = d.x - mdx, dy = d.y - mdy
            num += sx * dx + sy * dy
            cross += sx * dy - sy * dx
            den += sx * sx + sy * sy
        }
        let a = den > 0 ? num / den : 1, b = den > 0 ? cross / den : 0
        return Similarity(a: a, b: b, tx: mdx - (a * msx - b * msy), ty: mdy - (b * msx + a * msy))
    }

    /// Warps the face to 112x112 and returns the SFace input tensor: Float32, NCHW, RGB, 0...255.
    public static func alignedTensor(_ image: RGBImage, landmarks: FiveLandmarks) -> [Float] {
        alignedTensor(pixels: image.pixels, width: image.width, height: image.height, bytesPerPixel: 3, landmarks: landmarks)
    }

    /// The same, reading pixels in place from a row-major buffer whose pixels are `bytesPerPixel`
    /// bytes apart and start with R, G, B: 3 for packed RGB, 4 for RGBA / RGBX (no copy to RGB needed).
    public static func alignedTensor(pixels: [UInt8], width: Int, height: Int, bytesPerPixel: Int,
                                     landmarks: FiveLandmarks) -> [Float] {
        precondition(bytesPerPixel >= 3 && width >= 0 && height >= 0 && pixels.count >= width * height * bytesPerPixel)
        let m = similarity(from: landmarks.points, to: template)
        // Invert [a -b; b a] analytically.
        let det = m.a * m.a + m.b * m.b
        let ia = m.a / det, ib = -m.b / det
        let s = size, plane = s * s
        var out = [Float](repeating: 0, count: 3 * plane)
        let w = width, h = height, bpp = bytesPerPixel
        out.withUnsafeMutableBufferPointer { out in
            pixels.withUnsafeBufferPointer { px in
                for oy in 0..<s {
                    for ox in 0..<s {
                        let u = Double(ox) - m.tx, v = Double(oy) - m.ty
                        let sx = ia * u - ib * v
                        let sy = ib * u + ia * v
                        let x0 = Int(sx.rounded(.down)), y0 = Int(sy.rounded(.down))
                        let fx = Float(sx - Double(x0)), fy = Float(sy - Double(y0))
                        // Bilinear: the four neighbours in a fixed order (the sums must not be
                        // reordered, or the tensor stops matching the reference), skipping those
                        // outside the image.
                        let x1 = x0 + 1, y1 = y0 + 1
                        let inX0 = x0 >= 0 && x0 < w, inX1 = x1 >= 0 && x1 < w
                        var r: Float = 0, g: Float = 0, b: Float = 0
                        if y0 >= 0 && y0 < h {
                            let row = y0 * w
                            let w00 = (1 - fx) * (1 - fy), w10 = fx * (1 - fy)
                            if inX0 && w00 != 0 {
                                let i = (row + x0) * bpp
                                r += Float(px[i]) * w00; g += Float(px[i + 1]) * w00; b += Float(px[i + 2]) * w00
                            }
                            if inX1 && w10 != 0 {
                                let i = (row + x1) * bpp
                                r += Float(px[i]) * w10; g += Float(px[i + 1]) * w10; b += Float(px[i + 2]) * w10
                            }
                        }
                        if y1 >= 0 && y1 < h {
                            let row = y1 * w
                            let w01 = (1 - fx) * fy, w11 = fx * fy
                            if inX0 && w01 != 0 {
                                let i = (row + x0) * bpp
                                r += Float(px[i]) * w01; g += Float(px[i + 1]) * w01; b += Float(px[i + 2]) * w01
                            }
                            if inX1 && w11 != 0 {
                                let i = (row + x1) * bpp
                                r += Float(px[i]) * w11; g += Float(px[i + 1]) * w11; b += Float(px[i + 2]) * w11
                            }
                        }
                        let o = oy * s + ox
                        out[o] = r; out[plane + o] = g; out[2 * plane + o] = b
                    }
                }
            }
        }
        return out
    }
}
