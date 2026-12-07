import CoreGraphics
import CoreML
import FaceOrbCore
import Foundation
import Vision

/// A face found by Apple Vision, with the five points SFace alignment needs.
public struct DetectedFace: Sendable {
    public var box: NormRect
    public var landmarks: FiveLandmarks
    public var pixelWidth: Double
}

public enum FaceDetector {
    /// Runs Vision's face landmarks request (it detects faces too) entirely on-device.
    public static func detect(_ image: CGImage) throws -> [DetectedFace] {
        let request = VNDetectFaceLandmarksRequest()
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        let W = Double(image.width), H = Double(image.height)
        let size = CGSize(width: W, height: H)

        return (request.results ?? []).compactMap { obs -> DetectedFace? in
            guard let lm = obs.landmarks else { return nil }
            // Vision uses a bottom-left origin; flip to top-left pixel coordinates.
            func points(_ region: VNFaceLandmarkRegion2D?) -> [Point2] {
                (region?.pointsInImage(imageSize: size) ?? []).map { Point2(Double($0.x), H - Double($0.y)) }
            }
            func centroid(_ p: [Point2]) -> Point2? {
                p.isEmpty ? nil : Point2(p.map(\.x).reduce(0, +) / Double(p.count), p.map(\.y).reduce(0, +) / Double(p.count))
            }
            guard let eyeA = points(lm.leftPupil).first ?? centroid(points(lm.leftEye)),
                  let eyeB = points(lm.rightPupil).first ?? centroid(points(lm.rightEye)),
                  let nose = centroid(points(lm.nose)) else { return nil }
            let lips = points(lm.outerLips)
            guard let mouthL = lips.min(by: { $0.x < $1.x }), let mouthR = lips.max(by: { $0.x < $1.x }) else { return nil }
            // Template order is by position in the image, not the subject's left/right.
            let (eyeL, eyeR) = eyeA.x <= eyeB.x ? (eyeA, eyeB) : (eyeB, eyeA)

            let bb = obs.boundingBox
            let box = NormRect(x: Double(bb.minX), y: 1 - Double(bb.maxY), width: Double(bb.width), height: Double(bb.height))
            return DetectedFace(box: box,
                                landmarks: FiveLandmarks(leftEye: eyeL, rightEye: eyeR, nose: nose, mouthLeft: mouthL, mouthRight: mouthR),
                                pixelWidth: Double(bb.width) * W)
        }
    }
}

/// SFace (OpenCV Zoo, Apache-2.0) via Apple Core ML: 112x112 aligned face -> 128-d signature.
public final class FaceEmbedder: @unchecked Sendable {
    public static let modelFile = "SFace.mlmodelc"
    private let model: MLModel

    public enum EmbedderError: LocalizedError {
        case modelMissing, noOutput
        public var errorDescription: String? {
            switch self {
            case .modelMissing: "The face model (\(FaceEmbedder.modelFile)) is missing from the app bundle. Rebuild with scripts/build-app.sh."
            case .noOutput: "The face model returned no output."
            }
        }
    }

    private static func locateModel() -> URL? {
        if let url = Bundle.main.url(forResource: "SFace", withExtension: "mlmodelc") { return url }
        let support = LibraryStore.defaultRoot.appendingPathComponent("models/\(modelFile)")
        return FileManager.default.fileExists(atPath: support.path) ? support : nil
    }

    /// Loads the compiled Core ML model at `modelURL`, or the one in the app bundle / Application Support when nil.
    public init(modelURL: URL? = nil) throws {
        guard let modelURL = modelURL ?? Self.locateModel() else { throw EmbedderError.modelMissing }
        let config = MLModelConfiguration()
        config.computeUnits = .all
        model = try MLModel(contentsOf: modelURL, configuration: config)
    }

    public func embed(_ tensor: [Float]) throws -> [Float] {
        let input = try MLMultiArray(shape: [1, 3, 112, 112], dataType: .float32)
        tensor.withUnsafeBytes { src in
            if let base = src.baseAddress {
                memcpy(input.dataPointer, base, min(src.count, input.count * MemoryLayout<Float>.size))
            }
        }
        let provider = try MLDictionaryFeatureProvider(dictionary: ["data": MLFeatureValue(multiArray: input)])
        let outputs = try model.prediction(from: provider)
        guard let out = outputs.featureValue(for: "fc1")?.multiArrayValue else { throw EmbedderError.noOutput }

        let count = out.count
        var floats = [Float](repeating: 0, count: count)
        var squares: Float = 0
        if out.dataType == .float32 && out.strides.last?.intValue == 1 {
            let ptr = out.dataPointer.assumingMemoryBound(to: Float.self)
            floats.withUnsafeMutableBufferPointer { buf in
                for i in 0..<count {
                    let v = ptr[i]
                    buf[i] = v
                    squares += v * v
                }
                let norm = squares.squareRoot()
                if norm > 0 { for i in 0..<count { buf[i] /= norm } }
            }
        } else {
            for i in 0..<count {
                let v = out[i].floatValue
                floats[i] = v
                squares += v * v
            }
            let norm = squares.squareRoot()
            if norm > 0 { for i in 0..<count { floats[i] /= norm } }
        }
        return floats
    }
}

public enum FaceAnalyzer {
    /// Detects every face in a photo and computes its signature. Pixels never leave the Mac.
    public static func analyze(photo: Photo, embedder: FaceEmbedder, minFacePixels: Double) throws -> [Face] {
        guard let cg = Images.load(URL(fileURLWithPath: photo.localPath)) else { return [] }
        return try detectAndEmbed(cg, embedder: embedder, minFacePixels: minFacePixels)
            .enumerated().map { i, f in Face(id: "\(photo.id)#\(i)", photoID: photo.id, box: f.0.box, signature: f.1) }
    }

    /// For selfies: the largest face in each image, nothing else is kept.
    public static func largestFaceSignature(in url: URL, embedder: FaceEmbedder) throws -> [Float]? {
        try largestFaceSignature(Images.load(url), embedder: embedder)
    }

    /// Same, for image bytes uploaded from the web app. Nothing is written to disk.
    public static func largestFaceSignature(data: Data, embedder: FaceEmbedder) throws -> [Float]? {
        try largestFaceSignature(Images.load(data: data), embedder: embedder)
    }

    private static func largestFaceSignature(_ image: CGImage?, embedder: FaceEmbedder) throws -> [Float]? {
        guard let image else { return nil }
        return try detectAndEmbed(image, embedder: embedder, minFacePixels: 60)
            .max { $0.0.pixelWidth < $1.0.pixelWidth }?.1
    }

    static func detectAndEmbed(_ cg: CGImage, embedder: FaceEmbedder, minFacePixels: Double) throws -> [(DetectedFace, [Float])] {
        // Detect first: most album photos have no face big enough to use, and those never need
        // their pixels copied out. The aligner reads the RGBA buffer directly.
        let faces = try FaceDetector.detect(cg).filter { $0.pixelWidth >= minFacePixels }
        guard !faces.isEmpty, let image = Images.rgba(cg) else { return [] }
        return try faces.map { face in
            let tensor = FaceAligner.alignedTensor(pixels: image.bytes, width: image.width, height: image.height,
                                                   bytesPerPixel: 4, landmarks: face.landmarks)
            return (face, try embedder.embed(tensor))
        }
    }
}
