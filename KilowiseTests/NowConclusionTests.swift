import XCTest
@testable import Kilowise

/// What the first sentence says, and what it is never allowed to say.
final class NowConclusionTests: XCTestCase {
    private let english = Locale(identifier: "en")
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func status(
        _ state: String = "online", level: Int = 78, car: String = #""locked":true"#, charging: String = ""
    ) throws -> VehicleStatus {
        let json = """
        {"state":"\(state)","battery_details":{"battery_level":\(level),"rated_battery_range":371},
        "car_status":{\(car)},"charging_details":{\(charging)}}
        """
        return try JSONDecoder.kilowise.decode(VehicleStatus.self, from: Data(json.utf8))
    }

    private func tyres(warning: TyreCorner...) throws -> TyreSnapshot {
        let dto = TPMSDTO(
            tpmsPressureFl: 2.9, tpmsPressureFr: 2.9, tpmsPressureRl: 2.9, tpmsPressureRr: 2.9,
            tpmsWarningFl: warning.contains(.frontLeft), tpmsWarningFr: warning.contains(.frontRight),
            tpmsWarningRl: warning.contains(.rearLeft), tpmsWarningRr: warning.contains(.rearRight)
        )
        return try XCTUnwrap(TyreSnapshot(current: dto, currentAt: now, lastAwake: nil, lastAwakeAt: nil, units: nil))
    }

    private func subject(
        _ status: VehicleStatus?, lastAwake: VehicleStatus? = nil, tyres: TyreSnapshot? = nil, offline: Bool = false
    ) -> NowConclusion.Subject {
        NowConclusion(status: status, lastAwake: lastAwake, tyres: tyres, isServerUnreachable: offline).subject
    }

