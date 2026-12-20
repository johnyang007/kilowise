import SwiftData
import XCTest
@testable import Kilowise

/// Sampled drives for the page, every sample for the full-screen map, and many
/// drives in one request where the server can.
final class DriveDetailClientTests: XCTestCase {
    private let baseURL = URL(string: "https://sampling.invalid")!

    private func client(_ transport: RoutedTransport, support: DriveDetailSupport = DriveDetailSupport()) -> KilowiseServerClient {
        KilowiseServerClient(baseURL: baseURL, authentication: .bearer("token"), transport: transport, driveDetailSupport: support)
    }

    private static func drive(_ id: Int) -> String {
        #"{"id":\#(id),"start_date":"2026-08-01T10:00:00Z","end_date":"2026-08-01T10:30:00Z","elevation":{"ascent":42,"descent":17},"samples":[{"date":"2026-08-01T10:00:00Z","latitude":1,"longitude":1}]}"#
    }

    private static let batching = #"{"data":{"service":"Kilowise Server","capabilities":{"drive_detail":{"modes":["full","sampled"],"batch_limit":2}}}}"#

    private func query(_ request: URLRequest, _ name: String) -> String? {
        URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
    }

    func testASampledDriveSaysSo() async throws {
        let transport = RoutedTransport()
        transport.on("/v2/vehicles/1/drives/7", #"{"data":{"drive":\#(Self.drive(7))},"meta":{"detail":{"mode":"sampled","total":10,"returned":1}}}"#)
        let result = try await client(transport).drive(carID: 1, driveID: 7, detail: .sampled)
        XCTAssertTrue(result.isSampled)
        XCTAssertEqual(result.drive.ascent, 42)
        XCTAssertEqual(query(transport.requests[0], "detail"), "sampled")
    }

    /// An older server ignores `detail` and sends everything, saying nothing.
    func testAServerThatCannotSampleSendsTheFullDrive() async throws {
        let transport = RoutedTransport()
        transport.on("/v2/vehicles/1/drives/7", #"{"data":{"drive":\#(Self.drive(7))},"meta":{}}"#)
        let result = try await client(transport).drive(carID: 1, driveID: 7, detail: .sampled)
        XCTAssertFalse(result.isSampled)
    }

    func testDrivesAreAskedForInBatchesOfWhatTheServerAllows() async throws {
        let transport = RoutedTransport()
        transport.on("/v2", Self.batching)
        transport.on("/v2/vehicles/1/drives/details") { request in
            let ids = (URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?
                .first { $0.name == "ids" }?.value ?? "").split(separator: ",").compactMap { Int($0) }
            let drives = ids.filter { $0 != 4 }.map(Self.drive).joined(separator: ",")
            return #"{"data":{"drives":[\#(drives)]},"meta":{"detail":{"mode":"sampled"},"missing":[]}}"#
        }
        let api = client(transport)

        let results = try await api.drives(carID: 1, ids: [9, 4, 9, 3, 2], detail: .sampled)

        XCTAssertEqual(results.map(\.drive.driveId), [9, 3, 2], "Repeats once, missing left out, order kept")
        XCTAssertTrue(results.allSatisfy(\.isSampled))
        let batches = transport.requests(endingWith: "/drives/details")
        XCTAssertEqual(batches.compactMap { query($0, "ids") }, ["9,4", "3,2"])
        XCTAssertEqual(batches.compactMap { query($0, "detail") }, ["sampled", "sampled"])

        _ = try await api.drives(carID: 1, ids: [5], detail: .sampled)
        XCTAssertEqual(transport.requests(endingWith: "/v2").count, 1, "The server is asked what it can do once")
    }

    func testWithoutBatchingEachDriveIsAskedForAlone() async throws {
        let transport = RoutedTransport()
        transport.on("/v2", #"{"data":{"service":"Kilowise Server","capabilities":{}}}"#)
        for id in [3, 2] {
            transport.on("/v2/vehicles/1/drives/\(id)", #"{"data":{"drive":\#(Self.drive(id))},"meta":{}}"#)
        }
        let results = try await client(transport).drives(carID: 1, ids: [3, 2], detail: .sampled)
        XCTAssertEqual(results.map(\.drive.driveId), [3, 2])
        XCTAssertTrue(transport.requests(endingWith: "/drives/details").isEmpty)
    }

    /// Unknown is not "cannot": a failed probe is asked again next time.
    func testAFailedProbeFallsBackAndIsNotRemembered() async throws {
        let transport = RoutedTransport()
        transport.on("/v2/vehicles/1/drives/3", #"{"data":{"drive":\#(Self.drive(3))},"meta":{}}"#)
        let support = DriveDetailSupport()
        let api = client(transport, support: support)
        let results = try await api.drives(carID: 1, ids: [3], detail: .sampled)
        XCTAssertEqual(results.map(\.drive.driveId), [3])

        transport.on("/v2", Self.batching)
        transport.on("/v2/vehicles/1/drives/details", #"{"data":{"drives":[\#(Self.drive(3))]},"meta":{}}"#)
        _ = try await api.drives(carID: 1, ids: [3], detail: .sampled)
        XCTAssertEqual(transport.requests(endingWith: "/drives/details").count, 1)
    }

    func testTheServersClimbIsPreferredToTheSamples() throws {
        let json = #"{"drive_id":1,"ascent":42,"descent":17,"drive_details":[{"detail_id":1,"latitude":1,"longitude":1,"elevation":10},{"detail_id":2,"latitude":1,"longitude":1,"elevation":30}]}"#
        let detail = try JSONDecoder.kilowise.decode(DriveDetailDTO.self, from: Data(json.utf8))
        XCTAssertEqual(DriveFigures(detail).climbed, 42)
        XCTAssertEqual(DriveFigures(detail).descended, 17)

        let kept = #"{"drive_id":1,"drive_details":[{"detail_id":1,"latitude":1,"longitude":1,"elevation":10},{"detail_id":2,"latitude":1,"longitude":1,"elevation":30}]}"#
        let older = try JSONDecoder.kilowise.decode(DriveDetailDTO.self, from: Data(kept.utf8))
        XCTAssertEqual(DriveFigures(older).climbed, 20, "A drive kept before the server's figure existed")
    }
}

@MainActor
final class DriveDetailKeepingTests: XCTestCase {
    private let server = UUID()
    private var container: ModelContainer!

    override func setUpWithError() throws { container = try TestSupport.container() }
    override func tearDown() { container = nil }

    func testASampledDriveIsKeptAndOpensWithoutTheServer() async throws {
        let repository = DriveRepository(context: container.mainContext)
        let api = ModeAPI()
        _ = try await repository.fetchAndKeep(client: api, serverID: server, carID: 1, driveID: 7)
        XCTAssertEqual(api.asked.map(\.mode), [.sampled], "The page asks for the sampled drive")

        let opened = try await repository.detail(client: ModeAPI(isDown: true), serverID: server, carID: 1, driveID: 7)
        XCTAssertTrue(opened.isSampled)
        XCTAssertEqual(opened.drive.driveDetails.count, 1)
    }

    func testLegacySampleRefreshIsLazyRetriesOfflineAndRunsOnce() async throws {
        let context = container.mainContext
        let repository = DriveRepository(context: context)
        let payload = try LocalProtobuf.encode(ModeAPI.detail(7, samples: 2), sampled: true)
        context.insert(DetailCacheRecord(
            key: DriveRecord.key(serverID: server, carID: 1, id: 7), serverID: server, carID: 1,
            kind: "drive", backendID: 7, payload: payload, completed: true, isSampled: true
        ))
        try context.save()
        let offline = ModeAPI(isDown: true)
        let cached = try await repository.detail(client: offline, serverID: server, carID: 1, driveID: 7)
        XCTAssertTrue(offline.asked.isEmpty)
        XCTAssertEqual(cached.drive.driveDetails.count, 2)
        do {
            _ = try await repository.refreshLegacySample(client: offline, serverID: server, carID: 1, driveID: 7)
            XCTFail("Expected a transport error")
        } catch ClientError.transport {}
        XCTAssertEqual(repository.cachedDetailPayload(serverID: server, carID: 1, driveID: 7), payload)

        let online = ModeAPI()
        let fresh = try await repository.refreshLegacySample(client: online, serverID: server, carID: 1, driveID: 7)
        XCTAssertEqual(fresh?.drive.driveDetails.count, 1)
        let second = try await repository.refreshLegacySample(client: online, serverID: server, carID: 1, driveID: 7)
        XCTAssertNil(second)
        XCTAssertEqual(online.asked.map(\.mode), [.sampled])
        let reopened = try await repository.detail(client: offline, serverID: server, carID: 1, driveID: 7)
        XCTAssertTrue(reopened.isSampled)
        XCTAssertEqual(reopened.drive.driveDetails.count, 1)
    }

    func testTheFullDriveReplacesTheSampledOne() async throws {
        let context = container.mainContext
        let repository = DriveRepository(context: context)
        let api = ModeAPI()
        _ = try await repository.fetchAndKeep(client: api, serverID: server, carID: 1, driveID: 7)
        let full = try await repository.fullDetail(client: api, serverID: server, carID: 1, driveID: 7)
        XCTAssertFalse(full.isSampled)
        XCTAssertEqual(full.drive.driveDetails.count, 3)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<DetailCacheRecord>()), 1)

        let offline = ModeAPI(isDown: true)
        let reopened = try await repository.detail(client: offline, serverID: server, carID: 1, driveID: 7)
        XCTAssertFalse(reopened.isSampled)
        XCTAssertEqual(reopened.drive.driveDetails.count, 3)
        let again = try await repository.fullDetail(client: offline, serverID: server, carID: 1, driveID: 7)
        XCTAssertEqual(again.drive.driveDetails.count, 3)
        XCTAssertTrue(offline.asked.isEmpty, "Kept in full: nothing more to fetch")
    }

    func testAFullDriveIsNeverReplacedBySampledOne() async throws {
        let repository = DriveRepository(context: container.mainContext)
        let api = ModeAPI()
        _ = try await repository.fetchAndKeep(client: api, serverID: server, carID: 1, driveID: 7, detail: .full)
        _ = try await repository.fetchAndKeep(client: api, serverID: server, carID: 1, driveID: 7, detail: .sampled)
        let opened = try await repository.detail(client: ModeAPI(isDown: true), serverID: server, carID: 1, driveID: 7)
        XCTAssertFalse(opened.isSampled)
        XCTAssertEqual(opened.drive.driveDetails.count, 3)
    }

    func testBatchCachePreservesTheOriginalBytesAndRejectsAnotherDrive() async throws {
        let repository = DriveRepository(context: container.mainContext)
        var payload = try LocalProtobuf.encode(ModeAPI.detail(7, samples: 3), sampled: true)
        // Unknown field 1000 would be lost in a round trip through app models.
        payload.append(contentsOf: [0xC0, 0x3E, 0x01])
        let result = try ProtobufResponse(payload).drive(expectedID: 7)
        XCTAssertThrowsError(try ProtobufResponse(payload).drive(expectedID: 8))
        XCTAssertThrowsError(try ProtobufResponse(Data(#"{"driveId":7}"#.utf8)))
        _ = await repository.keepBatch([result], serverID: server, carID: 1)
        XCTAssertEqual(repository.cachedDetailPayload(serverID: server, carID: 1, driveID: 7), payload)
    }

    func testFullProtobufPayloadIsAvailableOffline() async throws {
        let context = container.mainContext
        let payload = try LocalProtobuf.encode(ModeAPI.detail(7, samples: 3))
        context.insert(DetailCacheRecord(
            key: DriveRecord.key(serverID: server, carID: 1, id: 7), serverID: server, carID: 1,
            kind: "drive", backendID: 7, payload: payload, completed: true
        ))
        try context.save()
        let offline = ModeAPI(isDown: true)
        let full = try await DriveRepository(context: context).fullDetail(client: offline, serverID: server, carID: 1, driveID: 7)
        XCTAssertEqual(full.drive.driveDetails.count, 3)
        XCTAssertTrue(offline.asked.isEmpty)
    }

    func testPrefetchingAsksForTheMissingDrivesTogether() async throws {
        let repository = DriveRepository(context: container.mainContext)
        let api = ModeAPI(listed: Array(1...6))
        _ = try await repository.refresh(client: api, serverID: server, carID: 1, page: 1, filter: .init())
        _ = try await repository.fetchAndKeep(client: api, serverID: server, carID: 1, driveID: 5)
        api.forget()

        let kept = await repository.prefetchRecent(client: api, serverID: server, carID: 1, limit: 3)

        XCTAssertEqual(kept, 3)
        XCTAssertEqual(api.batches, [[6, 4, 3]])
        XCTAssertTrue(api.asked.allSatisfy { $0.mode == .sampled })
    }

    func testTheListedFiguresAreThereBeforeTheSamples() async throws {
        let repository = DriveRepository(context: container.mainContext)
        let api = ModeAPI(listed: [4])
        _ = try await repository.refresh(client: api, serverID: server, carID: 1, page: 1, filter: .init())
        let record = try XCTUnwrap(repository.record(serverID: server, carID: 1, driveID: 4))
        XCTAssertEqual(record.distance, 12.5)
        XCTAssertNil(repository.record(serverID: server, carID: 1, driveID: 5))
    }
}

/// Answers sampled requests with one sample and full ones with three, and can batch.
private final class ModeAPI: VehicleDataAPI, @unchecked Sendable {
    struct Asked: Equatable { let id: Int; let mode: DriveDetailMode }

    private let lock = NSLock()
    private let isDown: Bool
    private let listed: [Int]
    private var recorded: [Asked] = []
    private var recordedBatches: [[Int]] = []

    init(listed: [Int] = [], isDown: Bool = false) {
        self.listed = listed
        self.isDown = isDown
    }

    var asked: [Asked] { lock.withLock { recorded } }
    var batches: [[Int]] { lock.withLock { recordedBatches } }
    func forget() { lock.withLock { recorded = []; recordedBatches = [] } }

    static func detail(_ id: Int, samples: Int) -> DriveDetailDTO {
        DriveDetailDTO(
            driveId: id, startDate: FlexibleDate(Date(timeIntervalSince1970: 1_000)),
            endDate: FlexibleDate(Date(timeIntervalSince1970: 2_000)), startAddress: nil, endAddress: nil,
            odometerDetails: nil, durationMin: 10, durationStr: nil, speedMax: nil, speedAvg: nil,
            energyConsumedNet: nil, consumptionNet: nil,
            driveDetails: (0..<samples).map {
                DrivePointDTO(detailId: $0, date: nil, latitude: 1, longitude: Double($0), speed: nil, power: nil,
                              odometer: nil, batteryLevel: nil, elevation: nil, climateInfo: nil)
            }
        )
    }

    func drive(carID: Int, driveID: Int, detail: DriveDetailMode) async throws -> DriveDetailResult {
        lock.withLock { recorded.append(Asked(id: driveID, mode: detail)) }
        if isDown { throw ClientError.transport }
        return DriveDetailResult(drive: Self.detail(driveID, samples: detail == .sampled ? 1 : 3), isSampled: detail == .sampled)
    }

    func drives(carID: Int, ids: [Int], detail: DriveDetailMode) async throws -> [DriveDetailResult] {
        lock.withLock { recordedBatches.append(ids) }
        var results: [DriveDetailResult] = []
        for id in ids { results.append(try await drive(carID: carID, driveID: id, detail: detail)) }
        return results
    }

    func drive(carID: Int, driveID: Int) async throws -> DriveDataDTO { throw ClientError.notFound }

    func drives(carID: Int, page: Int, show: Int, filter: DateRangeFilter) async throws -> DrivesDataDTO {
        let drives = listed.reversed().map { id in
            #"{"drive_id":\#(id),"start_date":"2026-08-0\#(id)T10:00:00Z","end_date":"2026-08-0\#(id)T10:30:00Z","odometer_details":{"odometer_distance":12.5}}"#
        }
        let json = #"{"car":{"car_id":\#(carID)},"drives":[\#(drives.joined(separator: ","))]}"#
        return try JSONDecoder.kilowise.decode(DrivesDataDTO.self, from: Data(json.utf8))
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
