import XCTest
@testable import Kilowise

/// The stream is the only path live readings take to the screen, and every one of
/// these rules is a way for a drive's worth of them to disappear quietly.
final class EventFramingTests: XCTestCase {
    private func bodies(_ lines: [String]) -> [String] {
        var framing = EventFraming()
        return lines.compactMap { framing.consume(line: $0) }.map { String(decoding: $0, as: UTF8.self) }
    }

    /// The framing as the stream actually drives it: one byte at a time.
    ///
    /// Tested at this level deliberately. The line-based tests below all passed
    /// while the feature was completely broken, because the stream fed itself from
    /// `AsyncLineSequence`, which does not report the blank line that ends an
    /// event. Nothing that took lines as given could have caught it.
    private func bodies(bytes text: String) -> [String] {
        var framing = EventFraming()
        return Array(text.utf8).compactMap { framing.consume(byte: $0) }
            .map { String(decoding: $0, as: UTF8.self) }
    }

    func testEventsAreFramedFromRawBytes() {
        XCTAssertEqual(
            bodies(bytes: "event: state\ndata: {\"a\":1}\n\nevent: state\ndata: {\"a\":2}\n\n"),
            ["{\"a\":1}", "{\"a\":2}"]
        )
    }

    func testTheBlankLineIsWhatEndsAnEvent() {
        // The bug: without this byte nothing is emitted, and with only `\n` after
        // the data line the event is still open.
        XCTAssertTrue(bodies(bytes: "data: {\"a\":1}\n").isEmpty)
        XCTAssertEqual(bodies(bytes: "data: {\"a\":1}\n\n"), ["{\"a\":1}"])
    }

    func testCarriageReturnsAreNotPartOfTheValue() {
        // A CRLF stream is legal, and a trailing CR inside the JSON breaks the
        // decode rather than the framing, which is worse: it looks like bad data.
        XCTAssertEqual(bodies(bytes: "data: {\"a\":1}\r\n\r\n"), ["{\"a\":1}"])
    }

    func testKeepAlivesBetweenEventsEmitNothing() {
        XCTAssertEqual(
            bodies(bytes: ": keep-alive\n\ndata: x\n\n: keep-alive\n\n"),
            ["x"]
        )
    }

    func testAnEventArrivingInPiecesIsStillOneEvent() {
        var framing = EventFraming()
        var emitted: [String] = []
        for chunk in ["event: sta", "te\ndata: {\"a\":", "1}\n", "\n"] {
            for byte in Array(chunk.utf8) {
                if let body = framing.consume(byte: byte) {
                    emitted.append(String(decoding: body, as: UTF8.self))
                }
            }
        }
        XCTAssertEqual(emitted, ["{\"a\":1}"])
    }

    func testAnEventIsCompletedByItsBlankLine() {
        XCTAssertEqual(bodies(["event: state", "data: {\"a\":1}", ""]), ["{\"a\":1}"])
    }

    func testNothingIsEmittedBeforeTheBlankLine() {
        // Emitting on the data line would publish a half-received event whenever a
        // payload arrived split across two reads.
        XCTAssertTrue(bodies(["event: state", "data: {\"a\":1}"]).isEmpty)
    }

    func testKeepAliveCommentsDoNotEmitAnEvent() {
        // The server sends these every fifteen seconds so the connection and the
        // proxies in front of it stay awake. They are not readings.
        XCTAssertTrue(bodies([": keep-alive", ""]).isEmpty)
    }

    func testConsecutiveEventsDoNotBleedIntoEachOther() {
        let lines = ["data: {\"a\":1}", "", "data: {\"a\":2}", "", "data: {\"a\":3}", ""]
        XCTAssertEqual(bodies(lines), ["{\"a\":1}", "{\"a\":2}", "{\"a\":3}"])
    }

    func testMultipleDataLinesAreJoinedWithNewlines() {
        XCTAssertEqual(bodies(["data: {\"a\":", "data: 1}", ""]), ["{\"a\":\n1}"])
    }

    func testTheSpaceAfterTheColonIsOptional() {
        XCTAssertEqual(bodies(["data:{\"a\":1}", ""]), ["{\"a\":1}"])
    }

    func testFieldsOtherThanDataAreIgnored() {
        XCTAssertEqual(bodies(["id: 7", "retry: 5000", "event: state", "data: x", ""]), ["x"])
    }

