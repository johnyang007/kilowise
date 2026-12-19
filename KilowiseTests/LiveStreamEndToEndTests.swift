import XCTest
@testable import Kilowise

/// The stream read end to end: real bytes, a real socket, a real `URLSession`.
///
/// This is the test that was missing. Every piece of the stream had unit tests and
/// the feature had never once delivered a reading, because the piece nobody
/// covered was the join between `URLSession`'s bytes and the framing — where
/// `AsyncLineSequence` was quietly dropping the blank line that ends an event.
final class LiveStreamEndToEndTests: XCTestCase {
    private var server: FakeEventStreamServer!
    private var session: URLSession!

    override func setUpWithError() throws {
        server = try FakeEventStreamServer()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        configuration.connectionProxyDictionary = [:]
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration)
    }

    override func tearDown() {
        session?.invalidateAndCancel()
        session = nil
        server?.stop()
        server = nil
    }

    private func stream(_ server: FakeEventStreamServer) -> LiveStateStream {
        var stream = LiveStateStream(baseURL: server.baseURL, authentication: .bearer("token"))
        stream.session = session
        // A test must not wait out a production backoff.
        stream.backoff = [1]
        return stream
    }

    /// Waits for the server to accept at least `count` `/stream` connections,
    /// without blocking a cooperative thread the client's own task may need.
    @discardableResult
    private func waitForStreamConnections(_ count: Int, timeout: TimeInterval = 8) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if server.streamConnectionCount >= count { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return server.streamConnectionCount >= count
    }

    private static func body(speed: Double, level: Int = 71) -> String {
        """
        {"data":{"state":{"vehicle_id":1,"state":"driving","state_since":"2026-08-21T04:12:19Z",
        "name":"wyy","location":{"latitude":37.36,"longitude":-121.98,"heading":120},
        "battery":{"level":\(level),"usable_level":\(level),"range":234.8},
        "driving":{"shift_state":"D","speed":\(speed),"power":34.0,"odometer":33938.4}}},
        "meta":{"source":"mixed","units":{"length":"mi","temperature":"C","pressure":"psi","range":"rated"}}}
        """.replacingOccurrences(of: "\n", with: "")
    }

    /// Collects events until `count` state readings have arrived, or the timeout.
    private func collect(
        _ count: Int,
        from stream: LiveStateStream,
        timeout: TimeInterval = 10,
        while sending: @escaping @Sendable () async -> Void
    ) async -> [LiveStateStream.Event] {
        let source = stream.events(carID: 1)
        let collector = Task { () -> [LiveStateStream.Event] in
            var events: [LiveStateStream.Event] = []
            for await event in source {
                events.append(event)
                if events.filter(\.isState).count >= count { break }
            }
            return events
        }
        // Only once the client has actually connected. Sending into a listener with
        // no client writes the events nowhere, which under load — the whole suite
        // running at once — turns these into flakes rather than tests.
        let connected = await waitForStreamConnections(1)
        XCTAssertTrue(connected, "Client did not connect to fake event stream server")
        let sender = Task { await sending() }
        let deadline = Task {
            try? await Task.sleep(for: .seconds(timeout))
            collector.cancel()
        }
        let events = await collector.value
        deadline.cancel()
        sender.cancel()
        return events
    }

    func testAReadingSentByTheServerReachesTheClient() async throws {
        let events = await collect(1, from: stream(server)) { [server] in
            server?.send(state: Self.body(speed: 63))
        }

        let states = events.compactMap(\.state)
        XCTAssertEqual(states.count, 1, "A single event must produce a single reading")
        XCTAssertEqual(states.first?.status.drivingDetails?.speed, 63)
        XCTAssertTrue(states.first?.status.isDriving == true)
        XCTAssertTrue(events.contains { $0.isConnected }, "The connection is reported before the reading")
    }

    func testEveryReadingArrivesRatherThanOnlyTheFirst() async throws {
        // The whole point of the stream: a drive is a sequence of readings.
        let events = await collect(4, from: stream(server)) { [server] in
            for speed in [10.0, 20.0, 30.0, 40.0] {
                server?.send(state: Self.body(speed: speed))
                try? await Task.sleep(for: .milliseconds(60))
            }
        }
        XCTAssertEqual(events.compactMap(\.state).compactMap { $0.status.drivingDetails?.speed }, [10, 20, 30, 40])
    }

    func testAKeepAliveIsNotMistakenForAReading() async throws {
        let events = await collect(1, from: stream(server)) { [server] in
            server?.sendKeepAlive()
            try? await Task.sleep(for: .milliseconds(80))
            server?.sendKeepAlive()
            try? await Task.sleep(for: .milliseconds(80))
            server?.send(state: Self.body(speed: 55))
        }
        XCTAssertEqual(events.compactMap(\.state).count, 1)
        XCTAssertEqual(events.compactMap(\.state).first?.status.drivingDetails?.speed, 55)
    }

    func testAnEventSplitAcrossTwoWritesIsStillOneReading() async throws {
        // TCP does not respect message boundaries, so a reading can and does
        // arrive in pieces.
        let body = try WireFixtures.packet(Self.body(speed: 47))
        let split = body.index(body.startIndex, offsetBy: body.count / 2)
        let events = await collect(1, from: stream(server)) { [server] in
            server?.write(body[..<split])
            try? await Task.sleep(for: .milliseconds(120))
            server?.write(body[split...])
        }
        XCTAssertEqual(events.compactMap(\.state).first?.status.drivingDetails?.speed, 47)
    }

    func testTheRequestAsksForAnEventStreamAtTheRateTheDataArrives() async throws {
        let events = stream(server).events(carID: 1)
        let collector = Task {
            for await _ in events { break }
        }
        let connected = await waitForStreamConnections(1)
        XCTAssertTrue(connected)
        let request = server.recordedRequest()
        collector.cancel()

        XCTAssertTrue(request.contains("GET /v2/vehicles/1/stream"), request)
        XCTAssertTrue(request.contains("min_interval=1.0"), "The app pins the standard driving rate rather than inheriting a default")
        XCTAssertTrue(request.contains("units=teslamate"), "Both routes must report on one scale")
        XCTAssertFalse(request.contains("mode=delta"), "Default stream stays in full mode")
        XCTAssertFalse(request.contains("adaptive=true"), "Default stream omits adaptive")
        XCTAssertTrue(request.lowercased().contains("accept: application/protobuf"), request)
        XCTAssertTrue(request.contains("Authorization: Bearer token"), "Every route needs the token")
    }

    func testDeltaAdaptiveHighFrequencyRequestCarriesExpectedParameters() async throws {
        var configured = stream(server)
        configured.minimumInterval = LiveStateStream.highFrequencyInterval
        configured.mode = .delta
        configured.adaptive = true

        let events = configured.events(carID: 1)
        let collector = Task {
            for await _ in events { break }
        }
        let connected = await waitForStreamConnections(1)
        XCTAssertTrue(connected)
        let request = server.recordedRequest()
        collector.cancel()

        XCTAssertTrue(request.contains("min_interval=0.5"), request)
        XCTAssertTrue(request.contains("mode=delta"), request)
        XCTAssertTrue(request.contains("adaptive=true"), request)
    }

    func testDeltaPatchesAreReassembledEndToEndOverLoopback() async throws {
        var configured = stream(server)
        configured.mode = .delta
        configured.adaptive = true

        let events = await collect(3, from: configured) { [server] in
            server?.send(state: Self.body(speed: 45, level: 71), id: 1)
            try? await Task.sleep(for: .milliseconds(60))
            server?.send(patch: #"{"data":{"state":{"driving":{"speed":52.0}}}}"#, id: 2)
            try? await Task.sleep(for: .milliseconds(60))
            server?.send(patch: #"{"data":{"state":{"battery":{"level":70},"driving":{"speed":null}}}}"#, id: 3)
        }

        let states = events.compactMap(\.state)
        XCTAssertEqual(states.count, 3)
        XCTAssertEqual(states[0].status.drivingDetails?.speed, 45)
        XCTAssertEqual(states[1].status.drivingDetails?.speed, 52)
        XCTAssertEqual(states[1].status.batteryDetails?.batteryLevel, 71)
        XCTAssertEqual(states[2].status.batteryDetails?.batteryLevel, 70)
        XCTAssertNil(states[2].status.drivingDetails?.speed, "An omitted reading in a replaced section must clear the field")
    }

    func testDeltaSequenceGapTriggersImmediateReconnectForFreshSnapshot() async throws {
        var configured = stream(server)
        configured.mode = .delta
        configured.backoff = [10]

        let events = await collect(2, from: configured, timeout: 8) { [server] in
            server?.send(state: Self.body(speed: 30), id: 1)
            try? await Task.sleep(for: .milliseconds(80))
            // Skip sequence 2 -> triggers immediate resync reconnect without waiting 10s backoff.
            server?.send(patch: #"{"data":{"state":{"driving":{"speed":99}}}}"#, id: 3)
            let deadline = Date().addingTimeInterval(4)
            while Date() < deadline, (server?.streamConnectionCount ?? 0) < 2 {
                try? await Task.sleep(for: .milliseconds(20))
            }
            server?.send(state: Self.body(speed: 42), id: 1)
        }

        let speeds = events.compactMap(\.state).compactMap { $0.status.drivingDetails?.speed }
        XCTAssertEqual(speeds, [30, 42])
        XCTAssertEqual(server.streamConnectionCount, 2)
    }

    func testADroppedConnectionIsReportedAndReconnected() async throws {
        let source = stream(server).events(carID: 1)
        let firstReading = AsyncStream<Void>.makeStream()
        let collector = Task { () -> [LiveStateStream.Event] in
            var events: [LiveStateStream.Event] = []
            var signaledFirst = false
            for await event in source {
                events.append(event)
                let stateCount = events.filter(\.isState).count
                if stateCount >= 1, !signaledFirst {
                    signaledFirst = true
                    firstReading.continuation.yield(())
                    firstReading.continuation.finish()
                }
                if stateCount >= 2 { break }
            }
            return events
        }
        let deadline = Task {
            try? await Task.sleep(for: .seconds(15))
            firstReading.continuation.finish()
            collector.cancel()
        }

        let connectedFirst = await waitForStreamConnections(1, timeout: 8)
        XCTAssertTrue(connectedFirst, "Client must open the initial stream connection")
        server.send(state: Self.body(speed: 30))

        // Wait until the client has decoded the first reading before dropping the
        // socket so TCP RST cannot discard unread bytes still in flight.
        var gotFirst = false
        for await _ in firstReading.stream { gotFirst = true }
        XCTAssertTrue(gotFirst, "The initial reading must arrive before dropping the connection")

        server.dropConnection()
        // Wait for the client to observe the drop, finish its 1s backoff, and
        // establish a second stream connection rather than sleeping a fixed interval.
        let reconnected = await waitForStreamConnections(2, timeout: 8)
        XCTAssertTrue(reconnected, "Client must reconnect after a dropped socket")
        server.send(state: Self.body(speed: 35))

        let events = await collector.value
        deadline.cancel()

        let states = events.compactMap(\.state)
        XCTAssertEqual(states.count, 2, "The reading after the drop arrives too")
        XCTAssertEqual(states.compactMap { $0.status.drivingDetails?.speed }, [30, 35])
        XCTAssertEqual(events.filter(\.isConnected).count, 2, "Each connection is reported")
    }

    func testARejectedRequestIsSurfacedRatherThanLookingLive() async throws {
        let unauthorised = try FakeEventStreamServer(statusLine: "HTTP/1.1 401 Unauthorized")
        defer { unauthorised.stop() }

        let stream = stream(unauthorised).events(carID: 1)
        let collector = Task { () -> [LiveStateStream.Event] in
            var seen: [LiveStateStream.Event] = []
            for await event in stream {
                seen.append(event)
                if event.isInterrupted { break }
            }
            return seen
        }
        let deadline = Task { try await Task.sleep(for: .seconds(10)); collector.cancel() }
        let events = await collector.value
        deadline.cancel()

        XCTAssertTrue(events.contains(where: \.isInterrupted), "A 401 must not read as connected")
        XCTAssertFalse(events.contains(where: \.isConnected))
    }
}

private extension LiveStateStream.Event {
    var state: StatusDataDTO? {
        if case .state(let payload) = self { return payload }
        return nil
    }
    var isState: Bool { state != nil }
    var isConnected: Bool { if case .connected = self { return true } else { return false } }
    var isInterrupted: Bool { if case .interrupted = self { return true } else { return false } }
}
