import os
import SwiftData
import SwiftUI
import UIKit

/// Disk-backed store for rendered route thumbnail bitmaps under
/// `Library/Application Support/RouteThumbnails/` (excluded from backups).
///
/// Reads and image decoding run lock-free and concurrently off the main actor
/// so scrolling rows never queue behind background writes or LRU pruning.
/// Kept out of SwiftData because thumbnails are regenerable bitmaps rather than
/// backed-up database state, while avoiding `Library/Caches` so iOS does not
/// purge completed history thumbnails under casual cache pressure.
final class RouteThumbnailDiskStore: Sendable {
    static var defaultDirectory: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("RouteThumbnails", isDirectory: true)
    }

    static var legacyCachesDirectory: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("RouteThumbnails", isDirectory: true)
    }

    /// Serializes directory preparation, legacy migration, LRU pruning, and
    /// bulk removal without blocking concurrent thumbnail reads.
    private actor MaintenanceActor {
        private let fileManager = FileManager()
        private let directory: URL?
        private let legacyDirectory: URL?
        private let fileLimit: Int
        private let byteLimit: Int
        private let pruneInterval: Int
        private var writesSincePrune = 0
        private var isPrepared = false

        init(directory: URL?, legacyDirectory: URL?, fileLimit: Int, byteLimit: Int) {
            self.directory = directory
            self.legacyDirectory = legacyDirectory
            self.fileLimit = max(1, fileLimit)
            self.byteLimit = max(1, byteLimit)
            self.pruneInterval = min(20, max(1, self.fileLimit / 2))
        }

        func prepareDirectory() {
            guard !isPrepared else { return }
            isPrepared = true
            guard let directory else { return }

            if !fileManager.fileExists(atPath: directory.path) {
                let parent = directory.deletingLastPathComponent()
                if !fileManager.fileExists(atPath: parent.path) {
                    try? fileManager.createDirectory(at: parent, withIntermediateDirectories: true)
                }
                if let legacyDirectory, fileManager.fileExists(atPath: legacyDirectory.path) {
                    try? fileManager.moveItem(at: legacyDirectory, to: directory)
                }
                if !fileManager.fileExists(atPath: directory.path) {
                    try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
                }
            }
            excludeFromBackup(directory)
        }

        func recordWrite() {
            prepareDirectory()
            writesSincePrune += 1
            if writesSincePrune >= pruneInterval {
                writesSincePrune = 0
                pruneIfNeeded()
            }
        }

        func remove(matchingPrefix prefix: String) {
            prepareDirectory()
            let safePrefix = RouteThumbnailDiskStore.sanitise(prefix)
            removeFiles(in: directory, matchingPrefix: safePrefix)
            removeFiles(in: legacyDirectory, matchingPrefix: safePrefix)
        }

        func removeAll() {
            prepareDirectory()
            removeFiles(in: directory, matchingPrefix: nil)
            removeFiles(in: legacyDirectory, matchingPrefix: nil)
        }

        func fileCount() -> Int {
            prepareDirectory()
            guard let directory,
                  let urls = try? fileManager.contentsOfDirectory(
                      at: directory,
                      includingPropertiesForKeys: [.isRegularFileKey],
                      options: [.skipsHiddenFiles]
                  ) else { return 0 }
            return urls.reduce(into: 0) { count, url in
                if (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                    count += 1
                }
            }
        }

        private func excludeFromBackup(_ directory: URL) {
            var excluded = directory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? excluded.setResourceValues(values)
        }

        private func removeFiles(in directory: URL?, matchingPrefix safePrefix: String?) {
            guard let directory,
                  let urls = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
            for url in urls {
                if let safePrefix, !url.lastPathComponent.hasPrefix(safePrefix) { continue }
                try? fileManager.removeItem(at: url)
            }
        }

        private func pruneIfNeeded() {
            guard let directory else { return }
            let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
            guard let urls = try? fileManager.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: Array(keys),
                options: [.skipsHiddenFiles]
            ) else { return }

            struct Entry {
                let url: URL
                let modified: Date
                let size: Int
            }

            var entries: [Entry] = []
            var totalBytes = 0
            for url in urls {
                guard let values = try? url.resourceValues(forKeys: keys),
                      values.isRegularFile == true else { continue }
                let size = values.fileSize ?? 0
                let modified = values.contentModificationDate ?? .distantPast
                entries.append(Entry(url: url, modified: modified, size: size))
                totalBytes += size
            }

            guard entries.count > fileLimit || totalBytes > byteLimit else { return }
            entries.sort { lhs, rhs in
                if lhs.modified != rhs.modified { return lhs.modified < rhs.modified }
                return lhs.url.lastPathComponent < rhs.url.lastPathComponent
            }

            var remainingCount = entries.count
            var remainingBytes = totalBytes
            for entry in entries {
                guard remainingCount > fileLimit || remainingBytes > byteLimit else { break }
                try? fileManager.removeItem(at: entry.url)
                remainingCount -= 1
                remainingBytes -= entry.size
            }
        }
    }

    private let directory: URL?
    private let touchInterval: TimeInterval
    private let jpegQuality: CGFloat
    private let prepared = OSAllocatedUnfairLock(initialState: false)
    private let maintenance: MaintenanceActor

    init(
        directory: URL? = RouteThumbnailDiskStore.defaultDirectory,
        fileLimit: Int = 2_000,
        byteLimit: Int = 40 * 1024 * 1024,
        touchInterval: TimeInterval = 60,
        jpegQuality: CGFloat = 0.88
    ) {
        self.directory = directory
        self.touchInterval = touchInterval
        self.jpegQuality = jpegQuality
        let shouldMigrateLegacy = directory != nil && directory == Self.defaultDirectory
        self.maintenance = MaintenanceActor(
            directory: directory,
            legacyDirectory: shouldMigrateLegacy ? Self.legacyCachesDirectory : nil,
            fileLimit: max(1, fileLimit),
            byteLimit: max(1, byteLimit)
        )
    }

    static func filename(forKey key: String, ext: String = "jpg") -> String {
        sanitise(key) + "." + ext
    }

    private static func sanitise(_ raw: String) -> String {
        String(raw.map { ch -> Character in
            (ch.isASCII && (ch.isLetter || ch.isNumber || ch == "-" || ch == "_")) ? ch : "_"
        })
    }

    private func ensurePrepared() async {
        if prepared.withLock({ $0 }) { return }
        await maintenance.prepareDirectory()
        prepared.withLock { $0 = true }
    }

    private func existingURL(forKey key: String) -> URL? {
        guard let directory else { return nil }
        let fileManager = FileManager()
        let base = Self.sanitise(key)
        for ext in ["jpg", "png"] {
            let url = directory.appendingPathComponent("\(base).\(ext)", isDirectory: false)
            if fileManager.fileExists(atPath: url.path) {
                return url
            }
        }
        return nil
    }

    func hasFile(forKey key: String) async -> Bool {
        guard directory != nil else { return false }
        await ensurePrepared()
        return existingURL(forKey: key) != nil
    }

    func load(forKey key: String) async -> UIImage? {
        guard directory != nil else { return nil }
        await ensurePrepared()
        guard let url = existingURL(forKey: key) else { return nil }
        let touchInterval = self.touchInterval
        return await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let data = try? Data(contentsOf: url),
                  let decoded = UIImage(data: data) else { return nil }
            Self.touchIfStale(url, interval: touchInterval)
            return decoded.preparingForDisplay() ?? decoded
        }.value
    }

    func save(_ image: UIImage, forKey key: String) async {
        guard let directory else { return }
        await ensurePrepared()
        let quality = jpegQuality
        let wrote: Bool = await Task.detached(priority: .utility) { () -> Bool in
            let encoded: (Data, String)?
            if let jpeg = image.jpegData(compressionQuality: quality) {
                encoded = (jpeg, "jpg")
            } else if let png = image.pngData() {
                encoded = (png, "png")
            } else {
                encoded = nil
            }
            guard let (data, ext) = encoded else { return false }
            let url = directory.appendingPathComponent(Self.filename(forKey: key, ext: ext), isDirectory: false)
            do {
                try data.write(to: url, options: .atomic)
                return true
            } catch {
                // Disk persistence is best-effort; the in-memory cache still serves the session.
                return false
            }
        }.value
        if wrote {
            await maintenance.recordWrite()
        }
    }

    func remove(matchingPrefix prefix: String) async {
        await maintenance.remove(matchingPrefix: prefix)
    }

    func removeAll() async {
        await maintenance.removeAll()
    }

    func fileCount() async -> Int {
        await maintenance.fileCount()
    }

    private static func touchIfStale(_ url: URL, interval: TimeInterval) {
        let now = Date()
        if interval > 0,
           let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
           let modified = values.contentModificationDate,
           now.timeIntervalSince(modified) < interval {
            return
        }
        try? FileManager().setAttributes([.modificationDate: now], ofItemAtPath: url.path)
    }
}

