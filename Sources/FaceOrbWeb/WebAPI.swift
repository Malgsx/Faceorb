import FaceOrbCore
import Foundation

/// What the web app needs from whoever owns the library: the menu bar app on a Mac,
/// or `HeadlessBackend` in tests and the simulator.
public protocol FaceOrbBackend: AnyObject, Sendable {
    func snapshot() async -> BackendSnapshot
    /// Returns a short message for the user, if any.
    func perform(_ action: BackendAction) async throws -> String?
    /// Encoded image (data, MIME type) for a photo, long side at most `maxPixel`.
    func image(photoID: String, maxPixel: Int) async -> (Data, String)?
    func enrollSelfie(_ imageData: Data) async throws -> Bool
    /// JPEG of one face: a square around its box (1.7 times the box's longer side, centred on it),
    /// at most `maxPixel` wide. Nil when the backend can't crop images; the web app then shows the
    /// whole photo and crops it in the browser.
    func faceImage(photoID: String, faceID: String, maxPixel: Int) async -> Data?
}

public extension FaceOrbBackend {
    func faceImage(photoID: String, faceID: String, maxPixel: Int) async -> Data? { nil }
}

public struct BackendSnapshot: Sendable {
    public var lib: Library
    public var busy: Bool
    public var activity: String
    public var fraction: Double?
    public var error: String?
    /// Nil while phone access is off.
    public var phone: PhoneAccess?
    public init(lib: Library, busy: Bool = false, activity: String = "Ready", fraction: Double? = nil, error: String? = nil,
                phone: PhoneAccess? = nil) {
        self.lib = lib; self.busy = busy; self.activity = activity; self.fraction = fraction; self.error = error; self.phone = phone
    }
}

/// How a phone on the same network reaches the web app.
public struct PhoneAccess: Sendable {
    /// The link (with key) to open on the phone; nil when the Mac isn't on a network.
    public var url: String?
    /// A QR code of `url` as PNG.
    public var qrPNG: Data?
    public init(url: String?, qrPNG: Data?) { self.url = url; self.qrPNG = qrPNG }
}

public enum BackendAction: Sendable {
    case decide(photoID: String, verdict: Verdict, faceID: String?)
    case undo(photoID: String)
    case decideMany(photoIDs: [String], verdict: Verdict)
    case undoMany(photoIDs: [String])
    case enroll(clusterID: String)
    case thresholds(auto: Float, review: Float)
    case autoForget(Bool)
    case forgetOthers, forgetMe, deleteAll, cancel
    /// Removes every album (photos, faces, decisions, copies) so new ones can be added.
    case clearPhotos(keepMe: Bool)
    case importLink(String)
    case importFolder(String)
    case export(ExportOptions, folder: String)
    case deleteLastExport
    /// Opens the web app to phones on the local network, or closes it again.
    case phoneAccess(Bool)
    /// One file from the browser (a photo, or a .zip of photos), added to the album for `batch`.
    case upload(Data, name: String, batch: String, title: String)
    /// The browser finished uploading `batch`: scan the new photos.
    case uploadDone(batch: String)
}

/// JSON API + static web app, protected for a loopback server:
/// - a random token (in the URL the menu bar opens, then a SameSite=Strict cookie),
/// - a Host check against DNS rebinding (with phone access on, this Mac's own network addresses also pass),
/// - a custom header on writes so other web pages can't post to it.
public final class WebAPI: @unchecked Sendable {
    public let backend: FaceOrbBackend
    public let token: String
    public var port: UInt16 = 0
    /// Extra Host values to accept (only for the headless demo behind a trusted proxy; the Mac app never sets it).
    public var extraAllowedHosts: Set<String> = []
    /// Accept requests addressed to this machine's network addresses (phone access).
    public var allowLAN = false
    /// Network addresses `allowLAN` accepts; replaceable in tests.
    var lanAddresses: () -> [String] = HTTPServer.lanAddresses {
        didSet { lock.withLock { lanCache = nil } }
    }

