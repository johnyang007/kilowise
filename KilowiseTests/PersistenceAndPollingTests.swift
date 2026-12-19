import SwiftData
import XCTest
@testable import Kilowise

@MainActor
final class PersistenceAndPollingTests: XCTestCase {
    func testUpsertsPreventDuplicatesAndPartitionServersAndVehicles() async throws {
        let container = try makeContainer()
        let repository = DriveRepository(context: container.mainContext)
        let data = try drivesFixture()
        let api = RepositoryAPI(drivesValue: data)
        let serverA = UUID(), serverB = UUID()

        _ = try await repository.refresh(client: api, serverID: serverA, carID: 1, page: 1, filter: .init())
        _ = try await repository.refresh(client: api, serverID: serverA, carID: 1, page: 1, filter: .init())
        _ = try await repository.refresh(client: api, serverID: serverA, carID: 2, page: 1, filter: .init())
        _ = try await repository.refresh(client: api, serverID: serverB, carID: 1, page: 1, filter: .init())

        XCTAssertEqual(repository.cached(serverID: serverA, carID: 1).count, 2)
        XCTAssertEqual(repository.cached(serverID: serverA, carID: 2).count, 2)
        XCTAssertEqual(repository.cached(serverID: serverB, carID: 1).count, 2)
    }

    func testOfflineFailurePreservesCache() async throws {
        let container = try makeContainer()
        let repository = DriveRepository(context: container.mainContext)
        let server = UUID()
        _ = try await repository.refresh(client: RepositoryAPI(drivesValue: try drivesFixture()), serverID: server, carID: 1, page: 1, filter: .init())
        do { _ = try await repository.refresh(client: RepositoryAPI(error: .transport), serverID: server, carID: 1, page: 1, filter: .init()); XCTFail("Expected failure") } catch {}
        XCTAssertEqual(repository.cached(serverID: server, carID: 1).count, 2)
    }

    func testStatusPollingStartsAndCancels() throws {
        let container = try makeContainer()
        let environment = AppEnvironment(container: container, keychain: TestCredentialStore())
        let server = ServerProfile(id: UUID(), name: "Test", baseURL: URL(string: "https://example.invalid")!, authenticationMethod: .none, allowsLocalHTTP: false)
        environment.selectedProfile = server
        environment.selectedVehicle = Vehicle(serverID: server.id, id: 1, name: nil, model: nil, trim: nil, totalDrives: nil, totalCharges: nil, totalUpdates: nil)
        environment.startStatusPolling(); XCTAssertTrue(environment.isStatusPolling)
        environment.stopStatusPolling(); XCTAssertFalse(environment.isStatusPolling)
    }

    func testStatusPollingSkipsWhenLiveStreamAndSourceAreActiveButPollsForDatabaseOnlyServer() async throws {
        let container = try makeContainer()
        let transport = CountingStatusTransport(liveConnected: false)
        let environment = AppEnvironment(
            container: container,
            keychain: TestCredentialStore(),
            transport: transport
        )
        environment.statusPollingInterval = .milliseconds(60)
        let server = ServerProfile(
            id: UUID(),
            name: "Test",
            baseURL: URL(string: "https://polling.invalid")!,
            authenticationMethod: .none,
            allowsLocalHTTP: false
        )
        environment.selectedProfile = server
        environment.selectedVehicle = Vehicle(
            serverID: server.id, id: 1, name: "Aurora", model: nil, trim: nil,
            totalDrives: nil, totalCharges: nil, totalUpdates: nil
        )

        // When the stream is active and the backend live source is connected, periodic
        // `/state` polling should be skipped completely.
        environment.isStreamingLive = true
        environment.startStatusPolling()
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertEqual(transport.requestCount, 0, "Healthy live stream must suppress redundant /state polling")

        // When the stream drops, polling resumes; the response reports
        // `meta.live.connected = false` (DB-only deployment).
        environment.isStreamingLive = false
        try await Task.sleep(for: .milliseconds(200))
        let countAfterFallback = transport.requestCount
        XCTAssertGreaterThanOrEqual(countAfterFallback, 1)
        XCTAssertFalse(environment.isLiveSourceConnected)

        // Even if the stream reconnects for keep-alives, a DB-only server (`isLiveSourceConnected == false`)
        // must keep polling `/state` so Postgres updates still land.
        environment.isStreamingLive = true
        try await Task.sleep(for: .milliseconds(220))
        XCTAssertGreaterThan(transport.requestCount, countAfterFallback)
        environment.stopStatusPolling()
    }

    func testVehicleStatusCacheReturnsLastKnownStatusAndUnits() throws {
        let container = try makeContainer()
        let cache = VehicleStatusCache(context: container.mainContext)
        let serverID = UUID()
        let fixture = try statusFixture()
        let fetchedAt = Date(timeIntervalSince1970: 1_700_000_000)

        cache.save(
            status: fixture.status,
            units: fixture.units,
            serverID: serverID,
            carID: 1,
            fetchedAt: fetchedAt
        )

        let restored = try XCTUnwrap(cache.load(serverID: serverID, carID: 1))
        XCTAssertEqual(restored.status.batteryDetails?.batteryLevel, fixture.status.batteryDetails?.batteryLevel)
        XCTAssertEqual(restored.status.odometer, fixture.status.odometer)
        XCTAssertEqual(restored.units?.unitOfLength, fixture.units?.unitOfLength)
        XCTAssertEqual(restored.fetchedAt, fetchedAt)
        XCTAssertNil(cache.load(serverID: serverID, carID: 2))
    }