    func testConsumeEventPreservesEventNameAndIDAndResetsBetweenEvents() {
        var framing = EventFraming()
        let raw = "id: 1\nevent: state\ndata: {\"a\":1}\n\nid: 2\nevent: patch\ndata: {\"a\":2}\n\ndata: {\"a\":3}\n\n"
        let events = Array(raw.utf8).compactMap { framing.consumeEvent(byte: $0) }
        XCTAssertEqual(events.count, 3)
        XCTAssertEqual(events[0].name, "state")
        XCTAssertEqual(events[0].id, "1")
        XCTAssertEqual(String(decoding: events[0].data, as: UTF8.self), "{\"a\":1}")
        XCTAssertEqual(events[1].name, "patch")
        XCTAssertEqual(events[1].id, "2")
        XCTAssertEqual(String(decoding: events[1].data, as: UTF8.self), "{\"a\":2}")
        XCTAssertNil(events[2].name, "Event metadata must not leak into subsequent events")
        XCTAssertNil(events[2].id)
    }
}

final class LiveStateAssemblerTests: XCTestCase {
    private let baseSnapshot = """
    {"data":{"state":{"vehicle_id":1,"state":"driving","state_since":"2026-08-21T02:32:18Z",
    "name":"wyy","healthy":true,
    "location":{"latitude":37.36705,"longitude":-121.983088,"geofence":"Home","heading":120,"elevation":31},
    "battery":{"level":71,"usable_level":71,"buffer":0,"range":234.8,"range_rated":234.8},
    "climate":{"inside_temperature":21.5,"outside_temperature":19.0,"is_on":false},
    "driving":{"shift_state":"D","speed":63.0,"power":34.0,"odometer":33938.43,"is_user_present":true,"autopilot":null},
    "charging":{"plugged_in":false,"state":"Disconnected"},
    "security":{"locked":true,"sentry_mode":false},
    "tyres":{"front_left":{"pressure":2.825,"warning":false}},
    "software":{"version":"2026.21.6"}}},
    "meta":{"source":"mixed","live":{"available":true,"connected":true},
    "units":{"length":"mi","temperature":"C","pressure":"psi","range":"rated"}}}
    """

