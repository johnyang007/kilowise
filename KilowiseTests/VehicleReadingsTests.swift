import XCTest
@testable import Kilowise

final class VehicleReadingsTests: XCTestCase {
    private let english = Locale(identifier: "en")
    private let units = UnitsDTO(unitOfLength: "km", unitOfPressure: "bar", unitOfTemperature: "C")

    private func status(_ json: String) throws -> VehicleStatus {
        try JSONDecoder.tessalytics.decode(VehicleStatus.self, from: Data(json.utf8))
    }

    private func awake(locked: Bool, sentry: Bool = false, door: Bool = false) throws -> VehicleStatus {
        try status("""
        {"state":"online","car_status":{"locked":\(locked),"sentry_mode":\(sentry),"doors_open":\(door)},
        "climate_details":{"inside_temp":22,"outside_temp":16},
        "car_geodata":{"location":{"latitude":31.2,"longitude":121.4}}}
        """)
    }

    private let asleep = """
    {"state":"asleep","car_status":{"locked":false,"sentry_mode":false},
    "climate_details":{"inside_temp":0,"outside_temp":0},"car_geodata":{"location":{"latitude":0,"longitude":0}}}
    """

    private func readings(_ status: VehicleStatus?, last: VehicleStatus? = nil, at: Date? = nil) -> VehicleReadings {
        VehicleReadings(status: status, lastAwake: last, lastAwakeAt: at, units: units, locale: english)
    }

    func testAnUnlockedCarIsAnAlertAndSentryIsAmber() throws {
        let chips = readings(try awake(locked: false, sentry: true)).chips
        XCTAssertEqual(chips.map(\.text), ["Unlocked", "Sentry on", "Cabin 22 °C · Outside 16 °C"])
        XCTAssertEqual(chips.map(\.tone), [.alert, .fast, .neutral])
    }

    func testASleepingCarIsNeverCalledUnlocked() throws {
        XCTAssertEqual(readings(try status(asleep)).chips.map(\.text), ["Lock state unknown"])
    }

    func testASleepingCarShowsItsLastAwakeReadingAndWhenThatWas() throws {
        let read = Date(timeIntervalSince1970: 1_700_000_000)
        let result = readings(try status(asleep), last: try awake(locked: true), at: read)
        XCTAssertEqual(result.chips.first?.text, "Locked")
        XCTAssertEqual(result.readWhileAwakeAt, read)
        XCTAssertEqual(result.coordinate, CoordinateDTO(latitude: 31.2, longitude: 121.4))
    }

    func testAnOldUnlockedReadingIsStatedWithoutAlarm() throws {
        let chip = readings(try status(asleep), last: try awake(locked: false), at: .now).chips.first
        XCTAssertEqual(chip?.text, "Unlocked")
        XCTAssertEqual(chip?.tone, .neutral)
    }

    func testAnOpenDoorOutranksTheLock() throws {
        let chip = readings(try awake(locked: true, door: true)).chips.first
        XCTAssertEqual(chip?.text, "Door open")
        XCTAssertEqual(chip?.tone, .alert)
    }

    // MARK: - Fast or not

    private func charging(_ details: String) throws -> Bool {
        try status(#"{"state":"charging","charging_details":{"charging_state":"Charging",\#(details)}}"#).isFastCharging
    }

    func testVoltageSaysWhichKindOfChargerItIs() throws {
        XCTAssertTrue(try charging(#""charger_power":142,"charger_voltage":394"#))
        XCTAssertTrue(try charging(#""charger_power":9,"charger_voltage":402"#), "A fast charger at the end of its taper")
        XCTAssertFalse(try charging(#""charger_power":11,"charger_voltage":230"#))
        XCTAssertFalse(try charging(#""charger_power":7"#))
        XCTAssertTrue(try charging(#""charger_power":60"#))
    }

    // MARK: - The headline

    private func projection(level: Double, limit: Double, rate: Double) -> ChargeProjection? {
        ChargeProjection.make(
            level: level, limit: limit, observedRate: rate, power: 7, usableCapacity: 75, hoursToFull: nil, profile: nil
        )
    }

    func testFullIsOnlySaidWhenFullIsWhereItStops() throws {
        let partial = try XCTUnwrap(ChargeHeadline(projection: projection(level: 60, limit: 80, rate: 30), locale: english))
        XCTAssertTrue(partial.title.hasPrefix("80% at "), partial.title)
        let full = try XCTUnwrap(ChargeHeadline(projection: projection(level: 60, limit: 100, rate: 30), locale: english))
        XCTAssertTrue(full.title.hasPrefix("Full at "), full.title)
    }

    func testAnHourAheadIsOnlySaidWhenTheChargeLastsThatLong() throws {
        XCTAssertNil(try XCTUnwrap(ChargeHeadline(projection: projection(level: 60, limit: 80, rate: 60), locale: english)).hourAhead)
        let slow = try XCTUnwrap(ChargeHeadline(projection: projection(level: 60, limit: 80, rate: 8), locale: english))
        XCTAssertEqual(slow.hourAhead, "About 68% in an hour")
    }

    func testNoForecastNoHeadline() {
        XCTAssertNil(ChargeHeadline(projection: nil))
        XCTAssertNil(ChargeHeadline(projection: projection(level: 80, limit: 80, rate: 30)))
    }
}
