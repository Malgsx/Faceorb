import Foundation

/// A rectangle in normalized image coordinates (0...1, origin top-left).
public struct NormRect: Codable, Hashable, Sendable {
    public var x: Double, y: Double, width: Double, height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }
}

public struct Photo: Codable, Identifiable, Hashable, Sendable {
    public var id: String          // "<source>/<key>", stable across re-imports
    public var name: String
    public var source: String      // e.g. "pixieset:987654321", "link:3f2a9c" or "folder:/Users/me/Pictures/Party"
    public var localPath: String   // file on disk we analyse and show
    public var remoteURL: String?
    public var analyzed: Bool = false

    public init(id: String, name: String, source: String, localPath: String, remoteURL: String? = nil) {
        self.id = id; self.name = name; self.source = source; self.localPath = localPath; self.remoteURL = remoteURL
    }
}

/// One detected face. `signature` is the 128-number SFace embedding (L2-normalised);
/// it is the only biometric data FaceOrb keeps and can be wiped per face.
public struct Face: Codable, Identifiable, Hashable, Sendable {
    public var id: String          // "<photoID>#<index>"
    public var photoID: String
    public var box: NormRect
    public var signature: [Float]?

    public init(id: String, photoID: String, box: NormRect, signature: [Float]?) {
        self.id = id; self.photoID = photoID; self.box = box; self.signature = signature
    }

    // The signature is saved as its Float32 bytes (little-endian; base64 in JSON), which is
    // several times smaller and faster to read than an array of 128 decimal numbers. Libraries
    // saved by earlier builds hold that array, and still load.
    private enum CodingKeys: String, CodingKey { case id, photoID, box, signature }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        photoID = try c.decode(String.self, forKey: .photoID)
        box = try c.decode(NormRect.self, forKey: .box)
        if try !c.contains(.signature) || c.decodeNil(forKey: .signature) {
            signature = nil
        } else if let packed = try? c.decode(Data.self, forKey: .signature) {
            guard let floats = Self.floats(fromLittleEndian: packed) else {
                throw DecodingError.dataCorruptedError(forKey: .signature, in: c,
                                                       debugDescription: "Signature length isn't a whole number of Float32 values.")
            }
            signature = floats
        } else {
            signature = try c.decode([Float].self, forKey: .signature)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(photoID, forKey: .photoID)
        try c.encode(box, forKey: .box)
        try c.encodeIfPresent(signature.map(Self.littleEndianData), forKey: .signature)
    }

    static func littleEndianData(_ floats: [Float]) -> Data {
        #if _endian(little)
        return floats.withUnsafeBufferPointer { Data(buffer: $0) }
        #else
        var data = Data(capacity: floats.count * 4)
        for f in floats { withUnsafeBytes(of: f.bitPattern.littleEndian) { data.append(contentsOf: $0) } }
        return data
        #endif
    }

    static func floats(fromLittleEndian data: Data) -> [Float]? {
        guard data.count % 4 == 0 else { return nil }
        var floats = [Float](repeating: 0, count: data.count / 4)
        _ = floats.withUnsafeMutableBytes { data.copyBytes(to: $0) }
        #if !_endian(little)
        floats = floats.map { Float(bitPattern: UInt32(littleEndian: $0.bitPattern)) }
        #endif
        return floats
    }
}

public enum Verdict: String, Codable, Sendable { case approved, rejected }

public enum Bucket: String, Codable, CaseIterable, Sendable {
    case mine, review, others
    public var title: String {
        switch self {
        case .mine: "My photos"
        case .review: "Needs review"
        case .others: "Everyone else"
        }
    }
}

/// A face signature known to be (positive) or not be (negative) the user.
public struct Reference: Codable, Hashable, Sendable {
    public enum Origin: String, Codable, Sendable { case selfie, picked, approval, rejection }
    public var signature: [Float]
    public var positive: Bool
    public var origin: Origin
    public var faceID: String?     // album face it came from, if any

    public init(signature: [Float], positive: Bool, origin: Origin, faceID: String? = nil) {
        self.signature = signature; self.positive = positive; self.origin = origin; self.faceID = faceID
    }
}

public struct MatchSettings: Codable, Hashable, Sendable {
    /// Photo score at or above which a photo is auto-filed as "mine".
    public var autoThreshold: Float = 0.50
    /// Photo score at or above which (but below `autoThreshold`) a photo goes to review.
    public var reviewThreshold: Float = 0.32
    /// Score a face against the mean of its k closest positive references, which keeps one
    /// odd side-view approval from dragging look-alikes into review.
    public var topK: Int = 3
    /// Faces narrower than this many pixels (in the analysed image) are ignored.
    public var minFacePixels: Double = 40
    /// After review, drop signatures of faces that are clearly not the user.
    public var forgetBystandersAutomatically: Bool = false
    public init() {}

