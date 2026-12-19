import Foundation
import SwiftProtobuf

/// Length-prefixed Protobuf frames carrying live vehicle state.
///
/// Polling is the wrong shape for a phone on a windscreen mount. At the
/// thirty-second interval the app used while parked, the speed on screen is wrong
/// almost all the time; at a one-second interval it spends the drive asking for
/// what it already has. The backend forwards MQTT's push all the way here, so a
/// reading appears when TeslaMate publishes it.
///
/// Reconnection is the stream's own business. A drive goes through tunnels and
/// dead cells, and a UI that has to re-establish its own connection ends up
/// showing a stale value with no indication that it stopped listening.
struct LiveStateStream: Sendable {
    /// Standard driving cadence: matches the 0.35s number animation and keeps
    /// 15 minutes of live charts inside the 1,200-sample buffer.
    static let standardInterval: Double = 1.0
    /// Higher-resolution driving cadence while the full-screen map or instruments
    /// are on screen.
    static let highFrequencyInterval: Double = 0.5

    enum Mode: String, Equatable, Sendable {
        /// Every event carries a complete `/state` envelope.
        case full
        /// Initial event carries a complete `/state` envelope; subsequent events
        /// carry changed state sections with monotonic `id`.
        case delta
    }

    let baseURL: URL
    let authentication: Authentication
    var session: URLSession = .shared
    /// Retry delays, in seconds. The last is reused for every attempt after it.
    var backoff: [UInt64] = [1, 2, 5, 10, 20]
    /// A connection that lasted at least this long was working, so the next drop
    /// starts the backoff again from one second.
    var backoffResetAfter: Duration = .seconds(20)
    /// The floor the server is asked to put between events while driving, in seconds.
    ///
    /// Sent explicitly rather than left to the server's default so the cadence
    /// stays predictable even when the server changes defaults.
    var minimumInterval: Double = LiveStateStream.standardInterval
    /// Whether to request delta frames from servers that support them.
    var mode: Mode = .full
    /// Whether to ask the server to throttle routine updates by vehicle activity
    /// while passing urgent state/security transitions through immediately.
    var adaptive: Bool = false
    /// How many events may wait for the UI.
    ///
    /// Small on purpose. Live telemetry is worth showing only while it is
    /// current, so a consumer that falls behind should skip to the newest reading
    /// rather than replay a queue of superseded ones — an unbounded buffer turns a
    /// momentary stall into a permanently growing lag.
    var bufferDepth = 8
    /// Handed every event body as it arrives, before it is decoded.
    ///
    /// Debug mode's window onto the wire. Given the raw bytes on purpose: the
    /// question it exists to answer is "is what the server sent what the app
    /// understood", and a recording of the app's own interpretation cannot
    /// answer it. Nil in normal use, and the stream does no extra work for it.
    var recorder: (@Sendable (Data) -> Void)?

    enum Event: Sendable {
        case state(StatusDataDTO)
        /// The stream dropped and is being re-established; the UI stops claiming
        /// the value on screen is current.
        case interrupted(String)
        case connected
    }

    private struct ResyncRequired: Error {}