/// Two-tier (memory + disk) cache of rendered route images.
///
/// A scrolling history list used to host one live `Map` per row, and a dozen
/// simultaneous `MKMapView` instances is enough to stall scrolling on any
/// device. Each route is instead rasterised once by `MKMapSnapshotter` and the
/// resulting bitmap is reused from memory on the first frame — and from disk
/// across app launches — so a row costs one `Image` to draw.
@MainActor
final class RouteSnapshotCache {
    static let shared = RouteSnapshotCache(coordinator: .shared)

    /// Bumped whenever the thumbnail visual styling changes so stale bitmaps are ignored.
    nonisolated static let version = 1

    private let memory: NSCache<NSString, UIImage>
    private let disk: RouteThumbnailDiskStore
    private let coordinator: RouteSnapshotCoordinator?

    init(
        directory: URL? = RouteThumbnailDiskStore.defaultDirectory,
        memoryCountLimit: Int = 300,
        memoryTotalCostLimit: Int = 48 * 1024 * 1024,
        diskFileLimit: Int = 2_000,
        diskByteLimit: Int = 40 * 1024 * 1024,
        diskTouchInterval: TimeInterval = 60,
        coordinator: RouteSnapshotCoordinator? = nil
    ) {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = memoryCountLimit
        cache.totalCostLimit = memoryTotalCostLimit
        self.memory = cache
        self.disk = RouteThumbnailDiskStore(
            directory: directory,
            fileLimit: diskFileLimit,
            byteLimit: diskByteLimit,
            touchInterval: diskTouchInterval
        )
        self.coordinator = coordinator
    }

