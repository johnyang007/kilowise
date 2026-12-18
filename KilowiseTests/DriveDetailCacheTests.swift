import SwiftData
import XCTest
@testable import Kilowise

/// A drive's detail is the largest thing the app downloads. Each one fetched is
/// kept, so it is fetched once.
@MainActor
final class DriveDetailCacheTests: XCTestCase {
    private let server = UUID()
    /// Held for the test: a context outlived by its container crashes on use.
    private var container: ModelContainer!

    override func setUpWithError() throws {
        container = try TestSupport.container()
    }

    override func tearDown() {
        container = nil
    }

    func testAFetchedDriveIsKeptSoOpeningItNeedsNoServer() async throws {
        let repository = DriveRepository(context: container.mainContext)
        let api = DetailAPI(ended: [7])
        _ = try await repository.fetchAndKeep(client: api, serverID: server, carID: 1, driveID: 7)

        let offline = DetailAPI(ended: [], isDown: true)
        let opened = try await repository.detail(client: offline, serverID: server, carID: 1, driveID: 7)
        XCTAssertEqual(opened.drive.driveId, 7)
        XCTAssertEqual(opened.drive.driveDetails.count, 2)
        XCTAssertEqual(offline.asked, [])
    }

    /// Still being driven: what is kept now would be missing the rest of it.
    func testADriveInProgressIsNotKept() async throws {
        let repository = DriveRepository(context: container.mainContext)
        _ = try await repository.fetchAndKeep(client: DetailAPI(ended: []), serverID: server, carID: 1, driveID: 3)
        XCTAssertNil(repository.cachedDetailPayload(serverID: server, carID: 1, driveID: 3))
    }