    /// The cutoffs the sliders allow: auto-file at 30–90%, review from 15% up to the auto cutoff.
    public mutating func setThresholds(auto: Float, review: Float) {
        autoThreshold = min(max(auto, 0.3), 0.9)
        reviewThreshold = min(max(review, 0.15), autoThreshold)
    }

    // Settings saved by another build may lack fields (or have extra ones): keep defaults for those.
    private enum CodingKeys: String, CodingKey {
        case autoThreshold, reviewThreshold, topK, minFacePixels, forgetBystandersAutomatically
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = MatchSettings()
        autoThreshold = (try? c.decodeIfPresent(Float.self, forKey: .autoThreshold)) ?? d.autoThreshold
        reviewThreshold = (try? c.decodeIfPresent(Float.self, forKey: .reviewThreshold)) ?? d.reviewThreshold
        topK = (try? c.decodeIfPresent(Int.self, forKey: .topK)) ?? d.topK
        minFacePixels = (try? c.decodeIfPresent(Double.self, forKey: .minFacePixels)) ?? d.minFacePixels
        forgetBystandersAutomatically = (try? c.decodeIfPresent(Bool.self, forKey: .forgetBystandersAutomatically)) ?? d.forgetBystandersAutomatically
    }
}

public struct Library: Codable, Sendable {
    public var version = 1
    public var photos: [Photo] = []
    public var faces: [Face] = []
    public var references: [Reference] = []
    public var verdicts: [String: Verdict] = [:]   // photoID -> verdict
    public var settings = MatchSettings()
    public var albums: [String: String] = [:]      // source -> human title
    /// Where each album came from (source -> origin), so it can be found again later.
    public var albumOrigins: [String: AlbumOrigin] = [:]
    /// Folders photos were saved to, newest first.
    public var exports: [ExportRecord] = []
    public init() {}

    static let maxExports = 10

    /// Remembers a save folder, newest first, one entry per folder.
    public mutating func recordExport(folder: String, count: Int, at date: Date = Date()) {
        exports.removeAll { $0.folder == folder }
        exports.insert(ExportRecord(folder: folder, count: count, date: date), at: 0)
        if exports.count > Self.maxExports { exports.removeLast(exports.count - Self.maxExports) }
    }

    /// The folder a folder import came from, or nil for other sources.
    public static func folderPath(forSource source: String) -> String? {
        source.hasPrefix("folder:") ? String(source.dropFirst("folder:".count)) : nil
    }

    // Lenient decoding: a library.json from an older build (missing newer keys) must still load,
    // because LibraryStore.load() falls back to an empty library when decoding fails.
    private enum CodingKeys: String, CodingKey {
        case version, photos, faces, references, verdicts, settings, albums, albumOrigins, exports
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        photos = try c.decodeIfPresent([Photo].self, forKey: .photos) ?? []
        faces = try c.decodeIfPresent([Face].self, forKey: .faces) ?? []
        references = try c.decodeIfPresent([Reference].self, forKey: .references) ?? []
        verdicts = try c.decodeIfPresent([String: Verdict].self, forKey: .verdicts) ?? [:]
        settings = try c.decodeIfPresent(MatchSettings.self, forKey: .settings) ?? MatchSettings()
        albums = try c.decodeIfPresent([String: String].self, forKey: .albums) ?? [:]
        albumOrigins = (try? c.decodeIfPresent([String: AlbumOrigin].self, forKey: .albumOrigins)) ?? [:]
        exports = (try? c.decodeIfPresent([ExportRecord].self, forKey: .exports)) ?? []
    }
}

/// Where an album was imported from.
public struct AlbumOrigin: Codable, Sendable, Equatable {
    /// The link as pasted (folder imports keep their path in the source id).
    public var link: String?
    public var importedAt: Date?
    public init(link: String? = nil, importedAt: Date? = Date()) {
        self.link = link
        self.importedAt = importedAt
    }
}

/// A folder photos were saved to.
public struct ExportRecord: Codable, Sendable, Equatable, Identifiable {
    public var folder: String
    public var count: Int
    public var date: Date
    public var id: String { folder }
    public init(folder: String, count: Int, date: Date) {
        self.folder = folder
        self.count = count
        self.date = date
    }
}
