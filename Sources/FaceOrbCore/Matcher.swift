import Foundation
#if canImport(Accelerate)
import Accelerate
#endif

/// Dot product of two signatures (they are L2-normalised, so this is their cosine similarity).
func cosine(_ a: [Float], _ b: [Float]) -> Float {
    let n = min(a.count, b.count)
    guard n > 0 else { return 0 }
    return a.withUnsafeBufferPointer { pa in
        b.withUnsafeBufferPointer { pb in
            #if canImport(Accelerate)
            var dot: Float = 0
            vDSP_dotpr(pa.baseAddress!, 1, pb.baseAddress!, 1, &dot, vDSP_Length(n))
            return dot
            #else
            var dot: Float = 0
            for i in 0..<n { dot += pa[i] * pb[i] }
            return dot
            #endif
        }
    }
}

public func normalized(_ v: [Float]) -> [Float] {
    let n = (v.reduce(0) { $0 + $1 * $1 }).squareRoot()
    return n > 0 ? v.map { $0 / n } : v
}

public struct PhotoMatch: Sendable {
    public var photoID: String
    public var score: Float          // best face score in the photo (-1 if no usable face)
    public var bestFaceID: String?
    public var bucket: Bucket
}

public enum Matcher {
    /// Mean of the k highest cosine similarities between `signature` and `refs`.
    static func topKMean(_ signature: [Float], _ refs: [[Float]], k: Int) -> Float {
        guard !refs.isEmpty else { return -1 }
        let n = min(max(1, k), refs.count)
        guard n <= 3 else {
            let top = refs.map { cosine(signature, $0) }.sorted(by: >).prefix(n)
            return top.reduce(0, +) / Float(n)
        }
        // The usual case (k is 3): keep the three highest in one pass, nothing allocated.
        var t0 = -Float.infinity, t1 = -Float.infinity, t2 = -Float.infinity
        for ref in refs {
            let sim = cosine(signature, ref)
            if sim > t0 { t2 = t1; t1 = t0; t0 = sim }
            else if sim > t1 { t2 = t1; t1 = sim }
            else if sim > t2 { t2 = sim }
        }
        var sum = t0
        if n > 1 { sum += t1 }
        if n > 2 { sum += t2 }
        return sum / Float(n)
    }

    /// How much a face looks like the user. Positive references raise it; if a face is
    /// closer to a rejected face than to the user, the gap is subtracted.
    public static func faceScore(_ signature: [Float], positives: [[Float]], negatives: [[Float]], k: Int) -> Float {
        let pos = topKMean(signature, positives, k: k)
        guard !negatives.isEmpty else { return pos }
        var neg = -Float.infinity
        for ref in negatives {
            let sim = cosine(signature, ref)
            if sim > neg { neg = sim }
        }
        return neg > pos ? pos - (neg - pos) : pos
    }

    private static func referenceSignatures(_ lib: Library) -> (positives: [[Float]], negatives: [[Float]]) {
        var positives: [[Float]] = [], negatives: [[Float]] = []
        for ref in lib.references {
            if ref.positive { positives.append(ref.signature) } else { negatives.append(ref.signature) }
        }
        return (positives, negatives)
    }

    /// The score of each face in `lib.faces`, in order: nil for a face without a signature,
    /// and for every face while there are no positive references.
    static func faceScores(_ lib: Library) -> [Float?] {
        let refs = referenceSignatures(lib)
        guard !refs.positives.isEmpty else { return [Float?](repeating: nil, count: lib.faces.count) }
        let k = lib.settings.topK
        return lib.faces.map { face in
            face.signature.map { faceScore($0, positives: refs.positives, negatives: refs.negatives, k: k) }
        }
    }

    public static func match(_ lib: Library) -> [String: PhotoMatch] {
        match(lib, faceScores: faceScores(lib))
    }

    /// `match(_:)` for a caller that already has `faceScores(lib)`.
    static func match(_ lib: Library, faceScores: [Float?]) -> [String: PhotoMatch] {
        let s = lib.settings
        var best: [String: (Float, String)] = [:]
        for (face, score) in zip(lib.faces, faceScores) {
            guard let score else { continue }
            if score > (best[face.photoID]?.0 ?? -.infinity) { best[face.photoID] = (score, face.id) }
        }
        var out: [String: PhotoMatch] = [:]
        out.reserveCapacity(lib.photos.count)
        for photo in lib.photos {
            let (score, faceID) = best[photo.id] ?? (-1, nil)
            let bucket: Bucket
            switch lib.verdicts[photo.id] {
            case .approved: bucket = .mine
            case .rejected: bucket = .others
            case nil:
                bucket = score >= s.autoThreshold ? .mine : score >= s.reviewThreshold ? .review : .others
            }
            out[photo.id] = PhotoMatch(photoID: photo.id, score: score, bestFaceID: faceID, bucket: bucket)
        }
        return out
    }

    /// Records a review decision. The face that made the photo a candidate (or the face the
    /// user pointed at) becomes a positive / negative reference, so the next ranking learns.
    public static func decide(_ lib: inout Library, photoID: String, verdict: Verdict, faceID: String? = nil) {
        let photoFaces = lib.faces.filter { $0.photoID == photoID }
        let chosen: Face?
        if let faceID {
            chosen = photoFaces.first { $0.id == faceID } ?? lib.faces.first { $0.id == faceID }
        } else if lib.photos.contains(where: { $0.id == photoID }) {
            // Only this photo's faces need scoring to find the one a full match would highlight.
            let refs = referenceSignatures(lib)
            var best: (score: Float, face: Face)?
            if !refs.positives.isEmpty {
                for face in photoFaces {
                    guard let sig = face.signature else { continue }
                    let score = faceScore(sig, positives: refs.positives, negatives: refs.negatives, k: lib.settings.topK)
                    if score > (best?.score ?? -.infinity) { best = (score, face) }
                }
            }
            chosen = best?.face
        } else {
            chosen = nil
        }
        record(&lib, verdict: verdict, decisions: [(photoID, chosen, photoFaces.map(\.id))])
    }