    /// The page with the key filled in; the key never changes while the app runs.
    private let page: Data
    private let lock = NSLock()
    // Guarded by `lock`:
    private var lanCache: (at: TimeInterval, addresses: [String])?
    private var diskCache: (at: TimeInterval, free: Int64?)?
    private var stateCache: (fingerprint: Int, etag: String, body: Data)?
    private var backendCropsFaces = false
    /// How long network addresses and free disk space are reused, so polls and image requests
    /// don't each walk the interfaces or ask the file system.
    static let shortCacheSeconds: TimeInterval = 5

    public init(backend: FaceOrbBackend, token: String) {
        self.backend = backend
        self.token = token
        self.page = Data(WebAppPage.html.replacingOccurrences(of: "{{TOKEN}}", with: token).utf8)
    }

    public static func makeToken() -> String {
        (0..<32).map { _ in String("abcdefghijkmnopqrstuvwxyz23456789".randomElement()!) }.joined()
    }

    public var launchURL: URL { URL(string: "http://127.0.0.1:\(port)/?t=\(token)")! }

    // MARK: Wire types

    struct PhotoDTO: Encodable {
        var id: String, name: String, bucket: String, score: Float
        var verdict: String?, bestFace: String?, bestBox: NormRect?
    }
    struct StateDTO: Encodable {
        var busy: Bool, activity: String, fraction: Double?, error: String?
        var enrolled: Bool, counts: [String: Int]
        var settings: MatchSettings
        var stats: [String: Int]
        /// Rounded down to 100 MB, so a poll doesn't change just because a few bytes were written.
        var freeDisk: Int64?
        /// Less free space than saving safely needs (`DiskCheck.safetyMargin`).
        var lowDisk: Bool
        /// `/face` returns cropped faces; when false the page crops whole photos itself.
        var faceCrops: Bool
        var phone: PhoneDTO?
        var photos: [PhotoDTO]
    }
    struct FaceDTO: Encodable { var id: String; var box: NormRect }
    struct PersonDTO: Encodable {
        var id: String, photoCount: Int, picked: Bool
        var photoID: String, box: NormRect
    }
    struct ActionResult: Encodable { var ok: Bool; var message: String? }
    struct PhoneDTO: Encodable { var url: String? }

    // MARK: Routing

