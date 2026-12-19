import Foundation

/// Server-sent events carrying live vehicle state.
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
        /// Every event carries a complete `/state` envelope (`event: state`).
        case full
        /// Initial event carries a complete `/state` envelope; subsequent events
        /// carry RFC 7396 merge patches (`event: patch`) with monotonic `id`.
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
    /// Whether to request RFC 7396 delta patch frames from servers that support them.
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
            url: baseURL.appending(path: "v1/vehicles/\(carID)/stream"),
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
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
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
        continuation.yield(.connected)

        var frames = EventFraming()
        var assembler = LiveStateAssembler(carID: carID)
        // Bytes, not `bytes.lines`. `AsyncLineSequence` drops empty lines, and the
        // empty line is what ends a server-sent event — so every reading arrived,
        // was never terminated, and was silently discarded while the stream
        // reported itself connected. Verified: feeding "a\n\nb\n\n" through
        // `.lines` yields two lines and no blank.
        for try await byte in bytes {
            guard let framed = frames.consumeEvent(byte: byte) else { continue }
            recorder?(framed.data)
            if Task.isCancelled { throw CancellationError() }
            switch assembler.consume(framed) {
            case .state(let status):
                continuation.yield(.state(status))
            case .resyncRequired:
                throw ResyncRequired()
            case .ignored:
                continue
            }
        }
    }

    /// One event body as the app's status model.
    ///
    /// The same mapping the request route uses, deliberately: an event carries the
    /// body of `/state`, and a second interpretation of it is a second way for the
    /// numbers on screen to disagree with the car — or, as it did, for every
    /// reading to be discarded while the stream reported itself live.
    static func decode(body: Data, carID: Int, decoder: JSONDecoder = .kilowise) -> StatusDataDTO? {
        try? decoder.decode(BackendEnvelope<BackendStateWrapperDTO>.self, from: body).statusData(carID: carID)
    }
}

/// Reassembles server-sent events from the bytes they arrive as.
///
/// Its own type, and fed bytes rather than lines, for one reason: an event ends
/// with a blank line, and `AsyncLineSequence` does not report blank lines. Built
/// on that, the framing waited forever for a terminator it could never see and
/// dropped every reading — with the connection up and the badge lit. Splitting
/// the bytes here is a dozen lines and it is testable without a socket.
struct EventFraming: Sendable {
    struct FramedEvent: Equatable, Sendable {
        let name: String?
        let id: String?
        let data: Data
    }

    private var event = Data()
    private var eventName: String?
    private var eventID: String?
    private var line = [UInt8]()

    private static let lineFeed: UInt8 = 0x0A
    private static let carriageReturn: UInt8 = 0x0D

    /// Feeds one byte, returning a completed event body when this byte ended one.
    mutating func consume(byte: UInt8) -> Data? {
        consumeEvent(byte: byte)?.data
    }

    /// The body of a completed event, if this line completed one.
    mutating func consume(line: String) -> Data? {
        consumeEvent(line: line)?.data
    }

    /// Feeds one byte, returning the completed framed event (`event`, `id`, `data`)
    /// when this byte ended one.
    mutating func consumeEvent(byte: UInt8) -> FramedEvent? {
        guard byte == Self.lineFeed else {
            line.append(byte)
            return nil
        }
        // A CRLF stream is legal, and the CR is not part of the field value.
        if line.last == Self.carriageReturn { line.removeLast() }
        defer { line.removeAll(keepingCapacity: true) }
        return consumeEvent(line: String(decoding: line, as: UTF8.self))
    }

    /// The completed framed event, if this line completed one.
    mutating func consumeEvent(line: String) -> FramedEvent? {
        guard !line.isEmpty else {
            // A blank line ends an event.
            defer {
                event.removeAll(keepingCapacity: true)
                eventName = nil
                eventID = nil
            }
            guard !event.isEmpty else { return nil }
            return FramedEvent(name: eventName, id: eventID, data: event)
        }
        if line.hasPrefix("data:") {
            // Multiple data lines in one event are concatenated, newline separated, as
            // the specification requires.
            if !event.isEmpty { event.append(Self.lineFeed) }
            event.append(contentsOf: line.dropFirst(5).drop(while: { $0 == " " }).utf8)
        } else if line.hasPrefix("event:") {
            eventName = String(line.dropFirst(6).drop(while: { $0 == " " }))
        } else if line.hasPrefix("id:") {
            eventID = String(line.dropFirst(3).drop(while: { $0 == " " }))
        }
        // Comments (`: keep-alive`) and `retry:` are ignored.
        return nil
    }
}

/// Strict `Sendable` JSON AST used to apply RFC 7396 merge patches to the
/// stream's base state envelope before decoding through the single `BackendState`
/// mapping.
enum JSONValue: Equatable, Sendable, Codable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int64.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .double(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    /// Applies an RFC 7396 JSON Merge Patch.
    ///
    /// A key mapped to `null` removes that key from the target object (which
    /// decodes as `nil` for optional Swift fields), while a non-null empty
    /// object (`{}`) stays an object so nullable blocks like `driving.autopilot`
    /// preserve the distinction between `nil` and a block of `nil` members.
    func applyingMergePatch(_ patch: JSONValue) -> JSONValue {
        guard case .object(let patchFields) = patch else {
            return patch
        }
        var result: [String: JSONValue]
        if case .object(let existing) = self {
            result = existing
        } else {
            result = [:]
        }
        for (key, value) in patchFields {
            if value == .null {
                result.removeValue(forKey: key)
            } else if let current = result[key] {
                result[key] = current.applyingMergePatch(value)
            } else {
                result[key] = JSONValue.object([:]).applyingMergePatch(value)
            }
        }
        return .object(result)
    }
}

/// Folds `state` snapshots and `patch` deltas into decoded `StatusDataDTO`
/// readings while guarding against missing bases or sequence gaps.
struct LiveStateAssembler: Sendable {
    enum Output: Sendable {
        case state(StatusDataDTO)
        case resyncRequired
        case ignored
    }

    private var base: JSONValue?
    private var lastSequence: Int?
    private let carID: Int

    init(carID: Int) {
        self.carID = carID
    }

    mutating func consume(
        _ event: EventFraming.FramedEvent,
        decoder: JSONDecoder = .kilowise
    ) -> Output {
        if let name = event.name, name != "state", name != "patch" {
            return .ignored
        }
        let isPatch = event.name == "patch"
        let sequence = event.id.flatMap(Int.init)

        if !isPatch {
            guard let status = LiveStateStream.decode(body: event.data, carID: carID, decoder: decoder) else {
                return .ignored
            }
            base = try? JSONDecoder().decode(JSONValue.self, from: event.data)
            lastSequence = sequence
            return .state(status)
        }

        guard let currentBase = base else { return .resyncRequired }
        if let sequence, let previous = lastSequence, sequence != previous + 1 {
            return .resyncRequired
        }
        guard let patchValue = try? JSONDecoder().decode(JSONValue.self, from: event.data) else {
            return .resyncRequired
        }
        let merged = currentBase.applyingMergePatch(patchValue)
        guard let mergedData = try? JSONEncoder().encode(merged),
              let status = LiveStateStream.decode(body: mergedData, carID: carID, decoder: decoder) else {
            return .resyncRequired
        }
        base = merged
        if let sequence { lastSequence = sequence }
        return .state(status)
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
