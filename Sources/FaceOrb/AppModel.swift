import AppKit
import FaceOrbCore
import FaceOrbKit
import FaceOrbWeb
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    enum Activity: Equatable {
        case idle
        case importing(done: Int, total: Int)
        case analyzing(done: Int, total: Int)
        case enrolling
        case readingFolder   // also copying picked or dropped files
        case exporting(done: Int, total: Int)

        var isBusy: Bool { self != .idle }
        var label: String {
            switch self {
            case .idle: "Ready"
            case .importing(let d, let t): "Downloading album… \(d)/\(t)"
            case .analyzing(let d, let t): "Finding faces… \(d)/\(t)"
            case .enrolling: "Learning your face…"
            case .readingFolder: "Adding photos…"
            case .exporting(let d, let t): "Saving photos… \(d)/\(t)"
            }
        }
        var fraction: Double? {
            switch self {
            case .importing(let d, let t), .analyzing(let d, let t), .exporting(let d, let t): t > 0 ? Double(d) / Double(t) : nil
            default: nil
            }
        }
    }

    @Published private(set) var lib = Library()
    @Published private(set) var matches: [String: PhotoMatch] = [:]
    /// False until the saved library has been read (in the background, right after launch).
    @Published private(set) var loaded = false
    /// The faces grouped into people, for "Pick yourself". Regrouped in the background when faces change.
    @Published private(set) var people: [PeopleClusterer.Cluster] = []
    /// Album folders and save folders that weren't there when last looked (see `refreshFolderChecks`).
    @Published private(set) var missingFolders: Set<String> = []
    @Published private(set) var activity: Activity = .idle {
        didSet { if activity == .idle && scanWhenIdle { scanWhenIdle = false; resumePendingScan() } }
    }
    /// Photos arrived (uploads from a phone) while FaceOrb was busy with something other than scanning.
    private var scanWhenIdle = false
    @Published var lastError: String?
    @Published var notice: String?
    @Published var section: ReviewSection = .bucket(.review)
    /// Last photo decided from the menu bar dropdown, for its Undo button.
    @Published var lastDecided: String?
    @Published private(set) var webURL: URL?

    let store: LibraryStore
    private let saver: LibrarySaver
    private var embedder: FaceEmbedder?
    private var embedderLoad: Task<FaceEmbedder, Error>?
    private var work: Task<Void, Never>?
    /// Deleting album copies or all data, in the background. Imports wait for it.
    private var cleanup: Task<Void, Never>?
    private var peopleTask: Task<Void, Never>?
    private var folderCheck: Task<Void, Never>?
    private var webServer: HTTPServer?
    private var webAPI: WebAPI?
    private var backend: AppBackend?
    private var phoneCache: (at: TimeInterval, access: PhoneAccess)?

    // Derived from `lib` and `matches` by `rematch()`, so views look things up instead of searching.
    private var sortedPhotos: [Bucket: [(Photo, PhotoMatch)]] = [:]
    private var photosByID: [String: Photo] = [:]
    private var facesByID: [String: Face] = [:]
    private var facesByPhoto: [String: [Face]] = [:]
    private(set) var isEnrolled = false
    private(set) var pendingAnalysis = 0
    private(set) var signatureCount = 0
    private(set) var albumRows: [AlbumRow] = []
    /// Goes up whenever the library or its matches change.
    private(set) var revision = 0

    static let webPort: UInt16 = 47615
    @AppStorage("webAppEnabled") var webAppEnabled = true {
        didSet { objectWillChange.send(); webAppEnabled ? startWebApp() : stopWebApp() }
    }
    /// Also serves the web app on the local network, so phones can open it and add it to their home screen.
    @AppStorage("phoneAccessEnabled") var phoneAccessEnabled = false {
        didSet {
            objectWillChange.send()
            if phoneAccessEnabled && !webAppEnabled { webAppEnabled = true; return }   // starts it, already open to phones
            if webServer != nil { stopWebApp(); startWebApp() }
        }
    }

    /// Cheap, so the menu bar icon shows straight away; `start()` reads the library.
    init(store: LibraryStore = LibraryStore()) {
        self.store = store
        self.saver = LibrarySaver(store: store)
        saver.onError = { [weak self] error in
            Task { @MainActor in self?.lastError = "Couldn't save: \(error.localizedDescription)" }
        }
    }

    /// Reads the library in the background, then starts the web app and any unfinished scan.
    func start() {
        guard !loaded else { return }
        let store = store
        Task {
            lib = await Task.detached(priority: .userInitiated) { store.load() }.value
            loaded = true
            rematch(photosChanged: true, facesChanged: true)
            refreshFolderChecks()
            if webAppEnabled { startWebApp() }
            warnIfDiskFull()
            resumePendingScan()
        }
    }

    /// Writes any unsaved change now. Called when FaceOrb quits.
    func flushSave() { saver.flush() }

    /// A nearly full disk makes macOS fail in confusing ways (Finder error -36, apps' databases
    /// reporting "disk I/O error", files that won't delete), so say so plainly.
    func warnIfDiskFull() {
        Task {
            let free = await Task.detached { DiskCheck.freeBytes(at: URL(fileURLWithPath: NSHomeDirectory())) }.value
            if let free, free < DiskCheck.safetyMargin {
                lastError = "Your Mac is almost out of space (\(DiskCheck.describe(free)) free). Files may fail to save or delete "
                    + "until you free some (System Settings > General > Storage)."
            }
        }
    }

    static let busyMessage = "FaceOrb is busy. Try again when it finishes."

    /// True when a new task can start. Otherwise says why not in `lastError` and returns false.
    func guardIdle() -> Bool {
        guard loaded, !activity.isBusy else {
            lastError = loaded ? Self.busyMessage : "FaceOrb is still opening your library. Try again in a moment."
            return false
        }
        return true
    }

    static func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    // MARK: Web app

    /// Serves the browser version on 127.0.0.1, and on the local network too while phone access is on.
    /// The key lives in the data folder (0600), so a bookmarked link keeps working until "Delete all data".
    func startWebApp() {
        guard loaded, webServer == nil else { return }
        let backend = AppBackend(model: self)
        let api = WebAPI(backend: backend, token: webToken())
        api.allowLAN = phoneAccessEnabled
        let server = HTTPServer { await api.handle($0) }
        do {
            api.port = try server.start(preferredPort: Self.webPort, lan: phoneAccessEnabled)
            webServer = server
            webAPI = api
            self.backend = backend
            webURL = api.launchURL
        } catch {
            lastError = "Couldn't start the web app: \(error.localizedDescription)"
        }
    }

    func stopWebApp() {
        webServer?.stop()
        webServer = nil
        webAPI = nil
        backend = nil
        phoneCache = nil
        webURL = nil
    }

    /// The link and QR code a phone uses, while phone access is on. Follows the Mac to other
    /// networks; the addresses are looked up at most every few seconds, not on every web app poll.
    func phoneLink() -> PhoneAccess? {
        guard phoneAccessEnabled, let api = webAPI else { return nil }
        let now = ProcessInfo.processInfo.systemUptime
        if let cached = phoneCache, now - cached.at < 5 { return cached.access }
        let url = HTTPServer.lanAddresses().first.map { "http://\($0):\(api.port)/?t=\(api.token)" }
        let access: PhoneAccess
        if let cached = phoneCache, cached.access.url == url {
            access = cached.access
        } else {
            access = PhoneAccess(url: url, qrPNG: url.flatMap { Images.qrPNG($0) })
        }
        phoneCache = (now, access)
        return access
    }

    func openWebApp() {
        if webURL == nil { startWebApp() }
        if let webURL { NSWorkspace.shared.open(webURL) }
    }

    private func webToken() -> String {
        let url = store.root.appendingPathComponent("web-token")
        if let t = try? String(contentsOf: url, encoding: .utf8), t.count >= 32 { return t }
        let t = WebAPI.makeToken()
        try? FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try? t.write(to: url, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        return t
    }

    // MARK: Derived state

    var faceCount: Int { lib.faces.count }

    func count(_ bucket: Bucket) -> Int { sortedPhotos[bucket]?.count ?? 0 }

    /// The photos in a pile, best match first.
    func photos(in bucket: Bucket) -> [(Photo, PhotoMatch)] { sortedPhotos[bucket] ?? [] }

    func faces(in photoID: String) -> [Face] { facesByPhoto[photoID] ?? [] }
    func face(_ id: String) -> Face? { facesByID[id] }
    func photo(_ id: String) -> Photo? { photosByID[id] }

    /// Where the face that made a photo a candidate is, for its close-up.
    func bestFaceBox(_ match: PhotoMatch) -> NormRect? { match.bestFaceID.flatMap { facesByID[$0]?.box } }

    // MARK: Mutations

    /// Changes the library, updates everything derived from it, and saves soon (in the background).
    private func commit(_ change: (inout Library) -> Void) {
        guard loaded else { return }   // nothing to change yet, and saving now would overwrite the library on disk
        let before = lib
        change(&lib)
        // Untouched arrays still share their storage with `before`, which compares in no time.
        rematch(photosChanged: lib.photos != before.photos, facesChanged: lib.faces != before.faces)
        if lib.albums != before.albums || lib.exports != before.exports { refreshFolderChecks() }
        saver.save(lib)
    }

    private func rematch(photosChanged: Bool = false, facesChanged: Bool = false) {
        let matches = Matcher.match(lib)
        var sorted: [Bucket: [(Photo, PhotoMatch)]] = [:]
        var perSource: [String: Int] = [:]
        for photo in lib.photos {
            perSource[photo.source, default: 0] += 1
            if let match = matches[photo.id] { sorted[match.bucket, default: []].append((photo, match)) }
        }
        for bucket in Bucket.allCases { sorted[bucket]?.sort { $0.1.score > $1.1.score } }
        sortedPhotos = sorted
        isEnrolled = lib.references.contains(where: \.positive)
        if photosChanged {
            photosByID = Dictionary(lib.photos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            pendingAnalysis = lib.photos.reduce(0) { $1.analyzed ? $0 : $0 + 1 }
        }
        if facesChanged {
            facesByID = Dictionary(lib.faces.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            facesByPhoto = Dictionary(grouping: lib.faces, by: \.photoID)
            signatureCount = lib.faces.reduce(0) { $1.signature == nil ? $0 : $0 + 1 }
            regroupPeople()
        }
        albumRows = makeAlbumRows(photoCounts: perSource)
        revision += 1
        self.matches = matches
    }

    /// Groups the faces into people off the main thread; only the newest result is kept.
    private func regroupPeople() {
        let faces = lib.faces
        peopleTask?.cancel()
        guard !faces.isEmpty else { people = []; return }
        peopleTask = Task {
            let clusters = await Task.detached(priority: .userInitiated) { PeopleClusterer.cluster(faces) }.value
            if !Task.isCancelled { people = clusters }
        }
    }

    /// Loads the face model on a background thread the first time it's needed (it takes a moment).
    private func loadEmbedder() async throws -> FaceEmbedder {
        if let embedder { return embedder }
        let load = embedderLoad ?? Task.detached(priority: .userInitiated) { try FaceEmbedder() }
        embedderLoad = load
        defer { embedderLoad = nil }
        let e = try await load.value
        embedder = e
        return e
    }

    func cancel() {
        scanWhenIdle = false
        work?.cancel()
        work = nil
        activity = .idle
    }

    /// Imports from a link: a Pixieset gallery, a web page with photos, an image, or a .zip.
    func importLink(_ link: String) {
        guard guardIdle() else { return }
        guard let url = URL(string: link.trimmingCharacters(in: .whitespacesAndNewlines)), url.scheme?.hasPrefix("http") == true else {
            lastError = "Paste a full link, starting with https://"
            return
        }
        lastError = nil
        work = Task {
            await cleanup?.value
            do {
                let progress: @Sendable (Int, Int) -> Void = { done, total in
                    Task { @MainActor in
                        if case .importing = self.activity { self.activity = .importing(done: done, total: total) }
                    }
                }
                let links = LinkImporter()
                let album = try await links.resolve(url)
                let photos: [Photo], source: String, title: String
                if case .pixieset(let html, let finalURL) = album.content {
                    let client = PixiesetClient()
                    // LinkImporter already fetched the page; don't ask Pixieset for it again.
                    let gallery = try await client.resolve(html: html, finalURL: finalURL)
                    // ~400 KB per web-size photo; refuse rather than fill the disk.
                    try DiskCheck.preflight(folder: store.albumFolder(for: gallery.source), needed: Int64(gallery.photos.count) * 450_000)
                    activity = .importing(done: 0, total: gallery.photos.count)
                    photos = try await client.download(gallery, to: store.albumFolder(for: gallery.source), progress: progress)
                    (source, title) = (gallery.source, gallery.title)
                } else {
                    do {
                        try DiskCheck.preflight(folder: store.albumFolder(for: album.source), needed: album.estimatedBytes)
                    } catch {
                        // download() would have deleted the downloaded .zip; nothing else will.
                        if case .zip(let file) = album.content { try? FileManager.default.removeItem(at: file) }
                        throw error
                    }
                    activity = .importing(done: 0, total: 1)
                    photos = try await links.download(album, to: store.albumFolder(for: album.source), progress: progress)
                    (source, title) = (album.source, album.title)
                }
                guard !photos.isEmpty else { throw LinkImporter.ImportError.noPhotos }
                addPhotos(photos, source: source, title: title, origin: AlbumOrigin(link: url.absoluteString))
                await analyzePending()
            } catch is CancellationError {
            } catch {
                lastError = error.localizedDescription
            }
            activity = .idle
        }
    }

    func importFolder(_ folder: URL) { importItems([folder]) }

    /// Adds what the user picked or dropped: folders are read in place; photos and .zip files
    /// (from iCloud Drive, Google Drive, AirDrop, …) are copied into FaceOrb's own album folder.
    func importItems(_ urls: [URL]) {
        guard !urls.isEmpty, guardIdle() else { return }
        lastError = nil
        activity = .readingFolder
        work = Task {
            await cleanup?.value
            var added = 0, skipped: [String] = []
            let source = Uploads.source(batch: String(UUID().uuidString.prefix(8)).lowercased())
            let files = urls.filter { !$0.hasDirectoryPath && !Self.isFolder($0) }
            let title = files.count == 1 ? files[0].deletingPathExtension().lastPathComponent
                : "Added \(Date().formatted(date: .abbreviated, time: .shortened))"
            for url in urls {
                if Task.isCancelled { return }
                if Self.isFolder(url) {
                    // Off the main thread: a big folder or a network drive can take a while to walk.
                    let photos = await Task.detached(priority: .userInitiated) { FolderImporter.scan(url) }.value
                    guard !photos.isEmpty else { skipped.append(url.lastPathComponent); continue }
                    addPhotos(photos, source: photos[0].source, title: url.lastPathComponent, origin: AlbumOrigin())
                    added += photos.count
                } else {
                    let folder = store.albumFolder(for: source)
                    do {
                        // Cloud files that aren't on this Mac yet download as they're read.
                        let photos = try await Task.detached(priority: .userInitiated) {
                            try Uploads.save(file: url, name: url.lastPathComponent, source: source, into: folder)
                        }.value
                        guard !photos.isEmpty else { skipped.append(url.lastPathComponent); continue }
                        addPhotos(photos, source: source, title: title, origin: AlbumOrigin())
                        added += photos.count
                    } catch {
                        skipped.append(url.lastPathComponent)
                    }
                }
            }
            guard !Task.isCancelled else { return }
            if added == 0 {
                lastError = "No photos found in \(skipped.first ?? "that")\(skipped.count > 1 ? " and \(skipped.count - 1) more" : "")."
            } else {
                if !skipped.isEmpty { notice = "Skipped \(skipped.count) that weren't photos: \(skipped.prefix(3).joined(separator: ", "))." }
                await analyzePending()
            }
            activity = .idle
        }
    }

    static func isFolder(_ url: URL) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &dir) && dir.boolValue
            && url.pathExtension.lowercased() != "app"
    }

    /// One file uploaded from the web app (a phone, usually). Scanned when the upload finishes.
    func addUpload(_ data: Data, name: String, batch: String, title: String) async throws {
        let source = Uploads.source(batch: batch), folder = store.albumFolder(for: source)
        await cleanup?.value
        try DiskCheck.preflight(folder: folder, needed: Int64(data.count) * 3)
        let photos = try await Task.detached(priority: .userInitiated) {
            try Uploads.save(data: data, name: name, source: source, into: folder)
        }.value
        addPhotos(photos, source: source, title: title, origin: AlbumOrigin())
    }

    /// The web app finished an upload: scan what arrived, now or after the current task.
    func scanUploads() -> String {
        let n = pendingAnalysis
        guard n > 0 else { return "Nothing new to scan." }
        switch activity {
        case .idle: resumePendingScan(); return "Finding faces in \(n) new photos…"
        case .analyzing: return "Added \(n) photos. They're scanned after the current batch."   // analyzePending picks them up
        default: scanWhenIdle = true; return "Added \(n) photos. FaceOrb scans them when it finishes what it's doing."
        }
    }

    /// Scans photos left unscanned by an earlier run (quit mid-scan, or the model failed to load).
    func resumePendingScan() {
        guard loaded, !activity.isBusy, pendingAnalysis > 0 else { return }
        work = Task {
            await analyzePending()
            activity = .idle
        }
    }

    private func addPhotos(_ photos: [Photo], source: String, title: String, origin: AlbumOrigin) {
        commit { lib in
            let known = Set(lib.photos.map(\.id))
            lib.photos += photos.filter { !known.contains($0.id) }
            lib.albums[source] = title
            lib.albumOrigins[source] = origin
        }
    }

    // MARK: Albums and save folders, to find them again

    struct AlbumRow: Identifiable {
        var id: String { source }
        var source: String
        var title: String
        /// The folder a folder import came from.
        var folder: URL?
        /// The album link, when it was recorded (imports from before this was kept have none).
        var link: URL?
        var importedAt: Date?
        var photoCount: Int
        /// False when the original folder has been moved or deleted.
        var available: Bool
        /// What to show under the title: the folder path, the link, or where the copies live.
        var detail: String {
            if let folder { return (folder.path as NSString).abbreviatingWithTildeInPath }
            if let link { return link.host.map { $0 + link.path } ?? link.absoluteString }
            if source.hasPrefix("upload:") { return "Added files, copied to this Mac" }
            return "Downloaded copies on this Mac"
        }
    }

    /// Albums, most recently imported first. Rebuilt when the library changes, not on every render.
    private func makeAlbumRows(photoCounts: [String: Int]) -> [AlbumRow] {
        lib.albums.map { source, title in
            let origin = lib.albumOrigins[source]
            let folder = Library.folderPath(forSource: source).map { URL(fileURLWithPath: $0, isDirectory: true) }
            return AlbumRow(source: source, title: title, folder: folder, link: origin?.link.flatMap(URL.init(string:)),
                            importedAt: origin?.importedAt, photoCount: photoCounts[source] ?? 0,
                            available: folder.map { !missingFolders.contains($0.path) } ?? true)
        }
        .sorted { ($0.importedAt ?? .distantPast, $1.title) > ($1.importedAt ?? .distantPast, $0.title) }
    }

    /// Looks, in the background, at whether album folders and save folders are still there (they
    /// can be on slow or unplugged drives). Run when the dropdown opens and when the lists change.
    func refreshFolderChecks() {
        let paths = lib.albums.keys.compactMap { Library.folderPath(forSource: $0) } + lib.exports.map(\.folder)
        folderCheck?.cancel()
        folderCheck = Task {
            let missing = await Task.detached(priority: .utility) {
                Set(paths.filter { !FileManager.default.fileExists(atPath: $0) })
            }.value
            guard !Task.isCancelled, missing != missingFolders else { return }
            missingFolders = missing
            for i in albumRows.indices {
                albumRows[i].available = albumRows[i].folder.map { !missing.contains($0.path) } ?? true
            }
        }
    }

    /// Opens where an album came from: its folder in Finder, or its web page in the browser.
    /// Older link imports have no saved link, so their downloaded copies are shown instead.
    func openAlbum(_ row: AlbumRow) {
        if let folder = row.folder {
            guard folderExists(folder.path) else { lastError = "\(row.title) has been moved or deleted."; return }
            NSWorkspace.shared.activateFileViewerSelecting([folder])
        } else if let link = row.link {
            NSWorkspace.shared.open(link)
        } else {
            revealAlbumCopies(row)
        }
    }

    /// Shows FaceOrb's own downloaded copies of a linked album in Finder.
    func revealAlbumCopies(_ row: AlbumRow) {
        let folder = row.folder ?? store.albumFolder(for: row.source)
        guard FileManager.default.fileExists(atPath: folder.path) else { lastError = "No copies of \(row.title) on this Mac."; return }
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }

    /// Imports an album again from where it came from, picking up new photos.
    func reimportAlbum(_ row: AlbumRow) {
        if let folder = row.folder {
            guard folderExists(folder.path) else { lastError = "\(row.title) has been moved or deleted."; return }
            importFolder(folder)
        } else if let link = row.link {
            importLink(link.absoluteString)
        }
    }

    func copyAlbumLocation(_ row: AlbumRow) {
        Self.copyToPasteboard(row.folder?.path ?? row.link?.absoluteString ?? row.detail)
    }

    /// Looks now (the user just clicked), and remembers the answer for the lists.
    private func folderExists(_ path: String) -> Bool {
        let exists = FileManager.default.fileExists(atPath: path)
        if exists == missingFolders.contains(path) { refreshFolderChecks() }
        return exists
    }

    /// As of the last look (`refreshFolderChecks`), so drawing the list never touches the disk.
    func exportFolderExists(_ record: ExportRecord) -> Bool { !missingFolders.contains(record.folder) }

    func revealExport(_ record: ExportRecord) {
        let url = URL(fileURLWithPath: record.folder, isDirectory: true)
        guard folderExists(record.folder) else { lastError = "\(url.lastPathComponent) has been moved or deleted."; return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func forgetExport(_ record: ExportRecord) {
        commit { $0.exports.removeAll { $0.folder == record.folder } }
    }

    /// Analyses photos in parallel on background threads, saving every batch so a quit
    /// mid-scan loses little.
    func analyzePending(skipping tried: Set<String> = []) async {
        let pending = lib.photos.filter { !$0.analyzed && !tried.contains($0.id) }
        guard !pending.isEmpty else { return }
        let embedder: FaceEmbedder
        do { embedder = try await loadEmbedder() } catch { lastError = error.localizedDescription; return }
        let minPixels = lib.settings.minFacePixels
        let width = max(2, ProcessInfo.processInfo.activeProcessorCount - 2)
        activity = .analyzing(done: 0, total: pending.count)

        var done = 0
        var failed = 0
        var batch: [(String, [Face])] = []
        await withTaskGroup(of: (String, [Face]?).self) { group in
            var next = 0
            func enqueue() {
                guard next < pending.count, !Task.isCancelled else { return }
                let photo = pending[next]; next += 1
                group.addTask(priority: .utility) {
                    // nil leaves the photo unanalysed, so the next run retries it.
                    let faces = try? FaceAnalyzer.analyze(photo: photo, embedder: embedder, minFacePixels: minPixels)
                    return (photo.id, faces)
                }
            }
            for _ in 0..<width { enqueue() }
            while let result = await group.next() {
                if let faces = result.1 { batch.append((result.0, faces)) } else { failed += 1 }
                done += 1
                activity = .analyzing(done: done, total: pending.count)
                if batch.count >= 25 || done == pending.count { flush(&batch) }
                enqueue()
            }
        }
        flush(&batch)
        if failed > 0 && !Task.isCancelled {
            lastError = "\(failed) \(failed == 1 ? "photo" : "photos") couldn't be scanned. FaceOrb will try \(failed == 1 ? "it" : "them") again next time it starts."
        }
        if lib.settings.forgetBystandersAutomatically && isEnrolled { forgetBystanders() }
        // Photos added while this ran (uploads from a phone, say) are scanned too. Ones that just
        // failed are skipped, so this ends.
        let attempted = tried.union(pending.map(\.id))
        if !Task.isCancelled, lib.photos.contains(where: { !$0.analyzed && !attempted.contains($0.id) }) {
            await analyzePending(skipping: attempted)
        }
    }

    private func flush(_ batch: inout [(String, [Face])]) {
        guard !batch.isEmpty else { return }
        let results = batch
        batch.removeAll()
        commit { lib in
            let ids = Set(results.map(\.0))
            lib.faces.removeAll { ids.contains($0.photoID) }
            for (_, faces) in results { lib.faces += faces }
            for i in lib.photos.indices where ids.contains(lib.photos[i].id) { lib.photos[i].analyzed = true }
        }
    }

    // MARK: Enrolment

    func enroll(cluster: PeopleClusterer.Cluster) {
        let refs = PeopleClusterer.references(from: cluster, faces: lib.faces)
        commit { lib in
            lib.references.removeAll { $0.origin == .picked }
            lib.references += refs
        }
        notice = "Matched against \(refs.count) faces of the person you picked."
    }

    func enroll(clusterID: String) -> Bool {
        // The web app groups the faces itself, and may be a moment ahead of `people`.
        guard let c = people.first(where: { $0.id == clusterID })
            ?? PeopleClusterer.cluster(lib.faces).first(where: { $0.id == clusterID }) else { return false }
        enroll(cluster: c)
        return true
    }

    /// Selfie bytes from the web app; analysed in memory only.
    func enrollSelfie(data: Data) async throws -> Bool {
        let embedder = try await loadEmbedder()
        let sig = try await Task.detached(priority: .userInitiated) {
            try FaceAnalyzer.largestFaceSignature(data: data, embedder: embedder)
        }.value
        guard let sig else { return false }
        commit { $0.references.append(Reference(signature: sig, positive: true, origin: .selfie)) }
        return true
    }

    func enroll(selfies urls: [URL]) {
        activity = .enrolling
        work = Task {
            defer { activity = .idle }
            do {
                let embedder = try await loadEmbedder()
                let sigs: [[Float]] = try await Task.detached(priority: .userInitiated) {
                    try urls.compactMap { try FaceAnalyzer.largestFaceSignature(in: $0, embedder: embedder) }
                }.value
                guard !sigs.isEmpty else { lastError = "No clear face found in those photos."; return }
                // Only the 128-number signatures are kept; the selfie files are never copied.
                commit { lib in lib.references += sigs.map { Reference(signature: $0, positive: true, origin: .selfie) } }
                notice = "Learned your face from \(sigs.count) of \(urls.count) selfies."
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    // MARK: Review

    func decide(_ photoID: String, _ verdict: Verdict, faceID: String? = nil) {
        // The matches already say which face made this photo a candidate; don't score its faces again.
        let face = faceID ?? matches[photoID]?.bestFaceID
        commit { Matcher.decide(&$0, photoID: photoID, verdict: verdict, faceID: face) }
    }

    /// Multi-select: one decision for many photos, saved once.
    func decide(_ photoIDs: [String], _ verdict: Verdict) {
        guard !photoIDs.isEmpty else { return }
        commit { Matcher.decide(&$0, photoIDs: photoIDs, verdict: verdict) }
    }

    func undo(_ photoIDs: [String]) {
        guard !photoIDs.isEmpty else { return }
        commit { Matcher.undo(&$0, photoIDs: photoIDs) }
        if let last = lastDecided, photoIDs.contains(last) { lastDecided = nil }
    }

    func undo(_ photoID: String) { undo([photoID]) }

    /// The photo the dropdown asks about next: the most likely match still in review.
    var nextReview: (Photo, PhotoMatch)? { photos(in: .review).first }

    func setThresholds(auto: Float, review: Float) {
        commit { $0.settings.setThresholds(auto: auto, review: review) }
    }

    func setAutoForget(_ on: Bool) { commit { $0.settings.forgetBystandersAutomatically = on } }

    // MARK: Privacy

    func forgetBystanders() {
        var removed = 0
        commit { removed = Privacy.forgetBystanders(&$0) }
        notice = "Deleted \(removed) face signatures of other people."
    }

    func forgetMe() {
        commit { Privacy.forgetMe(&$0) }
        notice = "Deleted your face references and review decisions."
    }

    /// Clears albums (all when `sources` is nil) so new ones can be added from scratch: photos,
    /// faces, decisions and downloaded copies. Keeps who you are unless `keepMe` is false.
    func clearPhotos(sources: Set<String>? = nil, keepMe: Bool = true) {
        cancel()
        var removed = 0
        commit { removed = Privacy.removeAlbums(&$0, sources: sources, keepMe: keepMe) }
        lastDecided = nil
        lastError = nil
        backend?.clearImageCache()
        // The copies can be thousands of files: delete them off the main thread.
        let store = store
        runCleanup {
            do {
                try await Task.detached(priority: .userInitiated) { try store.deleteAlbumCopies(sources: sources) }.value
            } catch {
                self.lastError = "Couldn't delete downloaded copies: \(error.localizedDescription)"
            }
        }
        let what = sources == nil ? "all photos" : "\(removed) photos"
        notice = keepMe ? "Removed \(what). FaceOrb still knows your face." : "Removed \(what) and your face references."
    }

    func removeAlbum(_ row: AlbumRow) { clearPhotos(sources: [row.source]) }

    /// Forgets everything straight away, then deletes the data folder in the background. The
    /// returned task ends when the files are gone (or `lastError` says why they aren't).
    @discardableResult
    func deleteEverything() -> Task<Void, Never> {
        cancel()
        lib = Library()
        embedder = nil
        lastDecided = nil
        rematch(photosChanged: true, facesChanged: true)
        backend?.clearImageCache()
        let store = store, saver = saver
        return runCleanup {
            do {
                // On the saver's queue, with the unsaved changes dropped, so no save lands after the delete.
                try await Task.detached(priority: .userInitiated) {
                    try saver.discardPending { try store.deleteEverything() }
                }.value
                self.notice = "All FaceOrb data deleted."
            } catch {
                // Whatever couldn't be deleted is still on disk: show it rather than pretend it's gone.
                self.lib = await Task.detached { store.load() }.value
                self.rematch(photosChanged: true, facesChanged: true)
                self.lastError = error.localizedDescription
            }
            self.refreshFolderChecks()
            if self.webServer != nil { self.stopWebApp(); self.startWebApp() }   // new key; old links stop working
        }
    }

    /// Runs file deletions one after another, in the background.
    @discardableResult
    private func runCleanup(_ body: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let previous = cleanup
        let task = Task {
            await previous?.value
            await body()
        }
        cleanup = task
        return task
    }

    // MARK: Export

    func exportCSV(to url: URL) {
        let lib = lib
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try Exporter.csv(lib).write(to: url, atomically: true, encoding: .utf8)
                }.value
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    // MARK: Saving photos

    struct ExportResult: Equatable {
        var folder: URL
        var files: [URL]
        var failures: [String]
        /// True only when this save made `folder`, so deleting copies never removes the user's own folder.
        var createdFolder = false
    }

    @Published var showExportSheet = false
    @Published private(set) var lastExport: ExportResult?
    @AppStorage("exportOptions") private var savedOptions = Data()

    var exportOptions: ExportOptions {
        get { (try? JSONDecoder().decode(ExportOptions.self, from: savedOptions)) ?? ExportOptions() }
        set { savedOptions = (try? JSONEncoder().encode(newValue)) ?? Data(); objectWillChange.send() }
    }

    func exportPlan(_ options: ExportOptions) -> [ExportItem] { ExportPlanner.plan(lib, options, matches: matches) }

    private enum ExportOutcome: Sendable {
        case saved(URL), skipped(String), failed(String)
    }

    /// Writes one photo. Runs off the main thread, several at a time.
    private nonisolated static func exportOne(_ item: ExportItem, into folder: URL, options: ExportOptions) -> ExportOutcome {
        let dest = folder.appendingPathComponent(item.fileName)
        if FileManager.default.fileExists(atPath: dest.path) { return .skipped("\(item.fileName): already exists, skipped") }
        do {
            try ImageExporter.export(URL(fileURLWithPath: item.photo.localPath), to: dest, options: options)
            return .saved(dest)
        } catch {
            return .failed("\(item.fileName): \(error.localizedDescription)")
        }
    }

    /// Saves photos in the chosen format. Checks free space and writability first, writes in the
    /// background, and never leaves half-written files behind.
    func export(_ options: ExportOptions, to base: URL) {
        guard guardIdle() else { return }
        exportOptions = options
        lastError = nil
        let items = exportPlan(options)
        guard !items.isEmpty else { lastError = "There are no photos to save yet."; return }
        guard ImageExporter.canWrite(options.format) else { lastError = "This Mac can't write \(options.format.title) files."; return }
        let subfolder = ExportPlanner.safeName(options.subfolder)
        let folder = subfolder.isEmpty ? base : base.appendingPathComponent(subfolder, isDirectory: true)
        let createdFolder = !FileManager.default.fileExists(atPath: folder.path)
        do {
            try DiskCheck.preflight(folder: folder, needed: ExportPlanner.estimatedBytes(items, options))
        } catch {
            lastError = error.localizedDescription
            return
        }

        activity = .exporting(done: 0, total: items.count)
        work = Task {
            // Encoding is CPU-bound, so a few photos are written at once. Results keep the photos' order.
            var outcomes = [ExportOutcome?](repeating: nil, count: items.count)
            var diskFull = false
            await withTaskGroup(of: (Int, ExportOutcome).self) { group in
                var next = 0, done = 0
                func enqueue() {
                    guard next < items.count, !diskFull, !Task.isCancelled else { return }
                    let i = next, item = items[i]; next += 1
                    group.addTask(priority: .userInitiated) { (i, Self.exportOne(item, into: folder, options: options)) }
                }
                for _ in 0..<4 { enqueue() }
                while let (i, outcome) = await group.next() {
                    outcomes[i] = outcome
                    done += 1
                    // A full disk fails every file the same way; stop and explain instead.
                    if case .failed = outcome, !diskFull, let free = DiskCheck.freeBytes(at: folder), free < 200_000_000 {
                        diskFull = true
                    }
                    if !Task.isCancelled { activity = .exporting(done: done, total: items.count) }
                    enqueue()
                }
            }
            var files: [URL] = [], failures: [String] = []
            for outcome in outcomes {
                switch outcome {
                case .saved(let url): files.append(url)
                case .skipped(let why), .failed(let why): failures.append(why)
                case nil: break
                }
            }
            if diskFull { failures.append("Stopped: the disk is full.") }
            lastExport = ExportResult(folder: folder, files: files, failures: failures, createdFolder: createdFolder)
            if !files.isEmpty { commit { $0.recordExport(folder: folder.path, count: files.count) } }
            // cancel() already reset activity, and another task may own it now.
            guard !Task.isCancelled else { return }
            activity = .idle
            let real = failures.filter { !$0.hasSuffix("already exists, skipped") }
            if real.isEmpty {
                notice = "Saved \(files.count) photos to \(folder.lastPathComponent)."
                NSWorkspace.shared.activateFileViewerSelecting([folder])
            } else {
                lastError = "Saved \(files.count), \(real.count) failed. First: \(real[0])"
                warnIfDiskFull()
            }
        }
    }

    /// Deletes the files the last save created (straight away, not via the Trash), in the
    /// background. Returns nil when there's nothing to delete.
    @discardableResult
    func deleteLastExport() -> Task<Void, Never>? {
        guard let result = lastExport else { return nil }
        lastExport = nil
        return Task {
            let failed = await Task.detached(priority: .userInitiated) { () -> [String] in
                let fm = FileManager.default
                var failed: [String] = []
                for url in result.files {
                    do { try fm.removeItem(at: url) } catch { failed.append("\(url.lastPathComponent): \(error.localizedDescription)") }
                }
                // Temp files a failed write couldn't clean up (see ImageExporter.export).
                for name in (try? fm.contentsOfDirectory(atPath: result.folder.path)) ?? []
                where name.hasPrefix(".faceorb-") && name.hasSuffix(".tmp") {
                    try? fm.removeItem(at: result.folder.appendingPathComponent(name))
                }
                if result.createdFolder, (try? fm.contentsOfDirectory(atPath: result.folder.path))?.isEmpty == true {
                    try? fm.removeItem(at: result.folder)
                }
                return failed
            }.value
            refreshFolderChecks()
            if failed.isEmpty {
                notice = "Deleted the \(result.files.count) saved copies."
            } else {
                lastError = "\(failed.count) copies couldn't be deleted. First: \(failed[0])"
                warnIfDiskFull()
            }
        }
    }

    func revealData() { NSWorkspace.shared.activateFileViewerSelecting([store.root]) }
}

/// Writes library.json on a background queue. Changes that arrive close together are saved once,
/// as the newest library, about half a second after the first of them.
final class LibrarySaver: @unchecked Sendable {
    private let store: LibraryStore
    private let queue = DispatchQueue(label: "FaceOrb.LibrarySaver", qos: .utility)
    private let lock = NSLock()
    // Guarded by `lock`:
    private var pending: Library?
    private var scheduled = false
    /// Called on the saver's queue when a save fails.
    var onError: (@Sendable (Error) -> Void)?

    init(store: LibraryStore) { self.store = store }

    func save(_ lib: Library) {
        let schedule: Bool = lock.withLock {
            pending = lib
            defer { scheduled = true }
            return !scheduled
        }
        if schedule { queue.asyncAfter(deadline: .now() + 0.5) { self.writePending() } }
    }

    /// Writes what's waiting, now, and returns when it's on disk.
    func flush() { queue.sync { writePending() } }

    /// Drops what's waiting and runs `body` between saves, e.g. to delete the data folder.
    func discardPending<T>(then body: () throws -> T) rethrows -> T {
        try queue.sync {
            lock.withLock { pending = nil }
            return try body()
        }
    }

    private func writePending() {
        let lib: Library? = lock.withLock {
            defer { pending = nil; scheduled = false }
            return pending
        }
        guard let lib else { return }
        do { try store.save(lib) } catch { onError?(error) }
    }
}
