import XCTest
@testable import Kilowise

final class EventFramingTests: XCTestCase {
    func testHeaderAndBodyMayBeSplitAnywhereAndHeartbeatsAreSkipped() throws {
        var reader = EventFraming()
        let bytes: [UInt8] = [0,0,0,2,10,0, 0,0,0,0, 0,0,0,1,255]
        var packets = [Data]()
        for (offset, byte) in bytes.enumerated() {
            if let data = try reader.consume(byte: byte) {
                XCTAssertTrue([5, 14].contains(offset))
                packets.append(data)
            }
        }
        XCTAssertEqual(packets, [Data([10,0]), Data([255])])
    }

    func testOversizedLengthRejectedBeforeAllocation() throws {
        var reader = EventFraming()
        for byte in [UInt8(0),16,0] { XCTAssertNil(try reader.consume(byte: byte)) }
        XCTAssertThrowsError(try reader.consume(byte: 1))
    }
}

final class LiveStateAssemblerTests: XCTestCase {
    let base = #"{"data":{"state":{"vehicle_id":1,"battery":{"level":71},"driving":{"speed":63,"power":34},"location":{"geofence":"Home"}}}}"#
    let patch = #"{"data":{"state":{"vehicle_id":1,"driving":{"speed":0,"autopilot":{"engaged":true}},"location":{}}}}"#

    func testDeltaInheritsAbsentSectionsAndReplacesPresentOnes() throws {
        var assembler = LiveStateAssembler(carID: 1)
        let initial = try XCTUnwrap(assembler.consume(WireFixtures.frame(base)))
        XCTAssertEqual(initial.status.carGeodata?.geofence, "Home")
        XCTAssertEqual(initial.status.drivingDetails?.power, 34)
        let updated = try XCTUnwrap(assembler.consume(WireFixtures.frame(patch, id: 2, delta: true)))
        XCTAssertEqual(updated.status.drivingDetails?.speed, 0)
        XCTAssertNil(updated.status.drivingDetails?.power)
        XCTAssertNil(updated.status.carGeodata?.geofence)
        XCTAssertEqual(updated.status.batteryDetails?.batteryLevel, 71)
        XCTAssertEqual(updated.status.drivingDetails?.isAutopilotEngaged, true)
    }

    func testMissingBaseGapWrongCarAndMalformedFrameRequireResync() throws {
        var assembler = LiveStateAssembler(carID: 1)
        XCTAssertNil(assembler.consume(try WireFixtures.frame(patch, id: 2, delta: true)))
        XCTAssertNotNil(assembler.consume(try WireFixtures.frame(base)))
        XCTAssertNil(assembler.consume(try WireFixtures.frame(patch, id: 3, delta: true)))
        XCTAssertNil(assembler.consume(Data([255])))
        var other = LiveStateAssembler(carID: 2)
        XCTAssertNil(other.consume(try WireFixtures.frame(base)))
    }
}

final class LiveStateDecodingTests: XCTestCase {
    /// A `state` event, as the deployed backend sends it while driving.
    private let body = """
    {"data":{"state":{"vehicle_id":1,"state":"driving","state_since":"2026-08-21T02:32:18Z",
    "name":"wyy","healthy":true,
    "location":{"latitude":37.36705,"longitude":-121.983088,"geofence":null,"heading":120,"elevation":31},
    "battery":{"level":71,"usable_level":71,"buffer":0,"range":234.8,"range_rated":234.8},
    "climate":{"inside_temperature":21.5,"outside_temperature":19.0,"is_climate_on":false},
    "driving":{"shift_state":"D","speed":63.0,"power":34.0,"odometer":33938.43,"is_user_present":true},
    "charging":{"plugged_in":false,"state":"Disconnected"},
    "security":{"locked":true,"sentry_mode":false},
    "tyres":{"front_left":{"pressure":2.825,"warning":false}},
    "software":{"version":"2026.21.6"}}},
    "meta":{"source":"mixed","units":{"length":"mi","temperature":"C","pressure":"psi","range":"rated"}}}
    """

    func testAStateEventDecodesIntoTheStatusTheViewsRead() throws {
        let decoded = try XCTUnwrap(
            WireFixtures.decode(body: Data(body.utf8), carID: 1),
            "The stream must decode the envelope the backend sends"
        )

        XCTAssertEqual(decoded.status.state, "driving")
        XCTAssertTrue(decoded.status.isDriving)
        // The readings the live views are for.
        XCTAssertEqual(decoded.status.drivingDetails?.speed, 63)
        XCTAssertEqual(decoded.status.drivingDetails?.power, 34)
        XCTAssertEqual(decoded.status.drivingDetails?.heading, 120)
        XCTAssertEqual(decoded.status.carGeodata?.location?.latitude, 37.36705)
        XCTAssertEqual(decoded.status.batteryDetails?.batteryLevel, 71)
        XCTAssertEqual(decoded.status.odometer, 33938.43)
        XCTAssertNotNil(decoded.status.stateSince?.value, "The live route is fetched from the drive's start")
        XCTAssertEqual(decoded.units?.unitOfLength, "mi")
        XCTAssertEqual(decoded.car.carId, 1)
    }

    func testAnUnrecognisableBodyIsDroppedRatherThanCrashing() {
        XCTAssertNil(WireFixtures.decode(body: Data(#"{"data":{}}"#.utf8), carID: 1))
        XCTAssertNil(WireFixtures.decode(body: Data("not json".utf8), carID: 1))
    }
}

final class RetryScheduleTests: XCTestCase {
    private let delays: [UInt64] = [1, 2, 5, 10, 20]

    func testRepeatedFailuresBackOffAndThenHoldAtTheLongestDelay() {
        var schedule = RetrySchedule(delays: delays, resetAfter: .seconds(20))
        let observed = (0..<7).map { _ in schedule.next(afterConnectionLasting: .zero) }
        XCTAssertEqual(observed, [1, 2, 5, 10, 20, 20, 20])
    }

    func testAConnectionThatStayedUpDoesNotAgeTheBackoff() {
        // Six tunnels on one drive must not add up to a twenty-second wait for the
        // next reading: each connection worked, so each drop starts again at one.
        var schedule = RetrySchedule(delays: delays, resetAfter: .seconds(20))
        for _ in 0..<6 {
            XCTAssertEqual(schedule.next(afterConnectionLasting: .seconds(600)), 1)
        }
    }

    func testAConnectionThatFailedImmediatelyKeepsBackingOff() {
        var schedule = RetrySchedule(delays: delays, resetAfter: .seconds(20))
        XCTAssertEqual(schedule.next(afterConnectionLasting: .seconds(19)), 1)
        XCTAssertEqual(schedule.next(afterConnectionLasting: .seconds(1)), 2)
        XCTAssertEqual(schedule.next(afterConnectionLasting: .seconds(30)), 1, "The long connection resets it")
    }
}
