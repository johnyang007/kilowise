import XCTest
@testable import Kilowise

/// The tyre card claims only what the car said.
final class TyreSnapshotTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_760_000_000)

    private func tyres(_ pressure: Double, warnings: [Bool?] = [nil, nil, nil, nil]) -> TPMSDTO {
        TPMSDTO(
            tpmsPressureFl: pressure, tpmsPressureFr: pressure,
            tpmsPressureRl: pressure, tpmsPressureRr: pressure,
            tpmsWarningFl: warnings[0], tpmsWarningFr: warnings[1],
            tpmsWarningRl: warnings[2], tpmsWarningRr: warnings[3]
        )
    }

    private func snapshot(_ current: TPMSDTO?, lastAwake: TPMSDTO? = nil, units: UnitsDTO? = nil) -> TyreSnapshot? {
        TyreSnapshot(
            current: current, currentAt: now,
            lastAwake: lastAwake, lastAwakeAt: now.addingTimeInterval(-3 * 3_600),
            units: units
        )
    }

    func testMissingFlagsClaimNothing() throws {
        let snapshot = try XCTUnwrap(snapshot(tyres(2.9)))
        XCTAssertEqual(snapshot.verdict, .unstated)
        XCTAssertNil(TyreVerdictPill.text(snapshot.verdict, locale: Locale(identifier: "en")))
    }

    func testOneMissingFlagIsEnoughToWithholdNormal() throws {
        let snapshot = try XCTUnwrap(snapshot(tyres(2.9, warnings: [false, false, false, nil])))
        XCTAssertEqual(snapshot.verdict, .unstated)
    }

    func testFourClearFlagsReadAsNormal() throws {
        let snapshot = try XCTUnwrap(snapshot(tyres(2.9, warnings: [false, false, false, false])))
        XCTAssertEqual(snapshot.verdict, .fine)
    }

    func testAWarningNamesTheCorner() throws {
        let snapshot = try XCTUnwrap(snapshot(tyres(2.1, warnings: [true, false, nil, false])))
        XCTAssertEqual(snapshot.verdict, .warning([.frontLeft]))
        XCTAssertEqual(TyreVerdictPill.text(snapshot.verdict, locale: Locale(identifier: "en")), "Low: Front left")
    }

    /// A low figure without the car's flag is not a warning: the right pressure
    /// depends on the wheel, the load and the model.
    func testALowPressureAloneIsNotAWarning() throws {
        let snapshot = try XCTUnwrap(snapshot(tyres(1.8, warnings: [false, false, false, false])))
        XCTAssertEqual(snapshot.verdict, .fine)
    }

    func testASleepingCarShowsTheReadingFromWhenItWasAwake() throws {
        let snapshot = try XCTUnwrap(snapshot(tyres(0), lastAwake: tyres(2.8)))
        XCTAssertFalse(snapshot.isCurrent)
        XCTAssertEqual(snapshot.readAt, now.addingTimeInterval(-3 * 3_600))
        XCTAssertEqual(snapshot.corner(.rearRight)?.pressure, 2.8)
    }

    func testNoReadingAnywhereIsNoSnapshot() {
        XCTAssertNil(snapshot(tyres(0)))
        XCTAssertNil(snapshot(nil, lastAwake: tyres(0)))
    }

    func testPressureIsConvertedIntoTheUnitBesideIt() throws {
        let imperial = UnitsDTO.metricDefaults.with(preference: .imperial)
        let snapshot = try XCTUnwrap(snapshot(tyres(2.9), units: imperial))
        XCTAssertEqual(snapshot.unit, "psi")
        XCTAssertEqual(try XCTUnwrap(snapshot.corner(.frontLeft)?.pressure), 42.06, accuracy: 0.01)
    }
}