    func events(carID: Int) -> AsyncStream<Event> {
        AsyncStream(bufferingPolicy: .bufferingNewest(bufferDepth)) { continuation in
            let task = Task {
                let clock = ContinuousClock()
                var retries = RetrySchedule(delays: backoff, resetAfter: backoffResetAfter)
                var consecutiveResyncs = 0
                while !Task.isCancelled {
                    let openedAt = clock.now
                    do {
                        try await readOnce(carID: carID, into: continuation)
                        consecutiveResyncs = 0
                        // A clean end still means the stream is gone, so treat it
                        // as an interruption and reconnect.
                    } catch is CancellationError {
                        break
                    } catch is ResyncRequired {
                        // Delta sequence gap or missing base snapshot: reconnect
                        // cleanly to re-establish a full snapshot.
                        if clock.now - openedAt >= backoffResetAfter {
                            consecutiveResyncs = 0
                        }
                        consecutiveResyncs += 1
                        if consecutiveResyncs == 1 {
                            continue
                        }
                    } catch {
                        consecutiveResyncs = 0
                        continuation.yield(.interrupted(error.userFacingMessage))
                    }
                    guard !Task.isCancelled else { break }
                    let delay = retries.next(afterConnectionLasting: clock.now - openedAt)
                    try? await Task.sleep(for: .seconds(delay))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func readOnce(carID: Int, into continuation: AsyncStream<Event>.Continuation) async throws {
        var components = URLComponents(
            url: baseURL.appending(path: "v2/vehicles/\(carID)/stream"),
            resolvingAgainstBaseURL: false
        )
        var queryItems = [
            URLQueryItem(name: "min_interval", value: String(minimumInterval)),
            URLQueryItem(name: "units", value: KilowiseServerClient.unitSystem)
        ]
        if mode == .delta {
            queryItems.append(URLQueryItem(name: "mode", value: mode.rawValue))
        }
        if adaptive {
            queryItems.append(URLQueryItem(name: "adaptive", value: "true"))
        }
        components?.queryItems = queryItems
        guard let url = components?.url else { throw ClientError.invalidConfiguration }

        var request = URLRequest(url: url)
        request.setValue(ProtobufResponse.mediaType, forHTTPHeaderField: "Accept")
        // A proxy that decides to buffer would hold events until its buffer
        // filled, which is the one thing this endpoint cannot survive.
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        // A stream has no natural end, so the usual per-request timeout would cut
        // it off mid-drive.
        request.timeoutInterval = 3_600
        authentication.apply(to: &request)

        let (bytes, response) = try await session.bytes(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw ClientError.forStatus(http.statusCode)
        }
        guard (response as? HTTPURLResponse)?.mimeType == ProtobufResponse.mediaType else {
            throw ClientError.decoding
        }
        continuation.yield(.connected)
        var frames = EventFraming()
        var assembler = LiveStateAssembler(carID: carID)
        for try await byte in bytes {
            guard let body = try frames.consume(byte: byte) else { continue }
            try Task.checkCancellation()
            recorder?(body)
            guard let status = assembler.consume(body) else { throw ResyncRequired() }
            continuation.yield(.state(status))
        }
    }
}

/// Four-byte unsigned big-endian payload length. Zero is a heartbeat. Bound
/// allocations before reserving space for a frame from a remote endpoint.
struct EventFraming: Sendable {
    private var headerBytes = 0
    private var length = 0
    private var body = Data()

    mutating func consume(byte: UInt8) throws -> Data? {
        if headerBytes < 4 {
            length = (length << 8) | Int(byte)
            headerBytes += 1
            if headerBytes == 4 {
                guard length <= 1_048_576 else { throw ClientError.decoding }
                if length == 0 { headerBytes = 0 }
                else { body.reserveCapacity(length) }
            }
            return nil
        }
        body.append(byte)
        guard body.count == length else { return nil }
        defer { self = EventFraming() }
        return body
    }
}

/// Scalar readings are authoritative on every frame. An absent section
/// inherits the previous one. A present but empty section clears all readings.
struct LiveStateAssembler: Sendable {
    let carID: Int
    private var previous: KWFrame?

    init(carID: Int) { self.carID = carID }

    mutating func consume(_ body: Data) -> StatusDataDTO? {
        guard var frame = try? KWFrame(serializedBytes: body), frame.hasState,
              frame.state.vehicleID == carID, frame.sequence > 0 else { return nil }
        if frame.delta {
            guard let previous, frame.sequence - 1 == previous.sequence else { return nil }
            let prior = previous.state
            if !frame.state.hasLocation { frame.state.location = prior.location }
            if !frame.state.hasBattery { frame.state.battery = prior.battery }
            if !frame.state.hasClimate { frame.state.climate = prior.climate }
            if !frame.state.hasDriving { frame.state.driving = prior.driving }
            if !frame.state.hasCharging { frame.state.charging = prior.charging }
            if !frame.state.hasSecurity { frame.state.security = prior.security }
            if !frame.state.hasTyres { frame.state.tyres = prior.tyres }
            if !frame.state.hasSoftware { frame.state.software = prior.software }
        }
        previous = frame
        return BackendEnvelope(
            data: BackendStateWrapperDTO(state: frame.state.model), meta: frame.meta.model
        ).statusData(carID: carID)
    }
}

/// How long to wait before reconnecting.
///
/// A drive goes through tunnels, and each one ends the connection. Ageing the
/// backoff across those would leave the sixth tunnel followed by twenty seconds of
/// a stale speed on screen, so a connection that stayed up is not counted as a
/// failed attempt.
struct RetrySchedule {
    let delays: [UInt64]
    let resetAfter: Duration
    private var attempt = 0

    init(delays: [UInt64], resetAfter: Duration) {
        self.delays = delays.isEmpty ? [1] : delays
        self.resetAfter = resetAfter
    }

    mutating func next(afterConnectionLasting duration: Duration) -> UInt64 {
        if duration >= resetAfter { attempt = 0 }
        let delay = delays[min(attempt, delays.count - 1)]
        attempt += 1
        return delay
    }
}

extension ClientError {
    /// The error a status code maps to, shared with the request-based client.
    static func forStatus(_ code: Int) -> ClientError {
        switch code {
        case 401: .badToken
        case 403: .forbidden
        case 404: .notFound
        case 429: .rateLimited
        case 500...599: .backendUnavailable
        default: .unexpectedStatus(code)
        }
    }
}