    func testKeepingTheSameDriveTwiceLeavesOneCopy() async throws {
        let context = container.mainContext
        let repository = DriveRepository(context: context)
        let api = DetailAPI(ended: [7])
        _ = try await repository.fetchAndKeep(client: api, serverID: server, carID: 1, driveID: 7)
        _ = try await repository.fetchAndKeep(client: api, serverID: server, carID: 1, driveID: 7)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<DetailCacheRecord>()), 1)
    }

    /// Newest first, ended only, and nothing already here.
    func testTheRecentDrivesAreFetchedAheadOfBeingOpened() async throws {
        let repository = DriveRepository(context: container.mainContext)
        let api = DetailAPI(ended: Array(1...13), listed: Array(1...14))
        _ = try await repository.refresh(client: api, serverID: server, carID: 1, page: 1, filter: .init())
        _ = try await repository.fetchAndKeep(client: api, serverID: server, carID: 1, driveID: 13)
        api.forget()

        let kept = await repository.prefetchRecent(client: api, serverID: server, carID: 1, limit: 4)
        XCTAssertEqual(kept, 4)
        XCTAssertEqual(api.asked, [12, 11, 10, 9])
        XCTAssertNotNil(repository.cachedDetailPayload(serverID: server, carID: 1, driveID: 9))

        api.forget()
        _ = await repository.prefetchRecent(client: api, serverID: server, carID: 1, limit: 4)
        XCTAssertEqual(api.asked, [8, 7, 6, 5], "What was kept is not asked for again")
    }

    /// An unreachable server is asked once, not once per drive.
    func testAFailureStopsTheRest() async throws {
        let repository = DriveRepository(context: container.mainContext)
        let api = DetailAPI(ended: Array(1...5), listed: Array(1...5))
        _ = try await repository.refresh(client: api, serverID: server, carID: 1, page: 1, filter: .init())
        api.goDown()
        api.forget()
        let kept = await repository.prefetchRecent(client: api, serverID: server, carID: 1, limit: 4)
        XCTAssertEqual(kept, 0)
        XCTAssertEqual(api.asked, [5])
    }

    /// The wiring: a finished sync goes on to fetch the newest drives, and a
    /// row's route drawn from a fetched drive keeps it too.
    func testASyncFetchesTheNewestDrivesAhead() async throws {
        let defaults = TestSupport.defaults()
        let transport = RoutedTransport()
        let environment = AppEnvironment(
            container: container,
            keychain: EmptyCredentialStore(),
            transport: transport,
            notifications: TestSupport.notifications(center: RecordingNotificationCenter(), sharing: defaults),
            userDefaults: defaults
        )
        let profile = TestSupport.profile()
        environment.selectedProfile = profile
        environment.selectedVehicle = TestSupport.vehicle(1, server: profile.id)
        let drives = (1...22).map { id in
            #"{"id":\#(id),"start_date":"2026-08-\#(String(format: "%02d", id))T10:00:00Z","end_date":"2026-08-\#(String(format: "%02d", id))T10:30:00Z","distance":5}"#
        }
        transport.on("/v1/vehicles/1/drives", #"{"data":{"drives":[\#(drives.reversed().joined(separator: ","))]},"meta":{}}"#)
        transport.on("/v1/vehicles/1/charges", #"{"data":{"charges":[]},"meta":{}}"#)
        for id in 1...22 {
            transport.on("/v1/vehicles/1/drives/\(id)", """
            {"data":{"drive":{"id":\(id),"start_date":"2026-08-01T10:00:00Z","end_date":"2026-08-01T10:30:00Z",
            "samples":[{"date":"2026-08-01T10:00:00Z","latitude":1,"longitude":1}]}},"meta":{}}
            """)
        }

        await environment.refreshHistory()
        await environment.finishDetailPrefetch()

        let fetched = transport.requests.compactMap { request -> Int? in
            let parts = (request.url?.path ?? "").split(separator: "/")
            guard parts.count == 5, parts[3] == "drives" else { return nil }
            return Int(parts[4])
        }
        // No `/v1` here, so the server is not known to batch: one at a time.
        XCTAssertEqual(fetched, Array((3...22).reversed()), "The twenty newest, newest first")
        XCTAssertTrue(transport.requests.allSatisfy { request in
            !(request.url?.path ?? "").hasPrefix("/v1/vehicles/1/drives/")
                || request.url?.query?.contains("detail=sampled") == true
        }, "Sampled, ahead of being opened")
        let repository = DriveRepository(context: container.mainContext)
        XCTAssertNotNil(repository.cachedDetailPayload(serverID: profile.id, carID: 1, driveID: 22))
        XCTAssertNil(repository.cachedDetailPayload(serverID: profile.id, carID: 1, driveID: 2))
    }

    func testDemoModeFetchesNothingAhead() async throws {
        let defaults = TestSupport.defaults()
        let transport = RoutedTransport()
        let environment = AppEnvironment(
            container: container, keychain: EmptyCredentialStore(), transport: transport,
            notifications: TestSupport.notifications(center: RecordingNotificationCenter(), sharing: defaults),
            userDefaults: defaults
        )
        environment.enterDemoMode()
        await environment.refreshHistory()
        await environment.finishDetailPrefetch()
        XCTAssertEqual(transport.requests.count, 0)
    }
}

/// Lists the given drives, and answers for each one's detail with two samples.
private final class DetailAPI: VehicleDataAPI, @unchecked Sendable {
    private let lock = NSLock()
    private let ended: Set<Int>
    private let listed: [Int]
    private var isDown: Bool
    private var recorded: [Int] = []

    init(ended: [Int], listed: [Int] = [], isDown: Bool = false) {
        self.ended = Set(ended)
        self.listed = listed
        self.isDown = isDown
    }

    var asked: [Int] { lock.withLock { recorded } }
    func forget() { lock.withLock { recorded = [] } }
    func goDown() { lock.withLock { isDown = true } }

    private static func date(_ id: Int, minute: Int) -> String {
        String(format: "2026-08-%02dT10:%02d:00Z", id, minute)
    }

    func drives(carID: Int, page: Int, show: Int, filter: DateRangeFilter) async throws -> DrivesDataDTO {
        let drives = listed.reversed().map { id in
            #"{"drive_id":\#(id),"start_date":"\#(Self.date(id, minute: 0))","end_date":\#(ended.contains(id) ? "\"\(Self.date(id, minute: 30))\"" : "null"),"odometer_details":{}}"#
        }
        let json = #"{"car":{"car_id":\#(carID)},"drives":[\#(drives.joined(separator: ","))]}"#
        return try JSONDecoder.tessalytics.decode(DrivesDataDTO.self, from: Data(json.utf8))
    }

    func drive(carID: Int, driveID: Int) async throws -> DriveDataDTO {
        let down = lock.withLock { recorded.append(driveID); return isDown }
        if down { throw ClientError.transport }
        let end = ended.contains(driveID) ? "\"\(Self.date(driveID, minute: 30))\"" : "null"
        let json = #"""
        {"car":{"car_id":\#(carID)},"drive":{"drive_id":\#(driveID),"start_date":"\#(Self.date(driveID, minute: 0))","end_date":\#(end),
         "drive_details":[{"detail_id":1,"latitude":1,"longitude":1},{"detail_id":2,"latitude":2,"longitude":2}]}}
        """#
        return try JSONDecoder.tessalytics.decode(DriveDataDTO.self, from: Data(json.utf8))
    }

    func ping() async throws {}
    func cars() async throws -> CarsDataDTO { throw ClientError.notFound }
    func car(carID: Int) async throws -> CarsDataDTO { throw ClientError.notFound }
    func status(carID: Int) async throws -> StatusDataDTO { throw ClientError.notFound }
    func charges(carID: Int, page: Int, show: Int, filter: DateRangeFilter) async throws -> ChargesDataDTO { throw ClientError.notFound }
    func charge(carID: Int, chargeID: Int) async throws -> ChargeDataDTO { throw ClientError.notFound }
    func currentCharge(carID: Int) async throws -> ChargeDataDTO { throw ClientError.notFound }
    func batteryHealth(carID: Int) async throws -> BatteryHealthDataDTO { throw ClientError.notFound }
    func updates(carID: Int) async throws -> UpdatesDataDTO { throw ClientError.notFound }
    func globalSettings() async throws -> GlobalSettingsDataDTO { throw ClientError.notFound }
}
