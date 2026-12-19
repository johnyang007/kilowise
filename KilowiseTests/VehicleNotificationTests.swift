import SwiftData
import XCTest
@testable import Kilowise

@MainActor
final class VehicleNotificationTests: XCTestCase {
    private let everything = IntelligenceNotificationPreferences(
        enabled: true, lowBattery: true, chargeComplete: true, anomalies: true, softwareUpdates: true, lowBatteryThreshold: 20
    )

    private func status(level: Int, charging: Bool) throws -> VehicleStatus {
        let json = """
        {"state":"\(charging ? "charging" : "online")",
        "battery_details":{"battery_level":\(level)},
        "charging_details":{"plugged_in":\(charging),"charging_state":"\(charging ? "Charging" : "Disconnected")",
        "time_to_full_charge":\(charging ? "1.5" : "null"),"charge_limit_soc":80}}
        """
        return try JSONDecoder.kilowise.decode(VehicleStatus.self, from: Data(json.utf8))
    }

    func testLookingAtASecondCarLeavesTheFirstOnesReminderAlone() async throws {
        let center = RecordingNotificationCenter()
        let service = TestSupport.notifications(center: center, sharing: TestSupport.defaults())
        let server = UUID()
        let first = VehicleNotificationScope(serverID: server, carID: 1)
        let second = VehicleNotificationScope(serverID: server, carID: 2)

        await service.updateStatusNotifications(
            status: try status(level: 45, charging: true), scope: first, vehicleName: "Nova", preferences: everything
        )
        XCTAssertTrue(first.identifier("charge-complete").hasPrefix("kilowise."))
        XCTAssertEqual(center.pending, [first.identifier("charge-complete")])

        await service.updateStatusNotifications(
            status: try status(level: 60, charging: false), scope: second, vehicleName: "Luna", preferences: everything
        )
        XCTAssertEqual(center.pending, [first.identifier("charge-complete")])

        // Its own news still replaces it: the car was unplugged.
        await service.updateStatusNotifications(
            status: try status(level: 60, charging: false), scope: first, vehicleName: "Nova", preferences: everything
        )
        XCTAssertEqual(center.pending, [])
    }

    /// Turned off while the car was charging, the reminder still fired hours later.
    func testTurningAlertsOffCancelsWhatIsWaiting() async throws {
        let center = RecordingNotificationCenter()
        let service = TestSupport.notifications(center: center, sharing: TestSupport.defaults())
        let scope = VehicleNotificationScope(serverID: UUID(), carID: 1)
        let charging = try status(level: 45, charging: true)
        let schedule = { (preferences: IntelligenceNotificationPreferences) in
            await service.updateStatusNotifications(
                status: charging, scope: scope, vehicleName: "Nova", preferences: preferences
            )
        }
        await schedule(everything)
        XCTAssertEqual(center.pending.count, 1)
        await service.cancelPending()
        XCTAssertEqual(center.pending, [])

        await schedule(everything)
        var off = everything
        off.enabled = false
        await schedule(off)
        XCTAssertEqual(center.pending, [])
    }

    func testTwoCarsCanBothBeLow() async throws {
        let center = RecordingNotificationCenter()
        let service = TestSupport.notifications(center: center, sharing: TestSupport.defaults())
        // The same number on two servers is two cars.
        let scopes = [VehicleNotificationScope(serverID: UUID(), carID: 1), VehicleNotificationScope(serverID: UUID(), carID: 1)]
        for scope in scopes + scopes {
            await service.updateStatusNotifications(
                status: try status(level: 15, charging: false), scope: scope, vehicleName: "Nova", preferences: everything
            )
        }
        XCTAssertEqual(center.added, scopes.map { $0.identifier("low-battery") }, "Once for each, not once overall and not every poll")
    }