    public func handle(_ req: HTTPServer.Request) async -> HTTPServer.Response {
        guard hostAllowed(req.headers["host"]) else { return .text("Forbidden host", status: 403) }

        // Home-screen icons and the offline service worker hold nothing private, and phones fetch them without the key.
        if req.method == "GET", let size = ["/icon-180.png": 180, "/icon-192.png": 192, "/icon-512.png": 512][req.path] {
            return HTTPServer.Response(headers: ["Content-Type": "image/png", "Cache-Control": "max-age=86400"], body: AppIcon.png(size: size))
        }
        if req.method == "GET" && req.path == "/sw.js" {
            return HTTPServer.Response(
                headers: ["Content-Type": "application/javascript; charset=utf-8", "Cache-Control": "no-cache", "Service-Worker-Allowed": "/"],
                body: Data(Self.serviceWorkerJS.utf8)
            )
        }

        let cookieToken = req.headers["cookie"]?.split(separator: ";")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .first { $0.hasPrefix("faceorb=") }?.dropFirst("faceorb=".count)
        let authorized = cookieToken.map(String.init) == token || req.query["t"] == token
        guard authorized else {
            return .text(Self.lockedPage, status: 403, type: "text/html; charset=utf-8")
        }

        if req.method == "GET" && req.path == "/" {
            // The manifest link carries the key, because browsers may fetch it without cookies.
            var r = HTTPServer.Response(headers: ["Content-Type": "text/html; charset=utf-8"], body: page)
            r.headers["Set-Cookie"] = "faceorb=\(token); Path=/; Max-Age=31536000; HttpOnly; SameSite=Strict"
            r.headers["Cache-Control"] = "no-store"
            r.headers["Content-Security-Policy"] = "default-src 'self'; img-src 'self' data: blob:; style-src 'self' 'unsafe-inline'; script-src 'self' 'unsafe-inline'; connect-src 'self'; frame-ancestors 'none'"
            if req.query["t"] != nil {   // drop the token from the address bar
                r = HTTPServer.Response(status: 302, headers: ["Location": "/", "Set-Cookie": r.headers["Set-Cookie"]!])
            }
            return r
        }

        if req.method == "POST" {
            guard req.headers["x-faceorb"] == "1" else { return .text("Missing header", status: 403) }
            return await post(req)
        }

        switch req.path {
        case "/manifest.webmanifest":
            // Installed apps start from start_url, which logs them in again with the key: home-screen
            // apps on iOS don't share Safari's cookies.
            let manifest: [String: Any] = [
                "name": "FaceOrb", "short_name": "FaceOrb", "id": "/", "scope": "/",
                "start_url": "/?t=\(token)", "display": "standalone",
                "background_color": "#141416", "theme_color": "#141416",
                "icons": [
                    ["src": "/icon-192.png", "sizes": "192x192", "type": "image/png", "purpose": "any"],
                    ["src": "/icon-512.png", "sizes": "512x512", "type": "image/png", "purpose": "any"],
                    ["src": "/icon-512.png", "sizes": "512x512", "type": "image/png", "purpose": "maskable"],
                ],
            ]
            let data = (try? JSONSerialization.data(withJSONObject: manifest, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
            return HTTPServer.Response(headers: ["Content-Type": "application/manifest+json", "Cache-Control": "no-store"], body: data)
        case "/qr.png":
            guard let png = await backend.snapshot().phone?.qrPNG else { return .text("Phone access is off", status: 404) }
            // The page asks for /qr.png?u=<link>, so a new link is a new URL.
            return HTTPServer.Response(headers: ["Content-Type": "image/png", "Cache-Control": "private, max-age=300"], body: png)
        case "/api/state": return await stateResponse(req)
        case "/api/photo":
            guard let id = req.query["id"] else { return .text("id?", status: 400) }
            let lib = await backend.snapshot().lib
            return .json(lib.faces.filter { $0.photoID == id }.map { FaceDTO(id: $0.id, box: $0.box) })
        case "/api/people":
            let lib = await backend.snapshot().lib
            let picked = Set(lib.references.filter(\.positive).compactMap(\.faceID))
            let faces = Dictionary(uniqueKeysWithValues: lib.faces.map { ($0.id, $0) })
            let people = PeopleClusterer.cluster(lib.faces).compactMap { c -> PersonDTO? in
                guard let f = faces[c.id] else { return nil }
                return PersonDTO(id: c.id, photoCount: c.photoCount, picked: c.faceIDs.contains(where: picked.contains),
                                 photoID: f.photoID, box: f.box)
            }
            return .json(people)
        case "/img":
            guard let id = req.query["id"] else { return .text("id?", status: 400) }
            let px = min(max(Int(req.query["px"] ?? "") ?? 400, 64), 2400)
            guard let (data, type) = await backend.image(photoID: id, maxPixel: px) else { return .text("not found", status: 404) }
            return Self.imageResponse(data, type: type, req)
        case "/face":
            guard let id = req.query["id"], let face = req.query["face"] else { return .text("id and face?", status: 400) }
            let px = min(max(Int(req.query["px"] ?? "") ?? 128, 32), 512)
            if let jpeg = await backend.faceImage(photoID: id, faceID: face, maxPixel: px) {
                return Self.imageResponse(jpeg, type: "image/jpeg", req)
            }
            // No cropping here (headless): the whole photo, small.
            guard let (data, type) = await backend.image(photoID: id, maxPixel: 600) else { return .text("not found", status: 404) }
            return Self.imageResponse(data, type: type, req)
        case "/export.csv":
            let lib = await backend.snapshot().lib
            return HTTPServer.Response(headers: ["Content-Type": "text/csv; charset=utf-8",
                                                 "Content-Disposition": "attachment; filename=\"my-photos.csv\""],
                                       body: Data(Exporter.csv(lib).utf8))
        default:
            return .text("Not found", status: 404)
        }
    }

    private func hostAllowed(_ host: String?) -> Bool {
        guard let host else { return false }
        if host == "127.0.0.1:\(port)" || host == "localhost:\(port)" || extraAllowedHosts.contains(host) { return true }
        return allowLAN && cachedLANAddresses().contains { host == "\($0):\(port)" }
    }

    private func cachedLANAddresses() -> [String] {
        let now = ProcessInfo.processInfo.systemUptime
        if let c = lock.withLock({ lanCache }), now - c.at < Self.shortCacheSeconds { return c.addresses }
        let addresses = lanAddresses()
        lock.withLock { lanCache = (now, addresses) }
        return addresses
    }

    private func freeDisk() -> Int64? {
        let now = ProcessInfo.processInfo.systemUptime
        if let c = lock.withLock({ diskCache }), now - c.at < Self.shortCacheSeconds { return c.free }
        let free = DiskCheck.freeBytes(at: URL(fileURLWithPath: NSHomeDirectory()))
        lock.withLock { diskCache = (now, free) }
        return free
    }

    // MARK: Caching

    /// An image the browser may keep for an hour and then revalidate by ETag.
    private static func imageResponse(_ data: Data, type: String, _ req: HTTPServer.Request) -> HTTPServer.Response {
        let etag = "\"\(String(contentHash(data), radix: 16))\""
        let headers = ["Content-Type": type, "Cache-Control": "private, max-age=3600", "ETag": etag]
        if matches(req.headers["if-none-match"], etag: etag) { return HTTPServer.Response(status: 304, headers: headers) }
        return HTTPServer.Response(headers: headers, body: data)
    }

    /// `If-None-Match` may list several tags, weak (`W/`) ones included, or be `*`.
    static func matches(_ ifNoneMatch: String?, etag: String) -> Bool {
        guard let ifNoneMatch else { return false }
        return ifNoneMatch.split(separator: ",").contains {
            let tag = $0.trimmingCharacters(in: .whitespaces)
            return tag == "*" || tag == etag || tag == "W/" + etag
        }
    }

    /// FNV-1a over 8-byte words: quick, and the same after a restart, so browser caches stay valid.
    static func contentHash(_ data: Data) -> UInt64 {
        data.withUnsafeBytes { raw in
            var h: UInt64 = 0xcbf29ce484222325 ^ UInt64(raw.count)
            let prime: UInt64 = 0x100000001b3
            var i = 0
            while i + 8 <= raw.count {
                h = (h ^ raw.loadUnaligned(fromByteOffset: i, as: UInt64.self)) &* prime
                i += 8
            }
            while i < raw.count {
                h = (h ^ UInt64(raw[i])) &* prime
                i += 1
            }
            return h
        }
    }

    // MARK: State

    /// The page polls this every few seconds. Matching and encoding every photo is the expensive
    /// part, so the response is kept until something the page shows changes, and a poll that
    /// already has it gets a 304.
    private func stateResponse(_ req: HTTPServer.Request) async -> HTTPServer.Response {
        let snap = await backend.snapshot()
        let free = freeDisk()
        let crops = await cropsFaces(snap.lib)
        let fingerprint = Self.fingerprint(snap, free: free, crops: crops)
        var cached = lock.withLock { stateCache }
        if cached?.fingerprint != fingerprint {
            let body = (try? JSONEncoder().encode(Self.state(snap, free: free, crops: crops))) ?? Data("{}".utf8)
            // The tag covers the content too, so even a fingerprint collision can't make a browser keep old state.
            let etag = "\"\(String(UInt(bitPattern: fingerprint), radix: 16))-\(String(Self.contentHash(body), radix: 16))\""
            cached = (fingerprint, etag, body)
            lock.withLock { stateCache = cached }
        }
        guard let cached else { return .text("error", status: 500) }
        let headers = ["Content-Type": "application/json", "Cache-Control": "no-cache", "ETag": cached.etag]
        if Self.matches(req.headers["if-none-match"], etag: cached.etag) { return HTTPServer.Response(status: 304, headers: headers) }
        return HTTPServer.Response(headers: headers, body: cached.body)
    }

    /// Whether the backend can crop faces, learned by asking for one. Once it has, it always can.
    private func cropsFaces(_ lib: Library) async -> Bool {
        if lock.withLock({ backendCropsFaces }) { return true }
        guard let face = lib.faces.first,
              await backend.faceImage(photoID: face.photoID, faceID: face.id, maxPixel: 32) != nil else { return false }
        lock.withLock { backendCropsFaces = true }
        return true
    }

    private static let diskStep: Int64 = 100_000_000

    /// Hashes everything `state` reads, so any change to a photo, face, reference, decision, cutoff,
    /// setting, activity, phone link or disk warning gives a different value. Signatures are hashed
    /// whole (never stored or sent): a rescan that changed one changes the scores.
    static func fingerprint(_ snap: BackendSnapshot, free: Int64?, crops: Bool) -> Int {
        var h = Hasher()
        h.combine(snap.busy); h.combine(snap.activity); h.combine(snap.fraction); h.combine(snap.error)
        h.combine(snap.phone != nil); h.combine(snap.phone?.url)
        h.combine(free.map { $0 / diskStep }); h.combine(free.map { $0 < DiskCheck.safetyMargin }); h.combine(crops)
        let lib = snap.lib
        h.combine(lib.settings)
        h.combine(lib.verdicts)
        h.combine(lib.photos.count)
        for p in lib.photos { h.combine(p.id); h.combine(p.name); h.combine(p.analyzed) }
        func combine(_ signature: [Float]) {
            h.combine(signature.count)
            signature.withUnsafeBytes { h.combine(bytes: $0) }
        }
        h.combine(lib.faces.count)
        for f in lib.faces {
            h.combine(f.id); h.combine(f.photoID); h.combine(f.box)
            if let s = f.signature { combine(s) } else { h.combine(-1) }
        }
        h.combine(lib.references.count)
        for r in lib.references {
            h.combine(r.positive); h.combine(r.origin); h.combine(r.faceID)
            combine(r.signature)
        }
        return h.finalize()
    }

    private static func state(_ snap: BackendSnapshot, free: Int64?, crops: Bool) -> StateDTO {
        let lib = snap.lib
        let matches = Matcher.match(lib)
        var counts: [String: Int] = [:]
        let boxes = Dictionary(lib.faces.map { ($0.id, $0.box) }, uniquingKeysWith: { first, _ in first })
        let photos: [PhotoDTO] = lib.photos.compactMap { p in
            guard let m = matches[p.id] else { return nil }
            counts[m.bucket.rawValue, default: 0] += 1
            return PhotoDTO(id: p.id, name: p.name, bucket: m.bucket.rawValue, score: m.score,
                            verdict: lib.verdicts[p.id]?.rawValue, bestFace: m.bestFaceID,
                            bestBox: m.bestFaceID.flatMap { boxes[$0] })
        }
        .sorted { $0.score > $1.score }
        let stats = [
            "photos": lib.photos.count,
            "faces": lib.faces.count,
            "signatures": lib.faces.filter { $0.signature != nil }.count,
            "references": lib.references.filter(\.positive).count,
            "pending": lib.photos.filter { !$0.analyzed }.count,
        ]
        return StateDTO(busy: snap.busy, activity: snap.activity, fraction: snap.fraction, error: snap.error,
                        enrolled: lib.references.contains(where: \.positive), counts: counts, settings: lib.settings,
                        stats: stats, freeDisk: free.map { $0 / diskStep * diskStep },
                        lowDisk: free.map { $0 < DiskCheck.safetyMargin } ?? false, faceCrops: crops,
                        phone: snap.phone.map { PhoneDTO(url: $0.url) }, photos: photos)
    }

    private func post(_ req: HTTPServer.Request) async -> HTTPServer.Response {
        if req.path == "/api/upload" {
            guard let batch = req.query["batch"], Uploads.isValidBatch(batch), let name = req.query["name"], !name.isEmpty,
                  !req.body.isEmpty else { return .text("bad request", status: 400) }
            let title = req.query["title"].flatMap { $0.isEmpty ? nil : String($0.prefix(120)) } ?? "Uploaded photos"
            do {
                return .json(ActionResult(ok: true, message: try await backend.perform(.upload(req.body, name: name, batch: batch, title: title))))
            } catch {
                return .json(ActionResult(ok: false, message: error.localizedDescription), status: 400)
            }
        }
        if req.path == "/api/selfie" {
            do {
                let ok = try await backend.enrollSelfie(req.body)
                return .json(ActionResult(ok: ok, message: ok ? "Learned your face from that photo." : "No clear face in that photo."))
            } catch {
                return .json(ActionResult(ok: false, message: error.localizedDescription), status: 400)
            }
        }
        let body = (try? JSONSerialization.jsonObject(with: req.body)) as? [String: Any] ?? [:]
        func str(_ k: String) -> String? { body[k] as? String }
        func num(_ k: String) -> Float? { (body[k] as? NSNumber)?.floatValue }
        func ids(_ k: String) -> [String]? {
            guard let list = body[k] as? [String], !list.isEmpty, list.count <= 10_000 else { return nil }
            return list
        }

        let action: BackendAction
        switch req.path {
        case "/api/decide":
            guard let id = str("photoID"), let v = str("verdict").flatMap(Verdict.init(rawValue:)) else { return .text("bad request", status: 400) }
            action = .decide(photoID: id, verdict: v, faceID: str("faceID"))
        case "/api/undo":
            guard let id = str("photoID") else { return .text("bad request", status: 400) }
            action = .undo(photoID: id)
        case "/api/decide-many":
            guard let list = ids("photoIDs"), let v = str("verdict").flatMap(Verdict.init(rawValue:)) else { return .text("bad request", status: 400) }
            action = .decideMany(photoIDs: list, verdict: v)
        case "/api/undo-many":
            guard let list = ids("photoIDs") else { return .text("bad request", status: 400) }
            action = .undoMany(photoIDs: list)
        case "/api/enroll":
            guard let id = str("clusterID") else { return .text("bad request", status: 400) }
            action = .enroll(clusterID: id)
        case "/api/thresholds":
            guard let a = num("auto"), let r = num("review") else { return .text("bad request", status: 400) }
            action = .thresholds(auto: a, review: r)
        case "/api/autoforget": action = .autoForget(body["on"] as? Bool ?? false)
        case "/api/forget-others": action = .forgetOthers
        case "/api/forget-me": action = .forgetMe
        case "/api/delete-all":
            guard body["confirm"] as? Bool == true else { return .text("confirm required", status: 400) }
            action = .deleteAll
        case "/api/clear-photos":
            guard body["confirm"] as? Bool == true else { return .text("confirm required", status: 400) }
            action = .clearPhotos(keepMe: body["keepMe"] as? Bool ?? true)
        case "/api/cancel": action = .cancel
        case "/api/export":
            guard let folder = str("folder"), !folder.isEmpty else { return .text("bad request", status: 400) }
            let opts = (body["options"]).flatMap { try? JSONSerialization.data(withJSONObject: $0) }
                .flatMap { try? JSONDecoder().decode(ExportOptions.self, from: $0) } ?? ExportOptions()
            action = .export(opts, folder: folder)
        case "/api/delete-last-export": action = .deleteLastExport
        case "/api/phone-access": action = .phoneAccess(body["on"] as? Bool ?? false)
        case "/api/upload-done":
            guard let batch = str("batch"), Uploads.isValidBatch(batch) else { return .text("bad request", status: 400) }
            action = .uploadDone(batch: batch)
        case "/api/import":
            guard let link = str("link") else { return .text("bad request", status: 400) }
            action = .importLink(link)
        case "/api/import-folder":
            guard let path = str("path") else { return .text("bad request", status: 400) }
            action = .importFolder(path)
        default: return .text("Not found", status: 404)
        }
        do {
            return .json(ActionResult(ok: true, message: try await backend.perform(action)))
        } catch {
            return .json(ActionResult(ok: false, message: error.localizedDescription), status: 400)
        }
    }

    /// Styles for the two standalone pages (offline and locked): one Liquid Glass card on the same
    /// colour wash and monospace type as the app. One line, no single quotes or backslashes, because
    /// the offline page embeds it in a JavaScript string.
    static let cardCSS = #":root{color-scheme:light dark;--bg:#eef0f5;--ink:#1d1d1f;--muted:#636369;--glass:rgba(255,255,255,.6);--field:rgba(255,255,255,.55);--line:rgba(60,60,90,.14);--accent:#3a5bd9;--glow:rgba(58,91,217,.3);--spec:inset 0 1px 0 rgba(255,255,255,.55),inset 0 -1px 0 rgba(0,0,0,.05);--float:0 12px 36px rgba(20,24,60,.16),0 2px 6px rgba(20,24,60,.08);--m1:rgba(58,91,217,.2);--m2:rgba(175,82,222,.13)}"#
        + #"@media (prefers-color-scheme:dark){:root{--bg:#0d0e12;--ink:#f2f2f5;--muted:#a0a0aa;--glass:rgba(30,31,38,.58);--field:rgba(255,255,255,.07);--line:rgba(255,255,255,.12);--accent:#7d97ff;--glow:rgba(125,151,255,.38);--spec:inset 0 1px 0 rgba(255,255,255,.16),inset 0 -1px 0 rgba(0,0,0,.3);--float:0 14px 44px rgba(0,0,0,.55),0 2px 8px rgba(0,0,0,.35);--m1:rgba(125,151,255,.22);--m2:rgba(191,90,242,.16)}}"#
        + #"*{box-sizing:border-box}html{background:var(--bg)}"#
        + #"body{margin:0;min-height:100vh;min-height:100dvh;display:grid;place-items:center;padding:max(24px,env(safe-area-inset-top)) max(20px,env(safe-area-inset-right)) max(24px,env(safe-area-inset-bottom)) max(20px,env(safe-area-inset-left));color:var(--ink);font:13.5px/1.5 "JetBrains Mono","SF Mono",ui-monospace,SFMono-Regular,Menlo,Monaco,Consolas,monospace;-webkit-font-smoothing:antialiased;background:radial-gradient(60% 50% at 12% 0%,var(--m1),transparent 70%),radial-gradient(55% 45% at 92% 100%,var(--m2),transparent 70%)}"#
        + #".card{width:100%;max-width:28rem;padding:22px;border-radius:24px;background:var(--glass);border:1px solid var(--line);box-shadow:var(--spec),var(--float);-webkit-backdrop-filter:blur(24px) saturate(185%);backdrop-filter:blur(24px) saturate(185%)}.card.c{max-width:23rem;text-align:center}"#
        + #"h2{margin:0 0 8px;font-size:17px;letter-spacing:-0.015em}p{margin:0 0 16px;color:var(--muted)}p b{color:var(--ink)}form{display:flex;gap:8px;margin:0}"#
        + #"input{flex:1;min-width:0;padding:9px 14px;font:inherit;font-size:16px;color:inherit;border:1px solid var(--line);border-radius:999px;background:var(--field);box-shadow:var(--spec)}"#
        + #"button{padding:9px 18px;font:inherit;font-weight:600;border:0;border-radius:999px;background:var(--accent);color:#fff;cursor:pointer;box-shadow:inset 0 1px 0 rgba(255,255,255,.35),0 4px 14px var(--glow);transition:transform .15s ease}button:active{transform:scale(.97)}"#
        + #"@media (prefers-reduced-transparency:reduce){:root{--glass:#fff;--field:#f1f2f6}body{background:none}.card{-webkit-backdrop-filter:none;backdrop-filter:none}}"#
        + #"@media (prefers-reduced-transparency:reduce) and (prefers-color-scheme:dark){:root{--glass:#1d1d22;--field:#2a2a31}}"#

    static let serviceWorkerJS = #"""
    self.addEventListener("install", () => self.skipWaiting());
    self.addEventListener("activate", e => e.waitUntil(self.clients.claim()));
    self.addEventListener("fetch", e => {
      if (e.request.mode !== "navigate") return;
      e.respondWith(fetch(e.request).catch(() => new Response(
        '<!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover"><title>FaceOrb</title>' +
        '<style>\#(cardCSS)</style>' +
        '<body><div class="card c"><h2>FaceOrb isn’t reachable</h2>' +
        '<p>Make sure your Mac is awake, on the same Wi-Fi, and Phone access is turned on in FaceOrb.</p>' +
        '<button onclick="location.reload()">Retry</button></div></body>',
        { status: 503, headers: { "Content-Type": "text/html; charset=utf-8" } }
      )));
    });
    """#

    static let lockedPage = #"""
    <!doctype html><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover"><title>FaceOrb</title>
    <style>\#(cardCSS)</style>
    <body><div class="card">
    <h2>FaceOrb is locked</h2>
    <p>On your Mac, open the web app from the FaceOrb menu bar item (<b>Browser</b>). On a phone, scan the QR code under <b>Phone</b> in the menu bar dropdown. Those links carry a key that keeps other apps, devices and websites out.</p>
    <form id="u">
      <input id="k" type="text" placeholder="Paste FaceOrb link or key" autocomplete="off">
      <button>Unlock</button>
    </form>
    </div>
    <script>
    (function(){
      try {
        var saved = localStorage.getItem("faceorb_token");
        if (saved && !location.search.includes("t=")) {
          location.replace("/?t=" + encodeURIComponent(saved));
          return;
        }
      } catch (e) {}
      document.getElementById("u").onsubmit = function(e) {
        e.preventDefault();
        var v = document.getElementById("k").value.trim();
        var m = v.match(/[?&]t=([^&#]+)/);
        var key = m ? decodeURIComponent(m[1]) : v;
        if (!key) return;
        try { localStorage.setItem("faceorb_token", key); } catch (e) {}
        location.replace("/?t=" + encodeURIComponent(key));
      };
    })();
    </script>
    """#
}

/// Library owner without macOS frameworks: serves an existing library and its photo files.
/// Used by `faceorb-sim serve` and tests. It can't analyse new photos (that needs Apple Vision).
public actor HeadlessBackend: FaceOrbBackend {
    private var lib: Library
    private let store: LibraryStore?

    public init(lib: Library, store: LibraryStore? = nil) {
        self.lib = lib
        self.store = store
    }

    public func snapshot() -> BackendSnapshot { BackendSnapshot(lib: lib) }

    public func perform(_ action: BackendAction) throws -> String? {
        var message: String?
        switch action {
        case .decide(let id, let v, let face): Matcher.decide(&lib, photoID: id, verdict: v, faceID: face)
        case .undo(let id): Matcher.undo(&lib, photoID: id)
        case .decideMany(let ids, let v): Matcher.decide(&lib, photoIDs: ids, verdict: v)
        case .undoMany(let ids): Matcher.undo(&lib, photoIDs: ids)
        case .enroll(let clusterID):
            guard let c = PeopleClusterer.cluster(lib.faces).first(where: { $0.id == clusterID }) else { return "That person is gone; rescan." }
            lib.references.removeAll { $0.origin == .picked }
            lib.references += PeopleClusterer.references(from: c, faces: lib.faces)
            message = "Matching against the person you picked."
        case .thresholds(let a, let r):
            lib.settings.setThresholds(auto: a, review: r)
        case .autoForget(let on): lib.settings.forgetBystandersAutomatically = on
        case .forgetOthers: message = "Deleted \(Privacy.forgetBystanders(&lib)) face signatures of other people."
        case .forgetMe: Privacy.forgetMe(&lib); message = "Deleted your face references and decisions."
        case .deleteAll:
            lib = Library()
            try store?.deleteEverything()
            message = "All FaceOrb data deleted."
            return message
        case .clearPhotos(let keepMe):
            let removed = Privacy.removeAlbums(&lib, keepMe: keepMe)
            try store?.deleteAlbumCopies()
            message = "Removed \(removed) photos."
        case .cancel: break
        case .upload(let data, let name, let batch, let title):
            // Kept so the photos show up; finding faces in them needs the Mac app.
            guard let store else { throw NSError(domain: "FaceOrb", code: 1, userInfo: [NSLocalizedDescriptionKey: "Uploading needs a library folder."]) }
            let source = Uploads.source(batch: batch)
            let photos = try Uploads.save(data: data, name: name, source: source, into: store.albumFolder(for: source))
            let known = Set(lib.photos.map(\.id))
            lib.photos += photos.filter { !known.contains($0.id) }
            lib.albums[source] = title
        case .uploadDone: message = "Uploaded. Finding faces needs the Mac app."
        case .importLink, .importFolder, .export, .deleteLastExport, .phoneAccess:
            throw NSError(domain: "FaceOrb", code: 1, userInfo: [NSLocalizedDescriptionKey: "Importing and saving photos need the Mac app."])
        }
        try store?.save(lib)
        return message
    }

    public func image(photoID: String, maxPixel: Int) -> (Data, String)? {
        guard let p = lib.photos.first(where: { $0.id == photoID }),
              let data = FileManager.default.contents(atPath: p.localPath) else { return nil }
        let ext = (p.localPath as NSString).pathExtension.lowercased()
        return (data, ext == "png" ? "image/png" : ext == "webp" ? "image/webp" : "image/jpeg")
    }

    public func enrollSelfie(_ imageData: Data) throws -> Bool {
        throw NSError(domain: "FaceOrb", code: 1, userInfo: [NSLocalizedDescriptionKey: "Selfies need the Mac app (face detection uses Apple Vision)."])
    }
}