    func testMergePatchUpdatesNestedFieldsAndRetractsNulls() throws {
        let base = try JSONDecoder().decode(
            JSONValue.self,
            from: Data(#"{"a":{"x":1,"y":2},"b":"keep"}"#.utf8)
        )
        let patch = try JSONDecoder().decode(
            JSONValue.self,
            from: Data(#"{"a":{"y":null,"z":3}}"#.utf8)
        )
        let merged = base.applyingMergePatch(patch)
        let expected = try JSONDecoder().decode(
            JSONValue.self,
            from: Data(#"{"a":{"x":1,"z":3},"b":"keep"}"#.utf8)
        )
        XCTAssertEqual(merged, expected)
    }

    func testAssemblerAppliesSequentialPatchesAndPreservesAutopilotContract() throws {
        var assembler = LiveStateAssembler(carID: 1)

        // Initial snapshot: autopilot is nil, geofence is "Home", live connected is true.
        let initial = assembler.consume(.init(name: "state", id: "1", data: Data(baseSnapshot.utf8)))
        guard case .state(let first) = initial else {
            return XCTFail("Expected initial state")
        }
        XCTAssertEqual(first.status.drivingDetails?.speed, 63)
        XCTAssertEqual(first.status.carGeodata?.geofence, "Home")
        XCTAssertNil(first.status.drivingDetails?.autopilotState)
        XCTAssertNil(first.status.drivingDetails?.isAutopilotEngaged)
        XCTAssertEqual(first.isLiveSourceConnected, true)

        // Patch 2: speed changes, geofence retracts to null, autopilot transitions from null to empty block.
        let patch2 = """
        {"data":{"state":{"location":{"geofence":null},"driving":{"speed":72.5,"autopilot":{"state":null,"engaged":null}}}},
        "meta":{"live":{"connected":true}}}
        """
        guard case .state(let second) = assembler.consume(.init(name: "patch", id: "2", data: Data(patch2.utf8))) else {
            return XCTFail("Expected patched state")
        }
        XCTAssertEqual(second.status.drivingDetails?.speed, 72.5)
        XCTAssertEqual(second.status.drivingDetails?.power, 34.0, "Unchanged sibling fields survive")
        XCTAssertNil(second.status.carGeodata?.geofence, "RFC 7396 null retracts optional field")
        XCTAssertNil(second.status.drivingDetails?.autopilotState)
        XCTAssertNil(second.status.drivingDetails?.isAutopilotEngaged)
        XCTAssertEqual(second.status.batteryDetails?.batteryLevel, 71)
        XCTAssertEqual(second.units?.unitOfLength, "mi")

        // Verify at the JSON/wire level that RFC 7396 keeps `{}` distinct from `null` for `driving.autopilot`.
        let rawBase = try JSONDecoder().decode(JSONValue.self, from: Data(baseSnapshot.utf8))
        let rawPatch2 = try JSONDecoder().decode(JSONValue.self, from: Data(patch2.utf8))
        let merged2Data = try JSONEncoder().encode(rawBase.applyingMergePatch(rawPatch2))
        let decoded2 = try JSONDecoder.kilowise.decode(BackendEnvelope<BackendStateWrapperDTO>.self, from: merged2Data)
        XCTAssertNotNil(decoded2.data.state.driving?.autopilot, "Non-null autopilot block must survive as non-nil")

        // Patch 3: autopilot engages, live drops to disconnected.
        let patch3 = """
        {"data":{"state":{"driving":{"autopilot":{"state":"engaged","engaged":true}}}},
        "meta":{"source":"database","live":{"connected":false}}}
        """
        guard case .state(let third) = assembler.consume(.init(name: "patch", id: "3", data: Data(patch3.utf8))) else {
            return XCTFail("Expected third state")
        }
        XCTAssertEqual(third.status.drivingDetails?.autopilotState, "engaged")
        XCTAssertEqual(third.status.drivingDetails?.isAutopilotEngaged, true)
        XCTAssertEqual(third.isLiveSourceConnected, false)

        // Patch 4: autopilot retracts back to null.
        let patch4 = #"{"data":{"state":{"driving":{"autopilot":null}}}}"#
        guard case .state(let fourth) = assembler.consume(.init(name: "patch", id: "4", data: Data(patch4.utf8))) else {
            return XCTFail("Expected fourth state")
        }
        XCTAssertNil(fourth.status.drivingDetails?.autopilotState)
        XCTAssertNil(fourth.status.drivingDetails?.isAutopilotEngaged)
    }

    func testAssemblerRequestsResyncOnMissingBaseOrSequenceGap() {
        var assembler = LiveStateAssembler(carID: 1)

        // Patch before any base snapshot must trigger resync.
        if case .resyncRequired = assembler.consume(.init(name: "patch", id: "1", data: Data(#"{"data":{}}"#.utf8))) {
            // Expected.
        } else {
            XCTFail("Expected resyncRequired when patch arrives before base snapshot")
        }

        // Seed base with id 1, then send id 3 (gap).
        _ = assembler.consume(.init(name: "state", id: "1", data: Data(baseSnapshot.utf8)))
        let gap = assembler.consume(.init(name: "patch", id: "3", data: Data(#"{"data":{"state":{"driving":{"speed":10}}}}"#.utf8)))
        if case .resyncRequired = gap {
            // Expected.
        } else {
            XCTFail("Expected resyncRequired on sequence gap")
        }
    }

    func testAssemblerRequestsResyncOnMalformedPatchAndIgnoresUnknownEvent() {
        var assembler = LiveStateAssembler(carID: 1)
        _ = assembler.consume(.init(name: "state", id: "1", data: Data(baseSnapshot.utf8)))

        if case .ignored = assembler.consume(.init(name: "notice", id: "2", data: Data(#"{"msg":"hi"}"#.utf8))) {
            // Expected.
        } else {
            XCTFail("Unknown event types should be ignored")
        }

        if case .resyncRequired = assembler.consume(.init(name: "patch", id: "2", data: Data("not-json".utf8))) {
            // Expected.
        } else {
            XCTFail("Malformed patch must trigger resync rather than silently desyncing")
        }
    }
}

/// The body of a `state` event is the body of `/state`. These decode the shape the
/// backend actually sends, because the stream once decoded a different one: it
/// connected, showed itself live, and silently discarded every reading, leaving a
/// poll every thirty seconds as the only thing that moved the numbers.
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
            LiveStateStream.decode(body: Data(body.utf8), carID: 1),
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
        XCTAssertNil(LiveStateStream.decode(body: Data(#"{"data":{}}"#.utf8), carID: 1))
        XCTAssertNil(LiveStateStream.decode(body: Data("not json".utf8), carID: 1))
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