    /// Cache key for a thumbnail bitmap.
    ///
    /// Completed drives omit `routePointCount` so cold launches can hit the
    /// disk cache directly without decoding JSON or simplifying the route first.
    nonisolated static func cacheKey(
        recordKey: String,
        size: CGSize,
        isDark: Bool,
        routePointCount: Int? = nil
    ) -> String {
        let base = "\(recordKey):\(Int(size.width.rounded()))x\(Int(size.height.rounded())):\(isDark ? "d" : "l"):v\(version)"
        if let routePointCount {
            return "\(base):p\(routePointCount)"
        }
        return base
    }

    /// Synchronous memory lookup for zero-flash first-frame rendering.
    func memoryImage(forKey key: String) -> UIImage? {
        memory.object(forKey: key as NSString)
    }

    func image(forKey key: String) -> UIImage? {
        memoryImage(forKey: key)
    }

    /// Checks memory or disk existence without decoding the image.
    func hasCachedImage(forKey key: String, persistable: Bool = true) async -> Bool {
        if memory.object(forKey: key as NSString) != nil {
            return true
        }
        guard persistable else { return false }
        return await disk.hasFile(forKey: key)
    }

    /// Checks memory first, then loads and pre-decodes from disk off the main actor.
    func cachedImage(forKey key: String, persistable: Bool) async -> UIImage? {
        if let hit = memory.object(forKey: key as NSString) {
            return hit
        }
        guard persistable else { return nil }
        guard let loaded = await disk.load(forKey: key) else { return nil }
        storeInMemory(loaded, forKey: key)
        return loaded
    }

