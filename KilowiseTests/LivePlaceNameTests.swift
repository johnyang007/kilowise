import SwiftData
import XCTest
@testable import Kilowise

/// The reported bug: the app kept showing an address the car had not parked at.
///
/// Two causes, one on each side. The server answered with the last drive that
/// ended *in a geofence*, skipping past every drive that ended somewhere unnamed —
/// fixed in the backend. And the app had nothing else to fall back on, so a car
/// standing anywhere without a geofence had no place at all. This is the second
/// half: a name resolved from the coordinate the car is actually at.
@MainActor
final class LivePlaceNameTests: XCTestCase {
    /// Counts what it is asked, so the throttle can be observed rather than
    /// inferred.
    private final class CountingNames: PlaceNaming, @unchecked Sendable {
        private(set) var requests: [(CoordinateDTO, PlacePrecision)] = []
        var answer = "Somewhere"

        func name(for coordinate: CoordinateDTO, precision: PlacePrecision) async -> String? {
            requests.append((coordinate, precision))
            return answer
        }
    }

    private let start = Date(timeIntervalSince1970: 1_000)
    private let mountainView = CoordinateDTO(latitude: 37.3861, longitude: -122.0839)

    /// A coordinate `metres` due north of another.
    private func north(of coordinate: CoordinateDTO, metres: Double) -> CoordinateDTO {
        CoordinateDTO(latitude: coordinate.latitude + metres / 111_320, longitude: coordinate.longitude)
    }

