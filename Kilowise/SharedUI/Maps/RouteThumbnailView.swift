import SwiftData
import SwiftUI
import UIKit

/// Disk-backed store for rendered route thumbnail bitmaps under
/// `Library/Caches/RouteThumbnails/`.
///
/// Kept out of SwiftData because thumbnails are regenerable caches that belong
/// in the system-purgeable Caches directory rather than the backed-up database.
actor RouteThumbnailDiskStore {
    static var defaultDirectory: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("RouteThumbnails", isDirectory: true)
    }

    private let fileManager = FileManager()
    private let directory: URL?
    private let fileLimit: Int
    private let byteLimit: Int
    private let touchInterval: TimeInterval
    private let pruneInterval: Int
    private var writesSincePrune = 0

    init(
        directory: URL? = RouteThumbnailDiskStore.defaultDirectory,
        fileLimit: Int = 500,
        byteLimit: Int = 30 * 1024 * 1024,
        touchInterval: TimeInterval = 60
    ) {
        self.directory = directory
        self.fileLimit = max(1, fileLimit)
        self.byteLimit = max(1, byteLimit)
        self.touchInterval = touchInterval
        self.pruneInterval = min(20, max(1, self.fileLimit / 2))
    }

    static func filename(forKey key: String) -> String {
        sanitise(key) + ".png"
    }

    private static func sanitise(_ raw: String) -> String {
        String(raw.map { ch -> Character in
            (ch.isASCII && (ch.isLetter || ch.isNumber || ch == "-" || ch == "_")) ? ch : "_"
        })
    }

    func load(forKey key: String) -> UIImage? {
        guard let directory else { return nil }
        let url = directory.appendingPathComponent(Self.filename(forKey: key), isDirectory: false)
        guard let data = try? Data(contentsOf: url),
              let image = UIImage(data: data) else { return nil }
        touchIfStale(url)
        return image
    }

    func save(_ image: UIImage, forKey key: String) {
        guard let directory, let data = image.pngData() else { return }
        ensureDirectory(directory)
        let url = directory.appendingPathComponent(Self.filename(forKey: key), isDirectory: false)
        do {
            try data.write(to: url, options: .atomic)
            writesSincePrune += 1
            if writesSincePrune >= pruneInterval {
                writesSincePrune = 0
                pruneIfNeeded(in: directory)
            }
        } catch {
            // Disk persistence is best-effort; the in-memory cache still serves the session.
        }
    }

    func remove(matchingPrefix prefix: String) {
        guard let directory,
              let urls = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        let safePrefix = Self.sanitise(prefix)
        for url in urls where url.lastPathComponent.hasPrefix(safePrefix) {
            try? fileManager.removeItem(at: url)
        }
    }

    func removeAll() {
        guard let directory,
              let urls = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return }
        for url in urls {
            try? fileManager.removeItem(at: url)
        }
    }

    func fileCount() -> Int {
        guard let directory,
              let urls = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return 0 }
        return urls.count
    }

    private func ensureDirectory(_ directory: URL) {
        if !fileManager.fileExists(atPath: directory.path) {
            try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }

    private func touchIfStale(_ url: URL) {
        let now = Date()
        if touchInterval > 0,
           let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
           let modified = values.contentModificationDate,
           now.timeIntervalSince(modified) < touchInterval {
            return
        }
        try? fileManager.setAttributes([.modificationDate: now], ofItemAtPath: url.path)
    }

    private func pruneIfNeeded(in directory: URL) {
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

/// Two-tier (memory + disk) cache of rendered route images.
///
/// A scrolling history list used to host one live `Map` per row, and a dozen
/// simultaneous `MKMapView` instances is enough to stall scrolling on any
/// device. Each route is instead rasterised once by `MKMapSnapshotter` and the
/// resulting bitmap is reused from memory on the first frame — and from disk
/// across app launches — so a row costs one `Image` to draw.
@MainActor
final class RouteSnapshotCache {
    static let shared = RouteSnapshotCache()

    /// Bumped whenever the thumbnail visual styling changes so stale bitmaps are ignored.
    static let version = 1

    private let memory: NSCache<NSString, UIImage>
    private let disk: RouteThumbnailDiskStore

    init(
        directory: URL? = RouteThumbnailDiskStore.defaultDirectory,
        memoryCountLimit: Int = 160,
        diskFileLimit: Int = 500,
        diskByteLimit: Int = 30 * 1024 * 1024,
        diskTouchInterval: TimeInterval = 60
    ) {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = memoryCountLimit
        self.memory = cache
        self.disk = RouteThumbnailDiskStore(
            directory: directory,
            fileLimit: diskFileLimit,
            byteLimit: diskByteLimit,
            touchInterval: diskTouchInterval
        )
    }

    /// Cache key for a thumbnail bitmap.
    ///
    /// Completed drives omit `routePointCount` so cold launches can hit the
    /// disk cache directly without decoding JSON or simplifying the route first.
    static func cacheKey(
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

    /// Checks memory first, then loads from disk off the main actor.
    func cachedImage(forKey key: String, persistable: Bool) async -> UIImage? {
        if let hit = memory.object(forKey: key as NSString) {
            return hit
        }
        guard persistable else { return nil }
        guard let loaded = await disk.load(forKey: key) else { return nil }
        memory.setObject(loaded, forKey: key as NSString)
        return loaded
    }

    func store(_ image: UIImage, forKey key: String, persist: Bool = false) {
        memory.setObject(image, forKey: key as NSString)
        if persist {
            let disk = self.disk
            Task.detached(priority: .utility) {
                await disk.save(image, forKey: key)
            }
        }
    }

    func storeAndPersist(_ image: UIImage, forKey key: String) async {
        memory.setObject(image, forKey: key as NSString)
        await disk.save(image, forKey: key)
    }

    func remove(serverID: UUID) {
        memory.removeAllObjects()
        let prefix = "\(serverID.uuidString):"
        let disk = self.disk
        Task.detached(priority: .utility) {
            await disk.remove(matchingPrefix: prefix)
        }
    }

    func removeAndWait(serverID: UUID) async {
        memory.removeAllObjects()
        await disk.remove(matchingPrefix: "\(serverID.uuidString):")
    }

    func removeAll() {
        memory.removeAllObjects()
        let disk = self.disk
        Task.detached(priority: .utility) {
            await disk.removeAll()
        }
    }

    func removeAllAndWait() async {
        memory.removeAllObjects()
        await disk.removeAll()
    }

    func clearMemory() {
        memory.removeAllObjects()
    }

    func diskFileCount() async -> Int {
        await disk.fileCount()
    }
}

/// A drive's route as a small picture, which loads itself.
///
/// Lookup runs memory (synchronous, zero flash) -> disk PNG (skips JSON decode
/// and MapKit on cold launch) -> simplified route (`RouteTrace` placeholder
/// shown immediately) -> bounded, cancellable `MKMapSnapshotter` render.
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
        //    JSON decoding, networking, or MapKit.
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

        // 3. Render via the bounded LIFO coordinator so off-screen rows cancel
        //    immediately and visible rows get priority.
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
        guard let rendered = await RouteSnapshotCoordinator.shared.render(key: renderKey, work: {
            await RoutePicture.image(route: simplified, size: size, isDark: isDark)
        }), !Task.isCancelled else { return }

        RouteSnapshotCache.shared.store(rendered, forKey: renderKey, persist: persist)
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
        guard let rendered = await RouteSnapshotCoordinator.shared.render(key: cacheKey, work: {
            await RoutePicture.image(route: coordinates, size: size, isDark: isDark)
        }), !Task.isCancelled else { return }

        RouteSnapshotCache.shared.store(rendered, forKey: cacheKey, persist: isCompleted)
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