    func testDemoModeSeedsShowcaseDataAndRestoresOnNextLaunch() async throws {
        let container = try makeContainer()
        let suiteName = "KilowiseTests.Demo.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let environment = AppEnvironment(
            container: container,
            keychain: TestCredentialStore(),
            userDefaults: defaults
        )
        environment.enterDemoMode()

        XCTAssertEqual(environment.phase, .ready)
        XCTAssertTrue(environment.isDemoMode)
        XCTAssertEqual(environment.selectedProfile?.id, DemoExperience.profileID)
        XCTAssertEqual(environment.status?.batteryDetails?.batteryLevel, 78)
        XCTAssertGreaterThan(
            DriveRepository(context: container.mainContext)
                .cached(serverID: DemoExperience.profileID, carID: DemoExperience.carID).count,
            40
        )
        XCTAssertGreaterThan(
            ChargeRepository(context: container.mainContext)
                .cached(serverID: DemoExperience.profileID, carID: DemoExperience.carID).count,
            20
        )

        let restored = AppEnvironment(
            container: container,
            keychain: TestCredentialStore(),
            userDefaults: defaults
        )
        await restored.start()
        XCTAssertTrue(restored.isDemoMode)
        XCTAssertEqual(restored.phase, .ready)

        await restored.leaveDemoMode()
        XCTAssertFalse(restored.isDemoMode)
        XCTAssertEqual(restored.phase, .onboarding)
    }

    private func makeContainer() throws -> ModelContainer {
        let schema = Schema([ServerProfileRecord.self, VehicleRecord.self, DriveRecord.self, ChargeRecord.self,
                             DetailCacheRecord.self, BatteryHealthRecord.self, FirmwareUpdateRecord.self,
                             GlobalSettingsRecord.self, SyncMetadataRecord.self])
        return try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)])
    }
    private func drivesFixture() throws -> DrivesDataDTO {
        let bundle = Bundle(for: Self.self)
        let url = (bundle.url(forResource: "drives", withExtension: "json", subdirectory: "Fixtures") ?? bundle.url(forResource: "drives", withExtension: "json"))!
        return try JSONDecoder.kilowise.decode(Envelope<DrivesDataDTO>.self, from: Data(contentsOf: url)).data
    }

    private func statusFixture() throws -> StatusDataDTO {
        let bundle = Bundle(for: Self.self)
        let url = (bundle.url(forResource: "status", withExtension: "json", subdirectory: "Fixtures") ?? bundle.url(forResource: "status", withExtension: "json"))!
        return try JSONDecoder.kilowise.decode(Envelope<StatusDataDTO>.self, from: Data(contentsOf: url)).data
    }
}

private struct RepositoryAPI: VehicleDataAPI {
    var drivesValue: DrivesDataDTO?
    var error: ClientError?
    init(drivesValue: DrivesDataDTO? = nil, error: ClientError? = nil) { self.drivesValue = drivesValue; self.error = error }
    func ping() async throws {}
    func cars() async throws -> CarsDataDTO { throw error ?? .notFound }
    func car(carID: Int) async throws -> CarsDataDTO { throw error ?? .notFound }
    func status(carID: Int) async throws -> StatusDataDTO { throw error ?? .notFound }
    func drives(carID: Int, page: Int, show: Int, filter: DateRangeFilter) async throws -> DrivesDataDTO { if let error { throw error }; return drivesValue! }
    func drive(carID: Int, driveID: Int) async throws -> DriveDataDTO { throw error ?? .notFound }
    func charges(carID: Int, page: Int, show: Int, filter: DateRangeFilter) async throws -> ChargesDataDTO { throw error ?? .notFound }
    func charge(carID: Int, chargeID: Int) async throws -> ChargeDataDTO { throw error ?? .notFound }
    func currentCharge(carID: Int) async throws -> ChargeDataDTO { throw error ?? .notFound }
    func batteryHealth(carID: Int) async throws -> BatteryHealthDataDTO { throw error ?? .notFound }
    func updates(carID: Int) async throws -> UpdatesDataDTO { throw error ?? .notFound }
    func globalSettings() async throws -> GlobalSettingsDataDTO { throw error ?? .notFound }
}

private struct TestCredentialStore: CredentialStore {
    func save(_ credentials: StoredCredentials, profileID: UUID) throws {}
    func credentials(profileID: UUID) throws -> StoredCredentials? { nil }
    func delete(profileID: UUID) throws {}
}

private final class CountingStatusTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var requests = 0
    private let liveConnected: Bool

    init(liveConnected: Bool) {
        self.liveConnected = liveConnected
    }

    var requestCount: Int { lock.withLock { requests } }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        lock.withLock { requests += 1 }
        let body = """
        {"data":{"state":{"vehicle_id":1,"state":"asleep","name":"Aurora",
        "battery":{"level":78,"usable_level":78,"range":250.0}}},
        "meta":{"source":"database","live":{"available":\(liveConnected),"connected":\(liveConnected)}}}
        """
        let response = HTTPURLResponse(
            url: request.url!, statusCode: 200, httpVersion: nil, headerFields: WireFixtures.headers(request)
        )!
        return (try WireFixtures.reply(body, path: request.url!.path, status: response.statusCode), response)
    }
}
