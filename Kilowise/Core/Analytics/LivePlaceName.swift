import CoreLocation
import Foundation

/// How much of an address is worth saying.
enum PlacePrecision: Equatable, Sendable {
    /// The road, and the town it is in. What a moving car is on.
    case street
    /// The full street address. What a stopped car is at.
    case address
}

/// Turns a coordinate into something a person would say out loud.
///
/// A protocol so the app can be driven without a network: demo mode and the UI
/// tests supply their own, and neither the tests nor a car in a tunnel depend on
/// Apple's geocoder answering.
protocol PlaceNaming: Sendable {
    func name(for coordinate: CoordinateDTO, precision: PlacePrecision) async -> String?
}

/// Apple's reverse geocoder.
struct GeocodedPlaceNames: PlaceNaming {
    func name(for coordinate: CoordinateDTO, precision: PlacePrecision) async -> String? {
        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        guard let placemark = try? await CLGeocoder().reverseGeocodeLocation(location).first else { return nil }
        return Self.describe(placemark, precision: precision)
    }

    /// The parts of a placemark worth showing, in the order they read.
    ///
    /// A house number is exactly what a parked car wants and exactly what a
    /// moving one does not: "2479 Crystal Dr" is where the car is for the tenth
    /// of a second it takes to pass the building. Moving, the road is the answer.
    static func describe(_ placemark: CLPlacemark, precision: PlacePrecision) -> String? {
        let town = placemark.locality?.nilIfEmpty ?? placemark.subAdministrativeArea?.nilIfEmpty
        let road = placemark.thoroughfare?.nilIfEmpty
        let area = placemark.subLocality?.nilIfEmpty

        switch precision {
        case .street:
            let place = road ?? area ?? placemark.name?.nilIfEmpty
            return Self.joined(place, town)
        case .address:
            // `name` carries the house number when there is one, and falls back
            // to the road on its own when there is not.
            let place = placemark.name?.nilIfEmpty ?? Self.joined(road, area)
            return Self.joined(place, town)
        }
    }

    /// Joins two parts, dropping either if it is missing and refusing to repeat
    /// one that the other already contains ("Mountain View, Mountain View").
    private static func joined(_ first: String?, _ second: String?) -> String? {
        guard let first else { return second }
        guard let second, !first.localizedCaseInsensitiveContains(second) else { return first }
        return "\(first), \(second)"
    }
}

/// A fixed answer, for demo mode and for tests.
struct FixedPlaceNames: PlaceNaming {
    let street: String
    let address: String

    func name(for coordinate: CoordinateDTO, precision: PlacePrecision) async -> String? {
        precision == .street ? street : address
    }
}

/// Where the car is, in words, kept current as it moves.
///
/// Reverse geocoding is a network call with a published rate limit, and a driving
/// car reports a new position two or three times a second — so the interesting
/// part of this type is everything that stops it asking. A lookup happens when
/// the car has travelled far enough for the answer to have changed, and never
/// while one is already in flight.
@MainActor
@Observable
final class LivePlaceName {
    /// How far the car must travel before the road name could have changed, in
    /// metres. A little over a city block.
    static let minimumMovement: CLLocationDistance = 150
    /// The floor between lookups, whatever the distance. `CLGeocoder` is
    /// rate-limited per app, and a motorway at speed would otherwise ask every
    /// five seconds for a road whose name has not changed in twenty miles.
    static let minimumInterval: TimeInterval = 12

    /// The name to show, or nil when nowhere has been resolved yet.
    private(set) var name: String?
    /// What `name` describes, so a stale name is never shown beside a new place.
    private(set) var resolvedAt: CoordinateDTO?

    private let resolver: any PlaceNaming
    private var lookup: Task<Void, Never>?
    private var lastRequestedAt: Date?
    private var lastPrecision: PlacePrecision?

    init(resolver: any PlaceNaming = GeocodedPlaceNames()) {
        self.resolver = resolver
    }

    /// Asks for a name for this position, if this position needs one.
    func update(for coordinate: CoordinateDTO?, precision: PlacePrecision, now: Date = .now) {
        guard let coordinate else {
            clear()
            return
        }
        guard shouldLookUp(coordinate, precision: precision, now: now) else { return }
        lastRequestedAt = now
        lastPrecision = precision
        lookup?.cancel()
        lookup = Task { [resolver] in
            let resolved = await resolver.name(for: coordinate, precision: precision)
            guard !Task.isCancelled else { return }
            // A failed lookup leaves the previous name in place: a car in a
            // tunnel is still on the road it was on.
            if let resolved {
                name = resolved
                resolvedAt = coordinate
            }
            lookup = nil
        }
    }

    func clear() {
        lookup?.cancel()
        lookup = nil
        name = nil
        resolvedAt = nil
        lastRequestedAt = nil
        lastPrecision = nil
    }

