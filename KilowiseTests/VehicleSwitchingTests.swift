import SwiftData
import XCTest
@testable import Kilowise

/// Two cars on one account must never borrow each other's figures.
@MainActor
final class VehicleSwitchingTests: XCTestCase {
    private var environment: AppEnvironment!
    private var transport: RoutedTransport!
    private var defaults: UserDefaults!
    private var container: ModelContainer!
    private var profile: ServerProfile!
    private var first: Vehicle!
    private var second: Vehicle!

    private func prepare() throws {
        container = try TestSupport.container()
        transport = RoutedTransport()
        defaults = TestSupport.defaults()
        profile = TestSupport.profile()
        first = TestSupport.vehicle(1, server: profile.id)
        second = TestSupport.vehicle(2, server: profile.id)
        environment = makeEnvironment()
        environment.profiles = [profile]
        environment.selectedProfile = profile
        environment.vehicles = [first, second]
        environment.selectedVehicle = first
    }

    private func makeEnvironment(
        account: MemoryUbiquitousStore? = nil, center: RecordingNotificationCenter = RecordingNotificationCenter()
    ) -> AppEnvironment {
        AppEnvironment(
            container: container,
            keychain: EmptyCredentialStore(),
            transport: transport,
            notifications: TestSupport.notifications(center: center, sharing: defaults),
            userDefaults: defaults,
            ubiquitousStore: account
        )
    }

    private static func state(_ id: Int, level: Int, state: String = "online") -> String {
        """
        {"data":{"state":{"vehicle_id":\(id),"state":"\(state)","battery":{"level":\(level)},
        "security":{"locked":true},"climate":{"inside_temperature":20}}},"meta":{}}
        """
    }

    private func charging(level: Int) throws -> VehicleStatus {
        let json = """
        {"state":"charging","battery_details":{"battery_level":\(level)},
        "charging_details":{"plugged_in":true,"charging_state":"Charging","charger_power":50,"charge_limit_soc":80}}
        """
        return try JSONDecoder.tessalytics.decode(VehicleStatus.self, from: Data(json.utf8))
    }

    // MARK: - Nothing carried across

    func testAChargeInProgressStaysWithItsOwnCar() throws {
        try prepare()
        environment.status = try charging(level: 40)
        environment.applyLiveReadingForTesting(try charging(level: 40))
        environment.liveTelemetry.append(speed: 50, power: 10, level: 40, odometer: 100)
        XCTAssertTrue(environment.isLiveCharging)

        environment.selectVehicle(second)

        XCTAssertFalse(environment.isLiveCharging)
        XCTAssertTrue(environment.liveChargeSession.isEmpty)
        XCTAssertTrue(environment.liveTelemetry.samples.isEmpty)
        XCTAssertNil(environment.status)
        XCTAssertNil(environment.chargeProjection)
    }