    private func resolve(_ place: LivePlaceName) async {
        // The lookup runs in a task; let it land.
        for _ in 0..<50 where place.name == nil {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    func testItResolvesTheFirstPositionItIsGiven() async {
        let names = CountingNames()
        let place = LivePlaceName(resolver: names)
        place.update(for: mountainView, precision: .street, now: start)
        await resolve(place)
        XCTAssertEqual(place.name, "Somewhere")
        XCTAssertEqual(names.requests.count, 1)
    }

    func testAMovingCarIsOnARoadAndAStoppedOneIsAtAnAddress() async {
        let names = CountingNames()
        let place = LivePlaceName(resolver: names)
        place.update(for: mountainView, precision: .street, now: start)
        await resolve(place)
        // Coming to a stop is worth a second look, whatever the throttle says:
        // the road the car was on becomes the address it is standing at.
        place.update(for: mountainView, precision: .address, now: start + 1)
        for _ in 0..<50 where names.requests.count < 2 { try? await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(names.requests.map(\.1), [.street, .address])
    }

    func testACarThatHasBarelyMovedIsNotAskedAgain() {
        let place = LivePlaceName(resolver: CountingNames())
        // Nothing resolved yet, so the first is always worth asking.
        XCTAssertTrue(place.shouldLookUp(mountainView, precision: .street, now: start))
    }

    func testTheThrottleHoldsBothDistanceAndTime() async {
        let names = CountingNames()
        let place = LivePlaceName(resolver: names)
        place.update(for: mountainView, precision: .street, now: start)
        await resolve(place)

        let nearby = north(of: mountainView, metres: 20)
        XCTAssertFalse(
            place.shouldLookUp(nearby, precision: .street, now: start + 60),
            "Twenty metres is the same road, however long ago it was asked"
        )

        let farther = north(of: mountainView, metres: 400)
        XCTAssertFalse(
            place.shouldLookUp(farther, precision: .street, now: start + 2),
            "Far enough, but two seconds after the last request — the geocoder is rate limited"
        )
        XCTAssertTrue(
            place.shouldLookUp(farther, precision: .street, now: start + LivePlaceName.minimumInterval + 1),
            "Far enough and long enough"
        )
    }

    func testAFailedLookupLeavesTheLastNameStanding() async {
        // A car in a tunnel is still on the road it was on.
        final class Failing: PlaceNaming {
            func name(for coordinate: CoordinateDTO, precision: PlacePrecision) async -> String? { nil }
        }
        let names = CountingNames()
        let place = LivePlaceName(resolver: names)
        place.update(for: mountainView, precision: .street, now: start)
        await resolve(place)
        XCTAssertEqual(place.name, "Somewhere")

        let failing = LivePlaceName(resolver: Failing())
        failing.update(for: mountainView, precision: .street, now: start)
        try? await Task.sleep(for: .milliseconds(60))
        XCTAssertNil(failing.name, "Nothing was ever resolved, so there is nothing to keep")
    }

    func testClearingForgetsEverything() async {
        let place = LivePlaceName(resolver: CountingNames())
        place.update(for: mountainView, precision: .street, now: start)
        await resolve(place)
        place.clear()
        XCTAssertNil(place.name)
        XCTAssertNil(place.resolvedAt)
    }

    func testAMissingCoordinateClearsTheName() async {
        let place = LivePlaceName(resolver: CountingNames())
        place.update(for: mountainView, precision: .street, now: start)
        await resolve(place)
        place.update(for: nil, precision: .street, now: start + 1)
        XCTAssertNil(place.name)
    }

    func testDistanceIsInMetres() {
        // A degree of latitude is about 111 km, so a thousandth is about 111 m.
        let moved = LivePlaceName.distance(from: mountainView, to: north(of: mountainView, metres: 500))
        XCTAssertEqual(moved, 500, accuracy: 5)
    }
}

@MainActor
final class PlaceAddressCacheTests: XCTestCase {
    private final class StubNames: PlaceNaming, @unchecked Sendable {
        private let lock = NSLock()
        private var recorded: [(CoordinateDTO, PlacePrecision)] = []
        var answer: @Sendable (CoordinateDTO) -> String? = { coord in
            String(format: "Place %.3f,%.3f", coord.latitude, coord.longitude)
        }

        var requests: [(CoordinateDTO, PlacePrecision)] { lock.withLock { recorded } }

        func name(for coordinate: CoordinateDTO, precision: PlacePrecision) async -> String? {
            lock.withLock { recorded.append((coordinate, precision)) }
            return answer(coordinate)
        }
    }

    private final class MutableClock: @unchecked Sendable {
        private let lock = NSLock()
        private var current: Date

        init(_ start: Date) { self.current = start }

        var now: Date {
            get { lock.withLock { current } }
            set { lock.withLock { current = newValue } }
        }
    }

    private let home = CoordinateDTO(latitude: 35.9540, longitude: 120.2165)
    private let work = CoordinateDTO(latitude: 36.2700, longitude: 120.0685)

    private func makeDrive(
        id: Int,
        startAddress: String? = nil,
        endAddress: String? = nil,
        start: CoordinateDTO? = nil,
        end: CoordinateDTO? = nil,
        ended: Bool = true
    ) throws -> DriveRecord {
        let endField = ended ? #","end_date":"2026-12-19T02:00:00Z""# : ""
        let json = #"{"drive_id":\#(id),"start_date":"2026-12-19T01:00:00Z"\#(endField)}"#
        var dto = try JSONDecoder.kilowise.decode(DriveSummaryDTO.self, from: Data(json.utf8))
        dto.startCoordinate = start
        dto.endCoordinate = end
        let record = DriveRecord(serverID: UUID(), carID: 1, dto: dto)
        record.startAddress = startAddress
        record.endAddress = endAddress
        return record
    }

    private func makeCharge(
        id: Int,
        address: String? = nil,
        coordinate: CoordinateDTO? = nil,
        ended: Bool = true
    ) throws -> ChargeRecord {
        let endField = ended ? #","end_date":"2026-12-19T03:00:00Z""# : ""
        let json = #"{"charge_id":\#(id),"start_date":"2026-12-19T02:00:00Z"\#(endField)}"#
        let dto = try JSONDecoder.kilowise.decode(ChargeSummaryDTO.self, from: Data(json.utf8))
        let record = ChargeRecord(serverID: UUID(), carID: 1, dto: dto)
        record.address = address
        record.latitude = coordinate?.latitude
        record.longitude = coordinate?.longitude
        return record
    }

    func testNearbyCoordinatesShareOneGridLookupAndAlwaysAskForAddressPrecision() async {
        let names = StubNames()
        let cache = PlaceAddressCache(resolver: names, spacing: .zero)
        let sameLot = CoordinateDTO(latitude: home.latitude + 0.0001, longitude: home.longitude - 0.0001)

        cache.enqueue([home, sameLot, work])
        await cache.finishPending()

        XCTAssertEqual(names.requests.count, 2, "Coordinates within the same ~55m cell should deduplicate")
        XCTAssertEqual(names.requests.map(\.1), [.address, .address])
        XCTAssertEqual(cache.cachedName(for: home), cache.cachedName(for: sameLot))
        XCTAssertNotNil(cache.cachedName(for: work))
        XCTAssertEqual(cache.revision, 2)
    }

    func testServerAddressAlwaysTakesPrecedenceOverCachedFallback() async {
        let names = StubNames()
        names.answer = { _ in "Apple Fallback" }
        let cache = PlaceAddressCache(resolver: names, spacing: .zero)

        cache.enqueue([home])
        await cache.finishPending()

        XCTAssertEqual(cache.resolvedAddress(server: "Home Geofence", coordinate: home), "Home Geofence")
        XCTAssertEqual(cache.resolvedAddress(server: nil, coordinate: home), "Apple Fallback")
        XCTAssertEqual(cache.resolvedAddress(server: "   ", coordinate: home), "Apple Fallback")
    }

    func testNullIslandAndNonFiniteCoordinatesAreIgnoredSafely() async {
        let names = StubNames()
        let cache = PlaceAddressCache(resolver: names, spacing: .zero)

        cache.enqueue([
            CoordinateDTO(latitude: 0, longitude: 0),
            CoordinateDTO(latitude: .nan, longitude: 120),
            CoordinateDTO(latitude: 95, longitude: 120),
            CoordinateDTO(latitude: 36, longitude: .infinity)
        ])
        await cache.finishPending()

        XCTAssertTrue(names.requests.isEmpty)
        XCTAssertNil(cache.cachedName(for: CoordinateDTO(latitude: 0, longitude: 0)))
        XCTAssertNil(cache.cachedName(for: CoordinateDTO(latitude: .nan, longitude: 120)))
    }

    func testConsecutiveFailuresTriggerBackoffAndCooldown() async {
        let clock = MutableClock(Date(timeIntervalSince1970: 10_000))
        let names = StubNames()
        names.answer = { _ in nil }
        let cache = PlaceAddressCache(
            resolver: names,
            spacing: .zero,
            failureCooldown: 600,
            batchBackoff: 60,
            clock: { clock.now }
        )

        let points = (0..<5).map { i in
            CoordinateDTO(latitude: 35.9 + Double(i) * 0.01, longitude: 120.2)
        }
        cache.enqueue(points)
        await cache.finishPending()

        XCTAssertEqual(
            names.requests.count,
            PlaceAddressCache.maxConsecutiveFailures,
            "Draining should stop after consecutive failures instead of burning through the whole backlog"
        )

        // During backoff, enqueuing again does not make more requests.
        clock.now = clock.now.addingTimeInterval(30)
        cache.enqueue([points[3]])
        await cache.finishPending()
        XCTAssertEqual(names.requests.count, PlaceAddressCache.maxConsecutiveFailures)

        // After backoff passes, a fresh coordinate can succeed while a recently failed one stays cooled down.
        clock.now = clock.now.addingTimeInterval(40)
        names.answer = { _ in "Recovered Place" }
        cache.enqueue([points[0], points[3]])
        await cache.finishPending()
        XCTAssertNil(cache.cachedName(for: points[0]), "Recently failed cell must respect failureCooldown")
        XCTAssertEqual(cache.cachedName(for: points[3]), "Recovered Place")
    }

    func testEvictsOldestEntriesBeyondMaxEntries() async {
        let names = StubNames()
        let cache = PlaceAddressCache(resolver: names, spacing: .zero, maxEntries: 2)
        let third = CoordinateDTO(latitude: 36.5000, longitude: 120.5000)

        cache.enqueue([home, work, third])
        await cache.finishPending()

        XCTAssertNil(cache.cachedName(for: home), "Oldest cell should be evicted when maxEntries is exceeded")
        XCTAssertNotNil(cache.cachedName(for: work))
        XCTAssertNotNil(cache.cachedName(for: third))
    }

    func testDiskPersistenceReloadsWithoutCallingResolverAgain() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("kilowise-place-cache-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let fileURL = tempDir.appendingPathComponent("place-addresses-v1.json")

        let firstResolver = StubNames()
        firstResolver.answer = { _ in "Cached Harbor" }
        let first = PlaceAddressCache(resolver: firstResolver, storageURL: fileURL, spacing: .zero)
        first.enqueue([home])
        await first.finishPending()
        XCTAssertEqual(firstResolver.requests.count, 1)

        let secondResolver = StubNames()
        let second = PlaceAddressCache(resolver: secondResolver, storageURL: fileURL, spacing: .zero)
        XCTAssertEqual(second.cachedName(for: home), "Cached Harbor")
        second.enqueue([home])
        await second.finishPending()
        XCTAssertTrue(secondResolver.requests.isEmpty, "Persisted entry must avoid another geocoder request")
    }

    func testEntriesAndEnvironmentOnlyGeocodeMissingAddressesAndRespectInProgressDrives() async throws {
        let container = try TestSupport.container()
        let environment = AppEnvironment(container: container, keychain: EmptyCredentialStore())
        let names = StubNames()
        let homeLat = home.latitude
        names.answer = { coord in
            abs(coord.latitude - homeLat) < 0.01 ? "Home Fallback" : "Work Fallback"
        }
        environment.usePlaceNamesForTesting(names)

        let namedDrive = try makeDrive(id: 1, startAddress: "Server Start", endAddress: "Server End", start: home, end: work)
        let missingDrive = try makeDrive(id: 2, start: home, end: work, ended: true)
        let activeDrive = try makeDrive(id: 3, start: home, end: work, ended: false)
        let missingCharge = try makeCharge(id: 4, coordinate: work, ended: false)

        environment.enqueueMissingPlaceNames(for: [namedDrive, missingDrive, activeDrive], charges: [missingCharge])
        await environment.placeAddresses.finishPending()

        let fallback: (CoordinateDTO) -> String? = { environment.cachedPlaceName(for: $0) }
        let namedEntry = DriveEntry(namedDrive, fallback: fallback)
        XCTAssertEqual(namedEntry.origin, "Server Start")
        XCTAssertEqual(namedEntry.destination, "Server End")

        let completedEntry = DriveEntry(missingDrive, fallback: fallback)
        XCTAssertEqual(completedEntry.origin, "Home Fallback")
        XCTAssertEqual(completedEntry.destination, "Work Fallback")
        XCTAssertEqual(completedEntry.stops.compactMap(\.label), ["Home Fallback", "Work Fallback"])

        let inProgressEntry = DriveEntry(activeDrive, fallback: fallback)
        XCTAssertEqual(inProgressEntry.origin, "Home Fallback")
        XCTAssertNil(inProgressEntry.destination, "An in-progress drive must not invent a destination from fallback coordinates")

        let chargeEntry = ChargeEntry(missingCharge, fallback: fallback)
        XCTAssertEqual(chargeEntry.address, "Work Fallback")
    }
}