    /// Loads multiple disk-cached thumbnails into memory in parallel so the
    /// first screenful renders without placeholder flashes after cold launch or
    /// appearance switches.
    func warmMemory(keys: [String]) async {
        let missing = keys.filter { memory.object(forKey: $0 as NSString) == nil }
        guard !missing.isEmpty else { return }
        let disk = self.disk
        let loaded: [(String, UIImage)] = await withTaskGroup(of: (String, UIImage)?.self) { group in
            for key in missing {
                group.addTask(priority: .userInitiated) {
                    guard !Task.isCancelled, let image = await disk.load(forKey: key) else { return nil }
                    return (key, image)
                }
            }
            var results: [(String, UIImage)] = []
            for await item in group {
                if let item { results.append(item) }
            }
            return results
        }
        guard !Task.isCancelled else { return }
        for (key, image) in loaded {
            storeInMemory(image, forKey: key)
        }
    }

    func storeInMemory(_ image: UIImage, forKey key: String) {
        memory.setObject(image, forKey: key as NSString, cost: Self.pixelCost(of: image))
    }

    func store(_ image: UIImage, forKey key: String, persist: Bool = false) {
        storeInMemory(image, forKey: key)
        if persist {
            let disk = self.disk
            Task.detached(priority: .utility) {
                await disk.save(image, forKey: key)
            }
        }
    }

    func storeAndPersist(_ image: UIImage, forKey key: String) async {
        storeInMemory(image, forKey: key)
        await disk.save(image, forKey: key)
    }

    func remove(serverID: UUID) {
        memory.removeAllObjects()
        let prefix = "\(serverID.uuidString):"
        let disk = self.disk
        let coordinator = self.coordinator
        Task.detached(priority: .utility) {
            await coordinator?.cancelAll(matchingPrefix: prefix)
            await disk.remove(matchingPrefix: prefix)
        }
    }

    func removeAndWait(serverID: UUID) async {
        memory.removeAllObjects()
        let prefix = "\(serverID.uuidString):"
        await coordinator?.cancelAll(matchingPrefix: prefix)
        await disk.remove(matchingPrefix: prefix)
    }

    func removeAll() {
        memory.removeAllObjects()
        let disk = self.disk
        let coordinator = self.coordinator
        Task.detached(priority: .utility) {
            await coordinator?.cancelAll()
            await disk.removeAll()
        }
    }

    func removeAllAndWait() async {
        memory.removeAllObjects()
        await coordinator?.cancelAll()
        await disk.removeAll()
    }

    func clearMemory() {
        memory.removeAllObjects()
    }

    func diskFileCount() async -> Int {
        await disk.fileCount()
    }

    private static func pixelCost(of image: UIImage) -> Int {
        if let cgImage = image.cgImage {
            return cgImage.bytesPerRow * cgImage.height
        }
        let scale = max(image.scale, 1)
        return Int(image.size.width * scale) * Int(image.size.height * scale) * 4
    }
}

/// Pre-warms completed drive thumbnails in memory (from disk) and renders
/// missing recent thumbnails at background priority after history sync.
struct RouteThumbnailPrewarmer: Sendable {
    static let listThumbnailSize = CGSize(width: 74, height: 58)
    static let memoryWarmLimit = 25
    static let recentPrewarmLimit = 30
    static let secondaryAppearancePrewarmLimit = 12

    typealias Renderer = @Sendable ([CoordinateDTO], CGSize, Bool) async -> UIImage?

    struct Candidate: Sendable {
        let cacheKey: String
        let driveID: Int
    }

    let cache: RouteSnapshotCache
    let coordinator: RouteSnapshotCoordinator
    let renderer: Renderer

    @MainActor
    init(
        cache: RouteSnapshotCache = .shared,
        coordinator: RouteSnapshotCoordinator = .shared,
        renderer: @escaping Renderer = { route, size, isDark in
            await RoutePicture.image(route: route, size: size, isDark: isDark)
        }
    ) {
        self.cache = cache
        self.coordinator = coordinator
        self.renderer = renderer
    }

    @MainActor
    func warmMemory(
        recordKeys: [String],
        size: CGSize = Self.listThumbnailSize,
        isDark: Bool
    ) async {
        let keys = recordKeys.map {
            RouteSnapshotCache.cacheKey(recordKey: $0, size: size, isDark: isDark)
        }
        await cache.warmMemory(keys: keys)
    }

