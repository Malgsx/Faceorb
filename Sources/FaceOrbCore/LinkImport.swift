import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Imports photos from any link: a web page with photos on it, a direct image link, or a .zip
/// of photos. Dropbox share links are switched to their download form, and Pixieset galleries
/// (including photographers' own domains) are recognised so PixiesetClient can take over.
///
/// Pages that need a sign-in or build their gallery with JavaScript (Google Photos, iCloud)
/// show no photos to a plain download; for those, download the album and import the folder.
public struct LinkImporter: Sendable {
    public enum Content: Sendable {
        /// A Pixieset gallery: the page that was fetched and where it ended up after redirects,
        /// for `PixiesetClient.resolve(html:finalURL:)` (no second request for the page).
        case pixieset(html: String, finalURL: URL)
        /// Photos to download, then ones to try if none of those turn out to be photos.
        case images([URL], fallback: [URL] = [])
        case zip(URL)          // already downloaded to a temporary file
    }

    public struct Album: Sendable {
        public var title: String
        public var source: String
        public var content: Content
        /// Rough download size, for the disk space check.
        public var estimatedBytes: Int64
    }

    public enum ImportError: LocalizedError {
        case noPhotos, httpStatus(Int), unzipFailed
        public var errorDescription: String? {
            switch self {
            case .noPhotos: "No photos found at that link. If the album needs a sign-in or is on Google Photos or iCloud, download it and choose the folder instead."
            case .httpStatus(let code): "The link answered with an error (HTTP \(code))."
            case .unzipFailed: "Couldn't open the .zip file."
            }
        }
    }