    func testOneCarsTotalsAreNeverShownForAnother() async throws {
        try prepare()
        transport.on("/v1/vehicles/1/totals", #"{"data":{"totals":{"driving":{"drives":798,"distance_logged":4323.1}}},"meta":{}}"#)
        transport.on("/drives", #"{"data":{"drives":[]},"meta":{}}"#)
        transport.on("/charges", #"{"data":{"charges":[]},"meta":{}}"#)
        await environment.refreshHistory()
        XCTAssertEqual(environment.fleet.drives.driveCount, 798)

        environment.selectVehicle(second)
        XCTAssertEqual(environment.fleet.drives.driveCount, 0)
        environment.handleBackgroundEntry()
    }

    /// The second car used to wait for the first one's sync and then return,
    /// leaving its own history five minutes away.
    func testSwitchingMidSyncStartsTheNewCarsSyncAtOnce() async throws {
        try prepare()
        transport.on("/drives", #"{"data":{"drives":[]},"meta":{}}"#)
        transport.on("/charges", #"{"data":{"charges":[]},"meta":{}}"#)
        transport.delay("/v1/vehicles/1/drives", by: .seconds(20))

        let firstSync = Task { await environment.refreshHistory() }
        try await eventually { !self.transport.requests(endingWith: "/v1/vehicles/1/drives").isEmpty }
        environment.selectVehicle(second)
        try await eventually { !self.transport.requests(endingWith: "/v1/vehicles/2/charges").isEmpty }
        try await eventually { !self.environment.isSyncingHistory }
        await firstSync.value

        XCTAssertFalse(environment.isOffline, "An abandoned request is not an unreachable server")
        environment.handleBackgroundEntry()
    }

    /// Every page used to key on the number alone, and both of these are car 1:
    /// the demo's drives stayed on screen under the owner's own car.
    func testCarOneOfTheDemoIsNotCarOneOfTheServer() throws {
        try prepare()
        let model = { InsightsModel.key(self.environment, period: .month).car }
        let own = environment.selectedCar
        XCTAssertEqual(model(), own)
        environment.enterDemoForTesting(twoCars: false, charging: false)
        XCTAssertEqual(environment.selectedVehicle?.id, first.id)
        XCTAssertNotEqual(environment.selectedCar, own)
        XCTAssertNotEqual(model(), own)
    }

    func testInsightsForgetACarThatIsGone() async throws {
        try prepare()
        let model = InsightsModel()
        await model.load(environment: environment, context: container.mainContext, period: .month)
        XCTAssertNotNil(model.snapshot)
        environment.selectedVehicle = nil
        await model.load(environment: environment, context: container.mainContext, period: .month)
        XCTAssertNil(model.snapshot)
    }

    // MARK: - The first sync

    private func draft(named name: String = "Garage") -> ProfileDraft {
        var draft = ProfileDraft()
        draft.name = name
        draft.serverURL = TestSupport.baseURL.absoluteString
        draft.authenticationMethod = .none
        return draft
    }

    private func answerFirstSync() {
        transport.on("/v1/vehicles", #"{"data":{"vehicles":[{"id":1,"name":"Nova"},{"id":2,"name":"Luna"}]},"meta":{}}"#)
        transport.on("/drives", #"{"data":{"drives":[]},"meta":{}}"#)
        transport.on("/charges", #"{"data":{"charges":[]},"meta":{}}"#)
        for id in [1, 2] { transport.on("/v1/vehicles/\(id)/state", Self.state(id, level: 60)) }
        transport.delay("/v1/vehicles/1/drives", by: .milliseconds(600))
    }

    func testAPullAfterSkippingJoinsTheFirstSync() async throws {
        try prepare()
        answerFirstSync()
        let saving = Task { try await environment.saveProfile(draft()) }
        try await eventually { !self.transport.requests(endingWith: "/v1/vehicles/1/drives").isEmpty }
        environment.finishPreparing()
        XCTAssertTrue(environment.isSyncingHistory)
        await environment.refreshHistory()
        XCTAssertEqual(transport.requests(endingWith: "/v1/vehicles/1/drives").count, 1)
        try await saving.value
        environment.handleBackgroundEntry()
    }

    func testChangingCarsAfterSkippingLeavesTheFirstSyncBehind() async throws {
        try prepare()
        answerFirstSync()
        transport.delay("/v1/vehicles/2/drives", by: .milliseconds(1_200))
        let saving = Task { try await environment.saveProfile(draft()) }
        try await eventually { !self.transport.requests(endingWith: "/v1/vehicles/1/drives").isEmpty }
        environment.finishPreparing()
        environment.selectVehicle(try XCTUnwrap(environment.vehicles.first { $0.id == 2 }))
        try await saving.value
        XCTAssertEqual(environment.phase, .ready)
        XCTAssertEqual(environment.selectedVehicle?.id, 2)
        XCTAssertFalse(environment.isOffline, "An abandoned sync is not an unreachable server")
        XCTAssertTrue(transport.requests(endingWith: "/v1/vehicles/1/totals").isEmpty, "Given up on, not carried through")
        environment.handleBackgroundEntry()
    }

    // MARK: - Remembering the choice

    func testTheChosenCarIsStillChosenNextTime() async throws {
        try prepare()
        let context = container.mainContext
        context.insert(ServerProfileRecord(profile: profile, isSelected: true))
        context.insert(VehicleRecord(vehicle: first))
        context.insert(VehicleRecord(vehicle: second))
        try context.save()
        environment.selectVehicle(second)
        environment.handleBackgroundEntry()

        transport.goOffline()
        let relaunched = makeEnvironment()
        await relaunched.start()
        XCTAssertEqual(relaunched.selectedVehicle?.id, 2)
        relaunched.handleBackgroundEntry()
    }

    func testTheChosenServerIsStillChosenNextTime() async throws {
        try prepare()
        let other = ServerProfile(
            id: UUID(), name: "Second", baseURL: TestSupport.baseURL, authenticationMethod: .none, allowsLocalHTTP: false
        )
        let context = container.mainContext
        context.insert(ServerProfileRecord(profile: profile, isSelected: true))
        context.insert(ServerProfileRecord(profile: other, isSelected: false))
        try context.save()
        transport.goOffline()
        environment.status = try charging(level: 40)
        await environment.selectProfile(other)
        XCTAssertNil(environment.status, "The other server's car is not this one's")
        environment.handleBackgroundEntry()

        let relaunched = makeEnvironment()
        await relaunched.start()
        XCTAssertEqual(relaunched.selectedProfile?.id, other.id)
        relaunched.handleBackgroundEntry()
    }

    // MARK: - The cars not on screen

    func testOtherCarsAreReadWithoutDisturbingTheOneOnScreen() async throws {
        try prepare()
        environment.status = try charging(level: 40)
        transport.on("/v1/vehicles/2/state", Self.state(2, level: 63))

        await environment.refreshOtherVehicles()

        XCTAssertEqual(environment.otherVehicleStatuses[2]?.status.batteryDetails?.batteryLevel, 63)
        XCTAssertEqual(environment.status?.batteryDetails?.batteryLevel, 40)
        XCTAssertTrue(transport.requests(endingWith: "/v1/vehicles/1/state").isEmpty)

        // Written down, so switching to it has something to show at once.
        environment.selectVehicle(second)
        XCTAssertEqual(environment.status?.batteryDetails?.batteryLevel, 63)
        environment.handleBackgroundEntry()
    }

    func testAFailedReadKeepsTheOldOneAndItsTime() async throws {
        try prepare()
        transport.on("/v1/vehicles/2/state", Self.state(2, level: 63))
        await environment.refreshOtherVehicles()
        let read = try XCTUnwrap(environment.otherVehicleStatuses[2]?.fetchedAt)

        transport.goOffline()
        await environment.refreshOtherVehicles(ifOlderThan: 0)

        XCTAssertEqual(environment.otherVehicleStatuses[2]?.status.batteryDetails?.batteryLevel, 63)
        XCTAssertEqual(environment.otherVehicleStatuses[2]?.fetchedAt, read)
        XCTAssertFalse(environment.isOffline, "The car on screen did not fail")
    }

    func testARecentReadIsNotRepeated() async throws {
        try prepare()
        transport.on("/v1/vehicles/2/state", Self.state(2, level: 63))
        await environment.refreshOtherVehicles()
        await environment.refreshOtherVehicles()
        XCTAssertEqual(transport.requests(endingWith: "/v1/vehicles/2/state").count, 1)
    }

    // MARK: - Leaving nothing behind

    func testStartingOverAlsoForgetsTheDrivenPath() async throws {
        try prepare()
        let context = container.mainContext
        context.insert(TrackRecord(
            serverID: profile.id, carID: 1,
            segments: [[CoordinateDTO(latitude: 1, longitude: 1), CoordinateDTO(latitude: 2, longitude: 2)]],
            coversUntil: .now
        ))
        try context.save()
        await environment.eraseEverything()
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<TrackRecord>()), 0)
    }

    /// The account's list was never told, so the next launch brought it back.
    func testADeletedServerStaysDeleted() async throws {
        try prepare()
        let account = MemoryUbiquitousStore()
        let context = container.mainContext
        context.insert(ServerProfileRecord(profile: profile, isSelected: true))
        try context.save()
        transport.goOffline()
        let environment = makeEnvironment(account: account)
        environment.publishSyncedProfiles()
        try environment.renameProfile(profile, to: "Cabin")
        XCTAssertEqual(ServerProfileSync.read(from: account).map(\.name), ["Cabin"])

        try await environment.deleteProfile(profile)
        XCTAssertEqual(ServerProfileSync.read(from: account).count, 0)
        let relaunched = makeEnvironment(account: account)
        await relaunched.start()
        XCTAssertEqual(relaunched.phase, .onboarding)
        XCTAssertTrue(relaunched.profiles.isEmpty)
    }

    /// The real store, which every other test stands in for. Writing to it called
    /// itself until the stack ran out. Without an Apple Account it keeps nothing,
    /// so coming back at all is what is being tested.
    func testWritingToTheAccountsOwnStoreReturns() {
        let store: any UbiquitousStore = NSUbiquitousKeyValueStore()
        store.set(Data("x".utf8), forKey: "tests.write")
        store.set(nil, forKey: "tests.write")
        XCTAssertNil(store.data(forKey: "tests.write"))
    }

    func testStartingOverTakesEveryServerOffTheAccount() async throws {
        try prepare()
        let account = MemoryUbiquitousStore()
        container.mainContext.insert(ServerProfileRecord(profile: profile, isSelected: true))
        try container.mainContext.save()
        let environment = makeEnvironment(account: account)
        environment.publishSyncedProfiles()
        await environment.eraseEverything()
        XCTAssertEqual(ServerProfileSync.read(from: account).count, 0)
    }

    func testADeletedServersRemindersGoWithIt() async throws {
        try prepare()
        let center = RecordingNotificationCenter()
        let gone = VehicleNotificationScope(serverID: profile.id, carID: 2).identifier("charge-complete")
        let kept = VehicleNotificationScope(serverID: UUID(), carID: 2).identifier("charge-complete")
        for id in [gone, kept] {
            try await center.add(.init(id: id, title: "", body: "", delay: 60, fingerprint: ""))
        }
        container.mainContext.insert(ServerProfileRecord(profile: profile, isSelected: false))
        container.mainContext.insert(VehicleRecord(vehicle: second))
        try container.mainContext.save()
        let environment = makeEnvironment(center: center)
        try await environment.deleteProfile(profile)
        XCTAssertEqual(center.pending, [kept])
        await environment.eraseEverything()
        XCTAssertEqual(center.pending, [])
    }

    // MARK: - Demo

    func testTheTwoCarDemoSwitchesBothWays() throws {
        try prepare()
        environment.enterDemoForTesting(twoCars: true, charging: true)
        XCTAssertEqual(environment.vehicles.count, 2)
        XCTAssertTrue(environment.isLiveCharging)
        let level = environment.status?.batteryDetails?.batteryLevel

        environment.selectVehicle(environment.vehicles[1])
        XCTAssertFalse(environment.isLiveCharging)
        XCTAssertNotNil(environment.status)
        XCTAssertNotEqual(environment.status?.batteryDetails?.batteryLevel, level)

        environment.selectVehicle(environment.vehicles[0])
        XCTAssertTrue(environment.isLiveCharging)
        XCTAssertEqual(environment.status?.batteryDetails?.batteryLevel, level)
    }

    private func eventually(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertTrue(condition())
    }
}