    func testALockedCarWithNothingWrongIsWell() throws {
        XCTAssertEqual(subject(try status(), tyres: try tyres()), .fine)
        XCTAssertEqual(subject(try status("asleep", car: #""locked":false"#), lastAwake: try status()), .fine)
    }

    /// Not knowing is not the same as knowing that it is fine.
    func testAllIsWellIsNeverGuessed() throws {
        XCTAssertEqual(subject(try status(car: "")), .resting(isAsleep: false))
        XCTAssertEqual(subject(try status("asleep", car: #""locked":false"#)), .resting(isAsleep: true))
        XCTAssertEqual(
            subject(try status("asleep", car: ""), lastAwake: try status(car: #""locked":false"#)), .resting(isAsleep: true)
        )
    }

    /// A sleeping car says it is unlocked whether or not it is.
    func testOnlyACarThatIsAwakeIsCalledUnlockedOrOpen() throws {
        XCTAssertEqual(subject(try status(car: #""locked":false"#)), .unlocked)
        XCTAssertEqual(subject(try status(car: #""locked":false,"doors_open":true"#)), .open(.door))
        XCTAssertNotEqual(subject(try status("asleep", car: #""locked":false,"doors_open":true"#)), .open(.door))
    }

    func testWhatCannotBeTrustedIsSaidFirst() throws {
        let soft = try tyres(warning: .frontLeft)
        XCTAssertEqual(subject(try status(car: #""locked":false"#), tyres: soft, offline: true), .serverUnreachable)
        XCTAssertEqual(subject(try status("offline"), tyres: soft), .carOffline)
        XCTAssertEqual(subject(try status(level: 8), tyres: soft), .tyres([.frontLeft]))
    }

    func testBatteryIsOnlyLowWhenNothingIsFillingIt() throws {
        XCTAssertEqual(subject(try status(level: 8)), .lowBattery(isCritical: true))
        XCTAssertEqual(subject(try status(level: 20)), .lowBattery(isCritical: false))
        XCTAssertEqual(subject(try status(level: 21)), .fine)
        XCTAssertEqual(subject(try status(level: 8, charging: #""plugged_in":true"#)), .pluggedIn)
        XCTAssertEqual(
            subject(try status(charging: #""plugged_in":true,"charging_state":"Complete""#)), .chargeComplete
        )
    }

    func testTheSentences() throws {
        let fine = NowConclusion(status: try status(), tyres: try tyres())
        XCTAssertEqual(fine.lead(locale: english), "All is well.")
        XCTAssertEqual(fine.detail(range: "371 km", readAt: now, locale: english), "371 km of range left.")
        XCTAssertNil(fine.detail(range: nil, readAt: now, locale: english))
        XCTAssertNil(fine.warning(locale: english))

        let one = NowConclusion(status: try status(), tyres: try tyres(warning: .rearRight))
        XCTAssertEqual(one.lead(locale: english), "Rear right tyre is low.")
        XCTAssertEqual(one.warning(locale: english), "Rear right tyre is low")
        let two = NowConclusion(status: try status(), tyres: try tyres(warning: .frontLeft, .rearRight))
        XCTAssertEqual(two.lead(locale: english), "2 tyres are low.")

        let old = NowConclusion(status: try status("offline"))
        XCTAssertEqual(
            old.detail(range: "371 km", readAt: now.addingTimeInterval(-3 * 3_600), now: now, locale: english),
            "These readings are from 3 hours ago."
        )
        XCTAssertTrue(old.isStale)
    }

    // MARK: - While it is charging or moving

    private func notices(
        _ status: VehicleStatus?, tyres: TyreSnapshot? = nil, moving: Bool = false
    ) -> [NowConclusion.Subject] {
        NowConclusion.notices(status: status, tyres: tyres, isMoving: moving)
    }

    func testAChargingCarStillSaysWhatIsWrongWithIt() throws {
        let soft = try tyres(warning: .rearLeft)
        XCTAssertEqual(notices(try status("charging"), tyres: try tyres()), [])
        XCTAssertEqual(notices(try status("charging", car: #""locked":false"#)), [.unlocked])
        XCTAssertEqual(
            notices(try status("charging", car: #""locked":false,"trunk_open":true"#), tyres: soft),
            [.open(.trunk), .tyres([.rearLeft])], "An open boot does not hide a soft tyre"
        )
    }

    /// Somebody is in it: the locks and a window down are their business.
    func testAMovingCarIsOnlyToldWhatMattersOnTheRoad() throws {
        let soft = try tyres(warning: .frontLeft)
        XCTAssertEqual(notices(try status("driving", car: #""locked":false,"windows_open":true"#), moving: true), [])
        XCTAssertEqual(notices(try status("driving", car: #""doors_open":true"#), moving: true), [.open(.door)])
        XCTAssertEqual(notices(try status("driving"), tyres: soft, moving: true), [.tyres([.frontLeft])])
    }

    func testNoticesAreNotTakenFromACarThatIsAsleep() throws {
        XCTAssertEqual(notices(try status("asleep", car: #""locked":false,"doors_open":true"#)), [])
        XCTAssertEqual(notices(nil), [])
    }

    func testABatteryRunningLowIsNotANoticeWhileItFills() throws {
        XCTAssertEqual(notices(try status("charging", level: 8)), [])
    }

    // MARK: - The line about the car itself

    private func line(tyres: TyreSnapshot?) throws -> String {
        let status = try status()
        return VehicleStateLine(
            readings: VehicleReadings(status: status, lastAwake: nil, lastAwakeAt: nil, units: nil, locale: english),
            tyres: tyres, locale: english
        ).text
    }

    private func pressures(_ rearRight: Double) throws -> TyreSnapshot {
        let dto = TPMSDTO(tpmsPressureFl: 2.9, tpmsPressureFr: 2.9, tpmsPressureRl: 2.9, tpmsPressureRr: rearRight)
        return try XCTUnwrap(TyreSnapshot(current: dto, currentAt: now, lastAwake: nil, lastAwakeAt: nil, units: nil))
    }

    /// The line opens the tyres, so it has to mention them. Without the car's own
    /// flags it gives the figures and no opinion of them.
    func testTheStateLineAlwaysMentionsTheTyres() throws {
        XCTAssertEqual(try line(tyres: try tyres()), "Locked · Tyres normal")
        XCTAssertEqual(try line(tyres: try pressures(2.5)), "Locked · Tyres 2.5–2.9 bar")
        XCTAssertEqual(try line(tyres: try pressures(2.9)), "Locked · Tyres 2.9 bar")
        XCTAssertEqual(try line(tyres: try tyres(warning: .rearRight)), "Locked · Rear right tyre is low")
        XCTAssertEqual(try line(tyres: nil), "Locked")
    }
}