    public var session: URLSession
    public var userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) FaceOrb/0.1 (personal photo sorting)"
    /// Smaller downloads are icons, logos and thumbnails, not photos.
    public var minimumPhotoBytes = 20_000

    public init(session: URLSession = .shared) { self.session = session }

    /// A stable album id for a link, so importing it again adds to the same album.
    public static func source(for link: URL) -> String { "link:\(hash(link.absoluteString))" }

    static func hash(_ s: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return String(h, radix: 16)
    }

    /// Dropbox "?dl=0" links open a preview page; "?dl=1" returns the file, or a .zip of a folder.
    static func directDownloadURL(_ url: URL) -> URL {
        guard let host = url.host?.lowercased(), host == "dropbox.com" || host.hasSuffix(".dropbox.com"),
              var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        comps.queryItems = (comps.queryItems ?? []).filter { $0.name != "dl" && $0.name != "raw" } + [.init(name: "dl", value: "1")]
        return comps.url ?? url
    }

    /// The file type of downloaded bytes, or nil if they aren't a photo FaceOrb can read.
    static func imageExtension(for data: Data) -> String? {
        let b = [UInt8](data.prefix(12))
        guard b.count >= 12 else { return nil }
        if b[0] == 0xFF, b[1] == 0xD8 { return "jpg" }
        if b[0] == 0x89, b[1] == 0x50, b[2] == 0x4E, b[3] == 0x47 { return "png" }
        if b[0...3].elementsEqual([0x52, 0x49, 0x46, 0x46]), b[8...11].elementsEqual([0x57, 0x45, 0x42, 0x50]) { return "webp" }
        if b[0...3].elementsEqual([0x49, 0x49, 0x2A, 0x00]) || b[0...3].elementsEqual([0x4D, 0x4D, 0x00, 0x2A]) { return "tiff" }
        if b[4...7].elementsEqual([0x66, 0x74, 0x79, 0x70]) {   // "ftyp": HEIC/HEIF/AVIF family
            let brand = String(decoding: b[8...11], as: UTF8.self)
            if ["heic", "heix", "hevc", "heim", "heis", "mif1", "msf1"].contains(brand) { return "heic" }
        }
        return nil
    }

    static func isZip(_ data: Data) -> Bool { data.prefix(4).elementsEqual([0x50, 0x4B, 0x03, 0x04]) }

    /// A file's size and first bytes: enough for `isZip` and `imageExtension(for:)` without reading it all.
    static func sniff(_ file: URL) -> (size: Int64, head: Data) {
        let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int64) ?? 0
        let head = (try? FileHandle(forReadingFrom: file)).map { h -> Data in defer { try? h.close() }; return h.readData(ofLength: 16) } ?? Data()
        return (size, head)
    }

    private static func attribute(_ name: String) -> NSRegularExpression {
        PixiesetClient.regex(#"(?i)\b"# + name + #"\s*=\s*["']([^"']+)["']"#)
    }
    private static let imageFile = #"\.(?:jpe?g|png|heic|heif|webp|tiff?)(?:[?#][^"'\s]*)?"#
    private static let linkedImagePattern = PixiesetClient.regex(#"(?i)<a\b[^>]*?\bhref\s*=\s*["']([^"']+?"# + imageFile + #")["']"#)
    private static let imageTagPattern = PixiesetClient.regex(#"(?i)(<(?:img|source)\b[^>]*>)"#)
    private static let srcsetPatterns = ["srcset", "data-srcset"].map(attribute)
    private static let srcPatterns = ["data-full", "data-large", "data-original", "data-lazy-src", "data-src", "src"].map(attribute)
    private static let ogImagePattern = PixiesetClient.regex(#"(?i)<meta\b[^>]*?property\s*=\s*["']og:image["'][^>]*?content\s*=\s*["']([^"']+)["']"#)
    private static let ogTitlePattern = PixiesetClient.regex(#"<meta\b[^>]*?property\s*=\s*["']og:title["'][^>]*?content\s*=\s*["']([^"']+)["']"#)
    private static let titlePattern = PixiesetClient.regex(#"<title[^>]*>\s*([^<]+?)\s*</title>"#)

    /// Photo addresses on a web page. When the page links to full-size images (a gallery of
    /// thumbnails), only those links are used, so each photo isn't downloaded twice; the images
    /// shown on the page are the fallback, for sites whose ".jpg" links lead to web pages.
    static func imageURLs(inPage html: String, base: URL) -> (primary: [URL], fallback: [URL]) {
        let linked = PixiesetClient.allMatches(linkedImagePattern, in: html)

        var embedded: [String] = []
        for tag in PixiesetClient.allMatches(imageTagPattern, in: html) {
            for pattern in srcsetPatterns {
                if let set = PixiesetClient.firstMatch(pattern, in: tag) {
                    embedded += largestInSrcset(set).map { [$0] } ?? []
                }
            }
            for pattern in srcPatterns {
                if let v = PixiesetClient.firstMatch(pattern, in: tag) { embedded.append(v) }
            }
        }
        embedded += PixiesetClient.allMatches(ogImagePattern, in: html)

        // A page on the internet can't send FaceOrb to this Mac or the local network (routers,
        // printers, this app's own server). A gallery that is itself on the local network can.
        let baseZone = networkZone(base.host)
        func clean(_ list: [String]) -> [URL] {
            var seen = Set<String>()
            return list.compactMap { raw -> URL? in
                let s = PixiesetClient.decodeEntities(raw.trimmingCharacters(in: .whitespaces))
                guard !s.hasPrefix("data:"), let url = URL(string: s, relativeTo: base)?.absoluteURL,
                      url.scheme == "https" || url.scheme == "http", networkZone(url.host) <= baseZone else { return nil }
                guard !["svg", "gif", "ico"].contains(url.pathExtension.lowercased()) else { return nil }
                return seen.insert(url.absoluteString).inserted ? url : nil
            }
        }
        let shown = clean(embedded), links = clean(linked)
        return links.isEmpty ? (shown, []) : (links, shown)
    }

    /// 0: the internet, 1: the local network, 2: this machine.
    static func networkZone(_ host: String?) -> Int {
        guard let h = host?.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]")), !h.isEmpty else { return 2 }
        if h == "localhost" || h.hasSuffix(".localhost") || h.hasPrefix("127.") || h == "::1" || h == "0.0.0.0" { return 2 }
        if h.hasSuffix(".local") || h.hasPrefix("10.") || h.hasPrefix("192.168.") || h.hasPrefix("169.254.")
            || h.hasPrefix("fc") || h.hasPrefix("fd") || h.hasPrefix("fe80:") || !h.contains(".") && !h.contains(":") { return 1 }
        let parts = h.split(separator: ".").compactMap { Int($0) }
        if parts.count == 4, parts[0] == 172, (16...31).contains(parts[1]) { return 1 }
        return 0
    }

    /// The widest candidate in a srcset ("a.jpg 400w, b.jpg 1600w"); the last one if none has a width.
    static func largestInSrcset(_ set: String) -> String? {
        let candidates = set.split(separator: ",").map { $0.split(separator: " ", omittingEmptySubsequences: true) }
            .filter { !$0.isEmpty }
        let best = candidates.max { a, b in width(a) < width(b) } ?? candidates.last
        return best.map { String($0[0]) }
    }

    private static func width(_ candidate: [Substring]) -> Double {
        guard candidate.count > 1 else { return 0 }
        return Double(candidate[1].dropLast()) ?? 0
    }

    static func pageTitle(_ html: String) -> String? {
        let raw = PixiesetClient.firstMatch(ogTitlePattern, in: html) ?? PixiesetClient.firstMatch(titlePattern, in: html)
        return raw.map(PixiesetClient.decodeEntities)
    }

    private func request(_ url: URL) -> URLRequest {
        var req = URLRequest(url: url)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        return req
    }

    /// Downloads to a temporary file, so a large .zip never sits in memory.
    private func fetch(_ url: URL) async throws -> (file: URL, response: URLResponse) {
        #if canImport(Darwin)
        let (tmp, resp) = try await session.download(for: request(url))
        // The system deletes its temporary file when this returns, so keep our own copy.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("faceorb-\(UUID().uuidString)")
        try FileManager.default.moveItem(at: tmp, to: file)
        #else
        let (data, resp) = try await session.data(for: request(url))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("faceorb-\(UUID().uuidString)")
        try data.write(to: file)
        #endif
        if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            try? FileManager.default.removeItem(at: file)
            throw ImportError.httpStatus(http.statusCode)
        }
        return (file, resp)
    }

    public func resolve(_ link: URL) async throws -> Album {
        let (file, resp) = try await fetch(Self.directDownloadURL(link))
        let finalURL = resp.url ?? link
        let source = Self.source(for: link)
        let fallbackTitle = finalURL.host ?? link.absoluteString
        let (size, head) = Self.sniff(file)

        if Self.isZip(head) {
            let name = resp.suggestedFilename.map { ($0 as NSString).deletingPathExtension }
            return Album(title: name ?? fallbackTitle, source: source, content: .zip(file), estimatedBytes: size * 2)
        }
        if Self.imageExtension(for: head) != nil {
            try? FileManager.default.removeItem(at: file)
            return Album(title: resp.suggestedFilename ?? fallbackTitle, source: source, content: .images([finalURL]), estimatedBytes: size)
        }

        // Anything this big isn't a web page (a video, say): don't read it into memory.
        guard size <= 20_000_000 else { try? FileManager.default.removeItem(at: file); throw ImportError.noPhotos }
        let html = String(decoding: (try? Data(contentsOf: file)) ?? Data(), as: UTF8.self)
        try? FileManager.default.removeItem(at: file)
        let title = Self.pageTitle(html) ?? fallbackTitle
        if PixiesetClient.parsePage(html).key != nil {
            return Album(title: title, source: source, content: .pixieset(html: html, finalURL: finalURL), estimatedBytes: 0)
        }
        let images = Self.imageURLs(inPage: html, base: finalURL)
        guard !images.primary.isEmpty else { throw ImportError.noPhotos }
        return Album(title: title, source: source, content: .images(images.primary, fallback: images.fallback),
                     estimatedBytes: Int64(images.primary.count) * 1_500_000)
    }

    /// Downloads the album's photos into `folder`, skipping ones already there, and returns them.
    public func download(_ album: Album, to folder: URL, concurrency: Int = 4,
                         progress: @Sendable @escaping (Int, Int) -> Void) async throws -> [Photo] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        switch album.content {
        case .pixieset:
            return []
        case .zip(let file):
            defer { try? FileManager.default.removeItem(at: file) }
            progress(0, 1)
            let unpacked = Self.unpackPhotos(zip: file, into: folder, idsRelativeTo: folder, source: album.source)
            progress(1, 1)
            if unpacked.photos.isEmpty, let error = unpacked.error { throw error }
            return unpacked.photos
        case .images(let urls, let fallback):
            do {
                return try await downloadImages(urls, album: album, to: folder, concurrency: concurrency, progress: progress)
            } catch ImportError.noPhotos where !fallback.isEmpty {
                return try await downloadImages(fallback, album: album, to: folder, concurrency: concurrency, progress: progress)
            }
        }
    }

    private func downloadImages(_ urls: [URL], album: Album, to folder: URL, concurrency: Int,
                                progress: @Sendable @escaping (Int, Int) -> Void) async throws -> [Photo] {
        // Photos already downloaded, by name without extension (the extension depends on the bytes).
        var existing: [String: String] = [:]
        for file in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] {
            let stem = (file as NSString).deletingPathExtension
            if existing[stem] == nil { existing[stem] = file }
        }
        let have = existing
        let minimum = urls.count > 1 ? minimumPhotoBytes : 0
        let source = album.source
        let result = try await PhotoDownloads.run(urls, concurrency: concurrency, progress: progress) { index, url -> Photo? in
            let key = Self.hash(url.absoluteString)
            let name = url.lastPathComponent.removingPercentEncoding.flatMap { $0.isEmpty || $0 == "/" ? nil : $0 } ?? "Photo \(index + 1)"
            let saved: URL
            if let file = have[key] {
                saved = folder.appendingPathComponent(file)
            } else {
                let downloaded = try await PhotoDownloads.save(minimumBytes: minimum, to: { folder.appendingPathComponent("\(key).\($0)") }) {
                    let (data, resp) = try await session.data(for: request(url))
                    // An error status won't get better by asking again.
                    if let http = resp as? HTTPURLResponse, !(200..<300).contains(http.statusCode) { return nil }
                    return data
                }
                guard let downloaded else { return nil }
                saved = downloaded
            }
            return Photo(id: "\(source)/\(key)", name: name, source: source, localPath: saved.path, remoteURL: url.absoluteString)
        }
        guard !result.isEmpty else { throw ImportError.noPhotos }
        return result.sorted { $0.index < $1.index }.map(\.value)
    }

    /// Unpacks a .zip of photos into `dest` and lists them, with ids made of `source` plus each
    /// file's path below `base`. ditto stops at entries it can't write (a stray __MACOSX file,
    /// say) after unpacking the rest, so what was unpacked is returned together with the error;
    /// the caller decides whether an empty result is a failure.
    static func unpackPhotos(zip file: URL, into dest: URL, idsRelativeTo base: URL, source: String) -> (photos: [Photo], error: Error?) {
        let unzipError: Error?
        do { try unzip(file, into: dest); unzipError = nil } catch { unzipError = error }
        let baseLength = base.standardizedFileURL.path.count
        let photos = FolderImporter.scan(dest)
            .filter { !$0.localPath.contains("/__MACOSX/") }
            .map { p in
                Photo(id: "\(source)\(p.localPath.dropFirst(baseLength))", name: p.name, source: source, localPath: p.localPath)
            }
        return (photos, unzipError)
    }

    static func unzip(_ file: URL, into folder: URL) throws {
        let p = Process()
        #if os(macOS)
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-x", "-k", file.path, folder.path]
        #else
        p.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        p.arguments = ["-o", "-q", file.path, "-d", folder.path]
        #endif
        try p.run()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { throw ImportError.unzipFailed }
    }
}

/// The download loop shared by link and Pixieset imports.
enum PhotoDownloads {
    /// Runs `work` on every item with at most `concurrency` running at once, reporting progress
    /// after each one. Returns what `work` produced with each item's position; nils are left out.
    static func run<Item: Sendable, Output: Sendable>(
        _ items: [Item], concurrency: Int, progress: @Sendable @escaping (Int, Int) -> Void,
        _ work: @Sendable @escaping (Int, Item) async throws -> Output?
    ) async throws -> [(index: Int, value: Output)] {
        var result: [(index: Int, value: Output)] = []
        try await withThrowingTaskGroup(of: (index: Int, value: Output)?.self) { group in
            var next = 0, done = 0
            func enqueue() {
                guard next < items.count else { return }
                let index = next, item = items[next]; next += 1
                group.addTask {
                    guard let value = try await work(index, item) else { return nil }
                    return (index, value)
                }
            }
            for _ in 0..<concurrency { enqueue() }
            while let item = try await group.next() {
                if let item { result.append(item) }
                done += 1
                progress(done, items.count)
                enqueue()
            }
        }
        return result
    }

    /// Downloads one photo and writes it in one step (never a half-written file) to `destination`,
    /// which is given the file type found in the bytes. `fetch` is tried up to three times when it
    /// throws, waiting longer each time; it returns nil to give up at once. The result is nil when
    /// there is no photo to keep: one broken image shouldn't stop the album, and an error page
    /// served with 200 isn't a photo (saved, it would never be retried).
    static func save(minimumBytes: Int = 0, to destination: @Sendable (String) -> URL,
                     fetch: @Sendable () async throws -> Data?) async throws -> URL? {
        var data: Data?
        for attempt in 0..<3 {
            do {
                guard let fetched = try await fetch() else { return nil }
                data = fetched
                break
            } catch {
                if attempt == 2 { return nil }
                try await Task.sleep(nanoseconds: UInt64(500_000_000 << attempt))
            }
        }
        guard let data, data.count >= minimumBytes, let ext = LinkImporter.imageExtension(for: data) else { return nil }
        let dest = destination(ext)
        try data.write(to: dest, options: .atomic)
        try await Task.sleep(nanoseconds: 100_000_000)   // be polite to the host
        return dest
    }
}