    /// Renders and persists missing thumbnails for completed drives at
    /// background priority without competing with visible foreground rows.
    @discardableResult
    @MainActor
    func prewarm(
        candidates: [Candidate],
        size: CGSize = Self.listThumbnailSize,
        isDark: Bool,
        maxInFlight: Int = 2,
        resolveRoute: @escaping @MainActor @Sendable (Candidate) async -> [CoordinateDTO]
    ) async -> Int {
        let limit = max(1, maxInFlight)
        var iterator = candidates.makeIterator()
        var renderedCount = 0

        await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<limit {
                guard !Task.isCancelled, let candidate = iterator.next() else { break }
                addPrewarmTask(for: candidate, size: size, isDark: isDark, resolveRoute: resolveRoute, to: &group)
            }
            while let didRender = await group.next() {
                if didRender { renderedCount += 1 }
                if !Task.isCancelled, let candidate = iterator.next() {
                    addPrewarmTask(for: candidate, size: size, isDark: isDark, resolveRoute: resolveRoute, to: &group)
                }
            }
        }
        return renderedCount
    }

    private func addPrewarmTask(
        for candidate: Candidate,
        size: CGSize,
        isDark: Bool,
        resolveRoute: @escaping @MainActor @Sendable (Candidate) async -> [CoordinateDTO],
        to group: inout TaskGroup<Bool>
    ) {
        let cache = self.cache
        let coordinator = self.coordinator
        let renderer = self.renderer
        group.addTask(priority: .utility) {
            guard !Task.isCancelled else { return false }
            let renderKey = RouteSnapshotCache.cacheKey(
                recordKey: candidate.cacheKey,
                size: size,
                isDark: isDark
            )
            if await cache.hasCachedImage(forKey: renderKey, persistable: true) {
                return false
            }
            let route = await resolveRoute(candidate)
            guard !Task.isCancelled, route.count > 1 else { return false }

            guard let rendered = await coordinator.render(
                key: renderKey,
                priority: .background,
                keepInFlightOnCancel: false,
                work: {
                    await renderer(route, size, isDark)
                }
            ), !Task.isCancelled else { return false }

            await cache.storeAndPersist(rendered, forKey: renderKey)
            return true
        }
    }
}