    func testATrendIsAnnouncedOnceAWeekHoweverItsFigureMoves() {
        let planner = IntelligenceNotificationPlanner()
        let scope = VehicleNotificationScope(serverID: UUID(), carID: 1)
        func fingerprint(_ message: String, _ date: Date) -> String? {
            planner.insightNotifications(
                insights: [.init(id: "efficiency-change", title: "", message: message, severity: .warning)],
                scope: scope, vehicleName: "Nova", preferences: everything, now: date
            ).first?.fingerprint
        }
        let monday = Date(timeIntervalSince1970: 1_725_264_000)
        XCTAssertEqual(fingerprint("about 13%", monday), fingerprint("about 14%", monday.addingTimeInterval(2 * 86_400)))
        XCTAssertNotEqual(fingerprint("about 13%", monday), fingerprint("about 13%", monday.addingTimeInterval(8 * 86_400)))
    }

    /// The alert used to depend on an open page. Now a finished sync is enough.
    func testASyncThatFindsATrendAnnouncesIt() async throws {
        let (environment, center, transport) = try makeEnvironment()
        transport.on("/v1/vehicles/1/drives", Self.drivesGettingThirstier())
        transport.on("/v1/vehicles/1/charges", #"{"data":{"charges":[]},"meta":{}}"#)

        await environment.refreshHistory()

        let scope = VehicleNotificationScope(serverID: try XCTUnwrap(environment.selectedProfile).id, carID: 1)
        XCTAssertEqual(center.added, [scope.identifier("insight.efficiency-change")])

        await environment.refreshHistory()
        XCTAssertEqual(center.added.count, 1, "The next sync finds the same trend and says nothing")
    }

    /// The owner is watching that history arrive, and may not have been asked yet
    /// whether they want alerts at all.
    func testTheFirstSyncAnnouncesNothing() async throws {
        let (environment, center, transport) = try makeEnvironment()
        transport.on("/v1/vehicles", #"{"data":{"vehicles":[{"id":1,"name":"Nova"}]},"meta":{}}"#)
        transport.on("/v1/vehicles/1/drives", Self.drivesGettingThirstier())
        transport.on("/v1/vehicles/1/charges", #"{"data":{"charges":[]},"meta":{}}"#)
        transport.delay("/v1/vehicles/1/drives", by: .milliseconds(200))
        var draft = ProfileDraft()
        draft.serverURL = TestSupport.baseURL.absoluteString
        draft.authenticationMethod = .none
        try await environment.saveProfile(draft)
        XCTAssertEqual(environment.phase, .ready)
        XCTAssertEqual(environment.fleet.drives.driveCount, 32, "It did arrive")
        XCTAssertEqual(center.added, [])
        environment.handleBackgroundEntry()
    }

    func testAFailedSyncAnnouncesNothing() async throws {
        let (environment, center, transport) = try makeEnvironment()
        transport.goOffline()
        await environment.refreshHistory()
        XCTAssertEqual(center.added, [])
    }

    func testDemoModeAnnouncesNothing() async throws {
        let (environment, center, _) = try makeEnvironment()
        environment.enterDemoMode()
        await environment.refreshHistory()
        XCTAssertEqual(center.added, [])
    }

    private func makeEnvironment() throws -> (AppEnvironment, RecordingNotificationCenter, RoutedTransport) {
        let defaults = TestSupport.defaults()
        defaults.set(true, forKey: IntelligenceNotificationKeys.enabled)
        let center = RecordingNotificationCenter()
        let transport = RoutedTransport()
        let environment = AppEnvironment(
            container: try TestSupport.container(),
            keychain: EmptyCredentialStore(),
            transport: transport,
            notifications: TestSupport.notifications(center: center, sharing: defaults),
            userDefaults: defaults
        )
        let profile = TestSupport.profile()
        environment.selectedProfile = profile
        environment.selectedVehicle = TestSupport.vehicle(1, server: profile.id)
        return (environment, center, transport)
    }

    private static func drivesGettingThirstier() -> String {
        let formatter = ISO8601DateFormatter()
        let drives = (0..<32).map { index in
            let date = formatter.string(from: Date.now.addingTimeInterval(Double(index - 32) * 43_200))
            return """
            {"id":\(index + 1),"start_date":"\(date)","end_date":"\(date)","duration_minutes":20,"distance":20,
            "energy":{"used":4,"consumption":\(index >= 24 ? 210 : 150)}}
            """
        }
        return #"{"data":{"drives":[\#(drives.joined(separator: ","))]},"meta":{}}"#
    }
}