    /// Whether this position is far enough, or old enough, to be worth asking
    /// about. Exposed for the tests, which is where the arithmetic is checked.
    func shouldLookUp(_ coordinate: CoordinateDTO, precision: PlacePrecision, now: Date) -> Bool {
        guard lookup == nil else { return false }
        // Coming to a stop is worth a second look: the road the car was on
        // becomes the address it is standing at.
        if precision != lastPrecision { return true }
        guard let resolvedAt, name != nil else { return true }
        guard let lastRequestedAt else { return true }
        guard now.timeIntervalSince(lastRequestedAt) >= Self.minimumInterval else { return false }
        return Self.distance(from: resolvedAt, to: coordinate) >= Self.minimumMovement
    }

    /// Metres between two coordinates. Nonisolated: it is arithmetic, and both
    /// the throttle and the tests want it without an actor hop.
    nonisolated static func distance(from one: CoordinateDTO, to other: CoordinateDTO) -> CLLocationDistance {
        CLLocation(latitude: one.latitude, longitude: one.longitude)
            .distance(from: CLLocation(latitude: other.latitude, longitude: other.longitude))
    }
}

/// Resolves and caches place names for history coordinates when the server
/// returned no address (e.g. an in-progress drive or charge, a just-finished
/// session awaiting server backfill, or a server without reverse geocoding).
///
/// Coordinates are quantized onto an ~55m grid so repeated visits to the same
/// driveway or car park share one lookup. Requests run serially with spacing
/// to stay well inside Apple's `CLGeocoder` rate limit, and a server-reported
/// address always takes precedence over anything cached here.
@MainActor
@Observable
final class PlaceAddressCache {
    /// ~55m latitude grid (`0.0005°`), matching typical car-park clustering.
    nonisolated static let gridScale: Double = 2_000
    /// Spacing between consecutive `CLGeocoder` calls (~2.8 req/s).
    nonisolated static let defaultSpacing: Duration = .milliseconds(350)
    /// Wait before retrying a grid cell whose lookup returned nil.
    nonisolated static let defaultFailureCooldown: TimeInterval = 600
    /// Pause after consecutive failures (e.g. offline or rate-limited) so a
    /// backlog does not burn through every pending coordinate at once.
    nonisolated static let defaultBatchBackoff: TimeInterval = 60
    nonisolated static let maxConsecutiveFailures = 3
    nonisolated static let defaultMaxEntries = 500

    struct GridKey: Hashable, Sendable {
        let latBucket: Int
        let lonBucket: Int

        init?(_ coordinate: CoordinateDTO) {
            guard coordinate.isReported,
                  coordinate.latitude.isFinite, coordinate.longitude.isFinite,
                  (-90...90).contains(coordinate.latitude),
                  (-180...180).contains(coordinate.longitude) else { return nil }
            latBucket = Int((coordinate.latitude * PlaceAddressCache.gridScale).rounded())
            lonBucket = Int((coordinate.longitude * PlaceAddressCache.gridScale).rounded())
        }

        init?(storageKey: String) {
            let parts = storageKey.split(separator: ":")
            guard parts.count == 2, let lat = Int(parts[0]), let lon = Int(parts[1]) else { return nil }
            latBucket = lat
            lonBucket = lon
        }

        var storageKey: String { "\(latBucket):\(lonBucket)" }
    }

    private struct StoredEntry: Codable, Sendable {
        let key: String
        let name: String
    }

    /// Bumped whenever new fallback names resolve, so observing views refresh.
    private(set) var revision = 0

    @ObservationIgnored private var names: [GridKey: String] = [:]
    @ObservationIgnored private var order: [GridKey] = []
    @ObservationIgnored private var pending: [GridKey: CoordinateDTO] = [:]
    @ObservationIgnored private var pendingOrder: [GridKey] = []
    @ObservationIgnored private var inFlight: Set<GridKey> = []
    @ObservationIgnored private var failedAt: [GridKey: Date] = [:]
    @ObservationIgnored private var backoffUntil: Date?
    @ObservationIgnored private var consecutiveFailures = 0
    @ObservationIgnored private var worker: Task<Void, Never>?
    @ObservationIgnored private let resolver: any PlaceNaming
    @ObservationIgnored private let spacing: Duration
    @ObservationIgnored private let failureCooldown: TimeInterval
    @ObservationIgnored private let batchBackoff: TimeInterval
    @ObservationIgnored private let maxEntries: Int
    @ObservationIgnored private let storageURL: URL?
    @ObservationIgnored private let clock: @Sendable () -> Date

    static var defaultStorageURL: URL? {
        // Keep unit tests isolated from the host/simulator Caches directory.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return nil }
        return FileManager.default
            .urls(for: .cachesDirectory, in: .userDomainMask)
            .first?
            .appendingPathComponent("Kilowise", isDirectory: true)
            .appendingPathComponent("place-addresses-v1.json")
    }