/// A drive's route as a small picture, which loads itself.
///
/// Lookup runs memory (synchronous, zero flash) -> disk cache (skips SwiftData
/// decode and MapKit on cold launch) -> simplified route (`RouteTrace`
/// placeholder shown immediately) -> bounded, LIFO `MKMapSnapshotter` render
/// whose in-flight work finishes persisting even if the row scrolls away.
struct RouteThumbnailView: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.modelContext) private var context
    @Environment(\.colorScheme) private var colorScheme
    let cacheKey: String
    let driveID: Int
    var width: CGFloat = 74
    var height: CGFloat = 58
    /// Completed drives have immutable routes and persist their rendered bitmap
    /// to disk; an in-progress drive stays memory-only so it updates as it grows.
    var isCompleted: Bool = true

    @State private var route: [CoordinateDTO] = []
    @State private var image: UIImage?
    @State private var loadedKey: String?

    init(
        cacheKey: String,
        driveID: Int,
        width: CGFloat = 74,
        height: CGFloat = 58,
        isCompleted: Bool = true
    ) {
        self.cacheKey = cacheKey
        self.driveID = driveID
        self.width = width
        self.height = height
        self.isCompleted = isCompleted
    }

    private struct RenderRequest: Equatable {
        let cacheKey: String
        let width: Int
        let height: Int
        let isDark: Bool
        let isCompleted: Bool
    }

    var body: some View {
        let size = CGSize(width: max(width, 1), height: max(height, 1))
        let isDark = colorScheme == .dark
        let imageKey = RouteSnapshotCache.cacheKey(
            recordKey: cacheKey,
            size: size,
            isDark: isDark,
            routePointCount: isCompleted ? nil : (route.isEmpty ? nil : route.count)
        )
        let displayedImage: UIImage? = if let image, loadedKey == imageKey {
            image
        } else {
            RouteSnapshotCache.shared.memoryImage(forKey: imageKey)
        }
        let request = RenderRequest(
            cacheKey: cacheKey,
            width: Int(size.width.rounded()),
            height: Int(size.height.rounded()),
            isDark: isDark,
            isCompleted: isCompleted
        )

        ZStack {
            if let displayedImage {
                Image(uiImage: displayedImage)
                    .resizable()
                    .scaledToFillFrame()
            } else {
                DS.elevated
                if route.count > 1 {
                    RouteTrace(route: route)
                        .stroke(
                            Tone.live.fill.opacity(0.65),
                            style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
                        )
                        .padding(10)
                } else {
                    Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                        .font(.footnote)
                        .foregroundStyle(DS.textTertiary)
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(.rect(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((displayedImage != nil || route.count > 1) ? "Drive route preview" : "Route preview unavailable")
        .accessibilityIdentifier("drive-route-preview-\(driveID)")
        .task(id: request) { await load(size: size, isDark: isDark) }
    }

    private func load(size: CGSize, isDark: Bool) async {
        // 1. Completed drives check memory + disk before touching SwiftData,
        //    Protobuf decoding, networking, or MapKit.
        if isCompleted {
            let staticKey = RouteSnapshotCache.cacheKey(recordKey: cacheKey, size: size, isDark: isDark)
            if let hit = RouteSnapshotCache.shared.memoryImage(forKey: staticKey) {
                loadedKey = staticKey
                image = hit
                return
            }
            if let cached = await RouteSnapshotCache.shared.cachedImage(forKey: staticKey, persistable: true) {
                guard !Task.isCancelled else { return }
                loadedKey = staticKey
                image = cached
                return
            }
        }

        // 2. Resolve simplified coordinates (memory -> SwiftData -> coalesced batch fetch).
        let simplified = await resolveRoute()
        guard !Task.isCancelled else { return }
        route = simplified
        guard simplified.count > 1 else {
            image = nil
            loadedKey = nil
            return
        }

        // 3. Render via the bounded LIFO coordinator. Queued rows drop if they
        //    scroll off-screen, while already-started completed renders finish
        //    and persist so scrolling back hits cache immediately.
        let renderKey = RouteSnapshotCache.cacheKey(
            recordKey: cacheKey,
            size: size,
            isDark: isDark,
            routePointCount: isCompleted ? nil : simplified.count
        )
        if let hit = RouteSnapshotCache.shared.memoryImage(forKey: renderKey) {
            loadedKey = renderKey
            image = hit
            return
        }

        let persist = isCompleted
        let cache = RouteSnapshotCache.shared
        let onComplete: RouteSnapshotCoordinator.CompletionHandler?
        if persist {
            onComplete = { @Sendable rendered in
                _ = Task { @MainActor in
                    cache.store(rendered, forKey: renderKey, persist: true)
                }
            }
        } else {
            onComplete = nil
        }

        guard let rendered = await RouteSnapshotCoordinator.shared.render(
            key: renderKey,
            priority: .foreground,
            keepInFlightOnCancel: persist,
            onComplete: onComplete,
            work: {
                await RoutePicture.image(route: simplified, size: size, isDark: isDark)
            }
        ), !Task.isCancelled else { return }

        if persist {
            cache.storeInMemory(rendered, forKey: renderKey)
        } else {
            cache.store(rendered, forKey: renderKey, persist: false)
        }
        loadedKey = renderKey
        image = rendered
    }

    private func resolveRoute() async -> [CoordinateDTO] {
        if isCompleted, let cached = HistoryPreviews.shared.route(for: cacheKey) {
            return cached
        }
        guard let profile = environment.selectedProfile, let vehicle = environment.selectedVehicle else { return [] }

        let simplified: [CoordinateDTO]
        if let payload = DriveRepository(context: context).cachedDetailPayload(
            serverID: profile.id, carID: vehicle.id, driveID: driveID
        ) {
            simplified = await HistoryPreviews.route(from: payload)
        } else {
            guard !environment.isDemoMode, let client = try? environment.client(for: profile) else { return [] }
            let env = environment
            let serverID = profile.id
            let carID = vehicle.id
            guard let detail = await DriveDetailBatcher.shared.fetch(
                serverID: serverID,
                carID: carID,
                driveID: driveID,
                client: client,
                persist: { @MainActor fetched in
                    await DriveRepository(context: env.modelContext).keepBatch(
                        fetched, serverID: serverID, carID: carID
                    )
                }
            ) else { return [] }
            // `keepBatch` already simplified and cached completed routes off
            // the main actor before releasing waiters; reuse that result.
            if isCompleted, let cached = HistoryPreviews.shared.route(for: cacheKey) {
                return cached
            }
            simplified = await HistoryPreviews.route(from: detail.drive.driveDetails.map(\.coordinate))
        }
        guard !Task.isCancelled else { return [] }
        if isCompleted {
            HistoryPreviews.shared.store(route: simplified, for: cacheKey)
        }
        return simplified
    }
}

/// Static map preview of a drive route.
struct RouteSnapshotView: View {
    let route: [CoordinateDTO]
    /// Names the drawing in the cache. Must be unique across cars and servers.
    let key: String
    var height: CGFloat = 150
    var isCompleted: Bool = true

    @Environment(\.colorScheme) private var colorScheme
    @State private var image: UIImage?
    @State private var loadedKey: String?

    var body: some View {
        GeometryReader { proxy in
            let size = CGSize(width: max(proxy.size.width, 1), height: max(proxy.size.height, 1))
            let isDark = colorScheme == .dark
            let cacheKey = RouteSnapshotCache.cacheKey(
                recordKey: key,
                size: size,
                isDark: isDark,
                routePointCount: isCompleted ? nil : route.count
            )
            let displayedImage: UIImage? = if let image, loadedKey == cacheKey {
                image
            } else {
                RouteSnapshotCache.shared.memoryImage(forKey: cacheKey)
            }

            ZStack {
                if let displayedImage {
                    Image(uiImage: displayedImage)
                        .resizable()
                        .scaledToFillFrame()
                } else {
                    DS.elevated
                    if route.count > 1 {
                        RouteTrace(route: route)
                            .stroke(
                                Tone.live.fill.opacity(0.65),
                                style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
                            )
                            .padding(10)
                    } else {
                        Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                            .font(.footnote)
                            .foregroundStyle(DS.textTertiary)
                    }
                }
            }
            .frame(width: size.width, height: size.height)
            .task(id: "\(cacheKey):\(route.count)") { await render(size: size, isDark: isDark, cacheKey: cacheKey) }
        }
        .frame(height: height)
        .clipShape(.rect(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(route.count > 1 ? "Drive route preview" : "Route preview unavailable")
    }

    private func render(size: CGSize, isDark: Bool, cacheKey: String) async {
        if let cached = await RouteSnapshotCache.shared.cachedImage(forKey: cacheKey, persistable: isCompleted) {
            guard !Task.isCancelled else { return }
            loadedKey = cacheKey
            image = cached
            return
        }
        guard route.count > 1 else {
            image = nil
            loadedKey = nil
            return
        }

        let coordinates = route
        let persist = isCompleted
        let cache = RouteSnapshotCache.shared
        let onComplete: RouteSnapshotCoordinator.CompletionHandler?
        if persist {
            onComplete = { @Sendable rendered in
                _ = Task { @MainActor in
                    cache.store(rendered, forKey: cacheKey, persist: true)
                }
            }
        } else {
            onComplete = nil
        }

        guard let rendered = await RouteSnapshotCoordinator.shared.render(
            key: cacheKey,
            priority: .foreground,
            keepInFlightOnCancel: persist,
            onComplete: onComplete,
            work: {
                await RoutePicture.image(route: coordinates, size: size, isDark: isDark)
            }
        ), !Task.isCancelled else { return }

        if persist {
            cache.storeInMemory(rendered, forKey: cacheKey)
        } else {
            cache.store(rendered, forKey: cacheKey, persist: false)
        }
        loadedKey = cacheKey
        image = rendered
    }
}

extension Image {
    /// `scaledToFill` without letting the image dictate the layout size.
    func scaledToFillFrame() -> some View {
        aspectRatio(contentMode: .fill)
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            .clipped()
    }
}