    /// Decides several photos at once (multi-select). Matches once up front, so each photo
    /// learns from the face the user saw highlighted, and a big batch stays fast.
    public static func decide(_ lib: inout Library, photoIDs: [String], verdict: Verdict) {
        let m = match(lib)
        let known = Set(lib.photos.lazy.map(\.id))
        var seen = Set<String>()
        let ids = photoIDs.filter { known.contains($0) && seen.insert($0).inserted }
        var facesByPhoto: [String: [Face]] = [:]
        for face in lib.faces where seen.contains(face.photoID) { facesByPhoto[face.photoID, default: []].append(face) }
        record(&lib, verdict: verdict, decisions: ids.map { id in
            let faces = facesByPhoto[id] ?? []
            let chosen = m[id]?.bestFaceID.flatMap { best in faces.first { $0.id == best } }
            return (id, chosen, faces.map(\.id))
        })
    }

    /// Stores the verdicts, drops the references earlier decisions on these photos added (one
    /// pass over the references for the whole batch), then adds the chosen faces as references.
    private static func record(_ lib: inout Library, verdict: Verdict,
                               decisions: [(photoID: String, chosen: Face?, faceIDs: [String])]) {
        var stale = Set<String>()
        for d in decisions {
            lib.verdicts[d.photoID] = verdict
            stale.formUnion(d.faceIDs)
        }
        removeDecisionReferences(&lib, faceIDs: stale)
        for d in decisions {
            guard let face = d.chosen, let sig = face.signature else { continue }
            lib.references.append(Reference(signature: sig, positive: verdict == .approved,
                                            origin: verdict == .approved ? .approval : .rejection, faceID: face.id))
        }
    }

    public static func undo(_ lib: inout Library, photoIDs: [String]) {
        let ids = Set(photoIDs)
        for id in ids { lib.verdicts[id] = nil }
        removeDecisionReferences(&lib, faceIDs: Set(lib.faces.lazy.filter { ids.contains($0.photoID) }.map(\.id)))
    }

    public static func undo(_ lib: inout Library, photoID: String) {
        undo(&lib, photoIDs: [photoID])
    }

    /// Drops the approval or rejection references that decisions added for these faces. Callers
    /// pick the faces by their photo rather than an id prefix, so "a.jpg" never touches "a.jpg#2.jpg".
    private static func removeDecisionReferences(_ lib: inout Library, faceIDs: Set<String>) {
        guard !faceIDs.isEmpty else { return }
        lib.references.removeAll { ref in
            guard let f = ref.faceID, ref.origin == .approval || ref.origin == .rejection else { return false }
            return faceIDs.contains(f)
        }
    }
}

/// Groups album faces into "people" so the user can enrol by clicking their own face.
public enum PeopleClusterer {
    public struct Cluster: Identifiable, Sendable {
        public var id: String { faceIDs.first ?? "" }
        public var faceIDs: [String]
        public var photoCount: Int
    }

    /// Greedy single-pass clustering against running centroids, biggest faces first.
    /// Good enough for picking yourself out of a few thousand faces in well under a second.
    public static func cluster(_ faces: [Face], threshold: Float = 0.45, minPhotos: Int = 3) -> [Cluster] {
        let usable = faces.filter { $0.signature != nil }
            .sorted { $0.box.width * $0.box.height > $1.box.width * $1.box.height }
        var centroids: [[Float]] = []
        var sums: [[Float]] = []
        var members: [[Face]] = []
        for face in usable {
            let sig = face.signature!
            var bestIdx = -1
            var bestSim = threshold
            for i in centroids.indices {
                let sim = cosine(sig, centroids[i])
                if sim >= bestSim { bestSim = sim; bestIdx = i }
            }
            if bestIdx < 0 {
                centroids.append(sig); sums.append(sig); members.append([face])
            } else {
                // Add to the running sum and renormalise the centroid where it sits.
                var squares: Float = 0
                sums[bestIdx].withUnsafeMutableBufferPointer { sum in
                    sig.withUnsafeBufferPointer { s in
                        for j in 0..<min(sum.count, s.count) { sum[j] += s[j] }
                    }
                    for v in sum { squares += v * v }
                    let norm = squares.squareRoot()
                    centroids[bestIdx].withUnsafeMutableBufferPointer { c in
                        for j in 0..<min(c.count, sum.count) { c[j] = norm > 0 ? sum[j] / norm : sum[j] }
                    }
                }
                members[bestIdx].append(face)
            }
        }
        return members.map { m in
            Cluster(faceIDs: m.map(\.id), photoCount: Set(m.map(\.photoID)).count)
        }
        .filter { $0.photoCount >= minPhotos }
        .sorted { $0.photoCount > $1.photoCount }
    }

    /// Picks up to `limit` well-spread references from a cluster (largest faces first).
    public static func references(from cluster: Cluster, faces: [Face], limit: Int = 8) -> [Reference] {
        let byID = Dictionary(uniqueKeysWithValues: faces.map { ($0.id, $0) })
        return cluster.faceIDs.prefix(limit).compactMap { id in
            byID[id]?.signature.map { Reference(signature: $0, positive: true, origin: .picked, faceID: id) }
        }
    }
}