    init(
        resolver: any PlaceNaming = GeocodedPlaceNames(),
        storageURL: URL? = nil,
        spacing: Duration = defaultSpacing,
        failureCooldown: TimeInterval = defaultFailureCooldown,
        batchBackoff: TimeInterval = defaultBatchBackoff,
        maxEntries: Int = defaultMaxEntries,
        clock: @escaping @Sendable () -> Date = { .now }
    ) {
        self.resolver = resolver
        self.storageURL = storageURL
        self.spacing = spacing
        self.failureCooldown = failureCooldown
        self.batchBackoff = batchBackoff
        self.maxEntries = max(1, maxEntries)
        self.clock = clock
        loadFromDisk()
    }

    /// Pure read of a cached fallback name. Reads `revision` so SwiftUI views
    /// observing this cache redraw when new names arrive.
    func cachedName(for coordinate: CoordinateDTO?) -> String? {
        _ = revision
        guard let coordinate, let key = GridKey(coordinate) else { return nil }
        return names[key]
    }

    /// Server-reported address always wins; falls back to cached name only when
    /// the server gave none.
    func resolvedAddress(server: String?, coordinate: CoordinateDTO?) -> String? {
        if let server = Self.cleaned(server) { return server }
        return cachedName(for: coordinate)
    }

    private nonisolated static func cleaned(_ text: String?) -> String? {
        guard let text else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Schedules missing coordinates for serial reverse geocoding. Cached,
    /// queued, in-flight and recently failed cells are skipped.
    func enqueue(_ coordinates: [CoordinateDTO], now: Date? = nil) {
        let current = now ?? clock()
        var added = false
        for coordinate in coordinates {
            guard let key = GridKey(coordinate) else { continue }
            if names[key] != nil || pending[key] != nil || inFlight.contains(key) { continue }
            if let failed = failedAt[key], current.timeIntervalSince(failed) < failureCooldown { continue }
            pending[key] = coordinate
            pendingOrder.append(key)
            added = true
        }
        guard added || !pendingOrder.isEmpty else { return }
        if let backoffUntil, current < backoffUntil { return }
        startWorkerIfNeeded()
    }

    /// Cancels queued work (e.g. on car or server switch) while keeping already
    /// resolved place names in cache.
    func cancelPending() {
        worker?.cancel()
        worker = nil
        pending.removeAll()
        pendingOrder.removeAll()
        inFlight.removeAll()
    }

    /// Awaits completion of the current drain task. Intended for unit tests.
    func finishPending() async {
        await worker?.value
    }

    private func startWorkerIfNeeded() {
        guard worker == nil, !pendingOrder.isEmpty else { return }
        worker = Task { [weak self] in
            await self?.drain()
        }
    }

    private func drain() async {
        defer { worker = nil }
        var requestsMade = 0
        var dirtyCount = 0

        while !Task.isCancelled, !pendingOrder.isEmpty {
            let key = pendingOrder.removeFirst()
            guard let coordinate = pending.removeValue(forKey: key) else { continue }
            if names[key] != nil { continue }

            if requestsMade > 0, spacing > .zero {
                do { try await Task.sleep(for: spacing) } catch { return }
            }
            guard !Task.isCancelled else { return }

            inFlight.insert(key)
            requestsMade += 1
            let resolved = await resolver.name(for: coordinate, precision: .address)
            inFlight.remove(key)
            guard !Task.isCancelled else { return }

            if let cleaned = Self.cleaned(resolved) {
                consecutiveFailures = 0
                backoffUntil = nil
                failedAt.removeValue(forKey: key)
                store(cleaned, for: key)
                dirtyCount += 1
                revision += 1
                if dirtyCount >= 5 {
                    await persistToDisk()
                    dirtyCount = 0
                }
            } else {
                let failedNow = clock()
                failedAt[key] = failedNow
                consecutiveFailures += 1
                if consecutiveFailures >= Self.maxConsecutiveFailures {
                    backoffUntil = failedNow.addingTimeInterval(batchBackoff)
                    pending.removeAll()
                    pendingOrder.removeAll()
                    break
                }
            }
        }

        if dirtyCount > 0 {
            await persistToDisk()
        }
    }

    private func store(_ name: String, for key: GridKey) {
        if names[key] != nil {
            order.removeAll { $0 == key }
        }
        names[key] = name
        order.append(key)
        while order.count > maxEntries {
            let evicted = order.removeFirst()
            names.removeValue(forKey: evicted)
        }
    }

    private func loadFromDisk() {
        guard let storageURL, let data = try? Data(contentsOf: storageURL),
              let entries = try? JSONDecoder().decode([StoredEntry].self, from: data) else { return }
        for entry in entries.suffix(maxEntries) {
            guard let key = GridKey(storageKey: entry.key), let cleaned = Self.cleaned(entry.name) else { continue }
            store(cleaned, for: key)
        }
    }

    private func persistToDisk() async {
        guard let storageURL else { return }
        let snapshot = order.compactMap { key -> StoredEntry? in
            guard let name = names[key] else { return nil }
            return StoredEntry(key: key.storageKey, name: name)
        }
        await Task.detached(priority: .utility) {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            let directory = storageURL.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? data.write(to: storageURL, options: .atomic)
        }.value
    }
}
