import Foundation
import Network

/// A loopback HTTP server that speaks `text/event-stream`.
///
/// Exists because every unit test of the stream passed while the feature was
/// completely broken. The framing was tested against strings the test itself
/// produced, and the one thing nobody tested was whether the bytes a real server
/// sends, read back through a real `URLSession`, ever became a reading. They did
/// not: `AsyncLineSequence` does not report the blank line that ends an event, so
/// every reading was discarded with the connection up and the badge lit.
///
/// So this serves real bytes over a real socket, and the tests assert that a
/// reading comes out the other end.
/// Safe to hand to the sending closures, which run off the test's thread: every
/// piece of mutable state lives behind the lock in `State`.
final class FakeEventStreamServer: @unchecked Sendable {
    /// The port the listener bound to.
    private(set) var port: UInt16 = 0

    private let listener: NWListener
    private let queue = DispatchQueue(label: "fake-sse-server")
    private let ready = DispatchSemaphore(value: 0)

    private let state = State()

    /// Guards the connection and the recorded request across the listener's queue
    /// and the test's thread.
    private final class State: @unchecked Sendable {
        private let lock = NSLock()
        private var connection: NWConnection?
        private var request = Data()
        private var streamRequests: [String] = []
        private var listenerReadySignaled = false
        private var listenerFailed = false

        func adopt(_ connection: NWConnection, requestText: String) {
            lock.lock(); defer { lock.unlock() }
            self.connection = connection
            self.streamRequests.append(requestText)
        }

        func dropCurrent() -> NWConnection? {
            lock.lock(); defer { lock.unlock() }
            let active = connection
            connection = nil
            return active
        }

        func current() -> NWConnection? {
            lock.lock(); defer { lock.unlock() }
            return connection
        }

        func connectionCount() -> Int {
            lock.lock(); defer { lock.unlock() }
            return streamRequests.count
        }

        func recordedStreamRequests() -> [String] {
            lock.lock(); defer { lock.unlock() }
            return streamRequests
        }

        func append(request bytes: Data) {
            lock.lock(); defer { lock.unlock() }
            request.append(bytes)
        }

        func requestText() -> String {
            lock.lock(); defer { lock.unlock() }
            return String(decoding: request, as: UTF8.self)
        }

        func markListenerOutcome(failed: Bool) -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard !listenerReadySignaled else { return false }
            listenerReadySignaled = true
            listenerFailed = failed
            return true
        }

        func didListenerFail() -> Bool {
            lock.lock(); defer { lock.unlock() }
            return listenerFailed
        }
    }

    private static let headerTerminator = Data("\r\n\r\n".utf8)

    private static func receiveHTTPRequest(
        on connection: NWConnection,
        accumulated: Data = Data(),
        completion: @escaping @Sendable (Data) -> Void
    ) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8_192) { data, _, isComplete, error in
            var buffer = accumulated
            if let data { buffer.append(data) }
            if buffer.range(of: headerTerminator) != nil || isComplete || error != nil || buffer.count >= 65_536 {
                completion(buffer)
                return
            }
            receiveHTTPRequest(on: connection, accumulated: buffer, completion: completion)
        }
    }

    /// - Parameters:
    ///   - statusLine: overridden by the tests that need a failure.
    ///   - discoveryJSON: optional body served for `GET /v1` so capability
    ///     negotiation tests can advertise `live_stream` features.
    init(statusLine: String = "HTTP/1.1 200 OK", discoveryJSON: String? = nil) throws {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        // Pin explicitly to IPv4 loopback so the listener matches `http://127.0.0.1:<port>`
        // without wildcard dual-stack interface negotiation quirks on iOS Simulator.
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [state, queue] connection in
            connection.start(queue: queue)
            // Read the complete HTTP request headers first, and route on them. The app
            // makes other requests to the same host — it fetches `/v1` or the drive's
            // route — and treating whichever socket arrived last as the event stream
            // sends the readings down the wrong connection.
            Self.receiveHTTPRequest(on: connection) { data in
                guard !data.isEmpty else {
                    connection.cancel()
                    return
                }
                state.append(request: data)
                let request = String(decoding: data, as: UTF8.self)
                if let discoveryJSON,
                   let firstLine = request.split(separator: "\r\n", maxSplits: 1).first,
                   firstLine.hasPrefix("GET /v1 ") || firstLine.hasPrefix("GET /v1?") {
                    let body = Data(discoveryJSON.utf8)
                    let ok = [
                        "HTTP/1.1 200 OK",
                        "Content-Type: application/json",
                        "Content-Length: \(body.count)",
                        "Connection: close",
                        "",
                        ""
                    ].joined(separator: "\r\n")
                    var response = Data(ok.utf8)
                    response.append(body)
                    connection.send(
                        content: response,
                        completion: .contentProcessed { _ in connection.cancel() }
                    )
                    return
                }
                guard request.contains("/stream") else {
                    let notFound = [
                        "HTTP/1.1 404 Not Found",
                        "Content-Type: application/json",
                        "Content-Length: 2",
                        "Connection: close",
                        "",
                        "{}"
                    ].joined(separator: "\r\n")
                    connection.send(
                        content: Data(notFound.utf8),
                        completion: .contentProcessed { _ in connection.cancel() }
                    )
                    return
                }
                let isSuccess = statusLine.contains(" 200 ")
                var headers = [statusLine, "Cache-Control: no-store", "Connection: close"]
                if isSuccess {
                    headers.append("Content-Type: text/event-stream")
                } else {
                    // A refusal is a complete response. Without a length,
                    // `URLSession` waits for a body that is never coming and the
                    // failure looks like a hang rather than a 401.
                    headers.append("Content-Type: application/json")
                    headers.append("Content-Length: 0")
                }
                headers.append(contentsOf: ["", ""])
                // Adopt the stream connection only after the response headers are
                // processed on the listener queue so a test's first `send(...)` can
                // never race ahead of `HTTP/1.1 200 OK`.
                connection.send(
                    content: Data(headers.joined(separator: "\r\n").utf8),
                    completion: .contentProcessed { error in
                        if isSuccess {
                            if error == nil {
                                state.adopt(connection, requestText: request)
                            }
                        } else {
                            connection.cancel()
                        }
                    }
                )
            }
        }
        listener.stateUpdateHandler = { [ready, state] listenerState in
            switch listenerState {
            case .ready:
                if state.markListenerOutcome(failed: false) {
                    ready.signal()
                }
            case .failed:
                if state.markListenerOutcome(failed: true) {
                    ready.signal()
                }
            default:
                break
            }
        }
        listener.start(queue: queue)
        guard ready.wait(timeout: .now() + 5) == .success,
              !state.didListenerFail(),
              let bound = listener.port else {
            listener.cancel()
            throw Failure.didNotStart
        }
        port = bound.rawValue
    }

    enum Failure: Error { case didNotStart, noConnection }

    var baseURL: URL { URL(string: "http://127.0.0.1:\(port)")! }

    /// Whether a client has connected to the event stream yet.
    ///
    /// Tests wait on this rather than sleeping. Sleeping is worse than slow here:
    /// the app's stream loop runs on the main actor, so a test that blocks the main
    /// thread waiting for a connection prevents the connection from ever being
    /// made, and the deadlock reads as a broken app.
    var hasClient: Bool { state.current() != nil }

    /// How many `/stream` connections this listener has accepted so far.
    var streamConnectionCount: Int { state.connectionCount() }

    /// Each `/stream` request received by this listener, in connection order.
    var streamRequests: [String] { state.recordedStreamRequests() }

    /// The request line and headers the client sent, once it has connected.
    func recordedRequest(timeout: TimeInterval = 5) -> String {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline, state.current() == nil {
            usleep(20_000)
        }
        return state.requestText()
    }

    /// Writes one complete `state` event, blank line and all.
    func send(state json: String, id: Int? = nil) {
        if let id {
            write("id: \(id)\nevent: state\ndata: \(json)\n\n")
        } else {
            write("event: state\ndata: \(json)\n\n")
        }
    }

    /// Writes one complete `patch` event, blank line and all.
    func send(patch json: String, id: Int? = nil) {
        if let id {
            write("id: \(id)\nevent: patch\ndata: \(json)\n\n")
        } else {
            write("event: patch\ndata: \(json)\n\n")
        }
    }

    /// A keep-alive comment, which must not be mistaken for a reading.
    func sendKeepAlive() {
        write(": keep-alive\n\n")
    }

    /// Raw bytes, for the tests that split an event across two writes.
    ///
    /// Never blocks: see `hasClient`. Serialized on `queue` to preserve strict
    /// ordering relative to header transmission and `dropConnection()`.
    func write(_ text: String) {
        let payload = Data(text.utf8)
        queue.async { [state] in
            state.current()?.send(content: payload, completion: .idempotent)
        }
    }

    /// Drops the connection, as a tunnel does.
    func dropConnection() {
        queue.async { [state] in
            state.dropCurrent()?.cancel()
        }
    }

    func stop() {
        state.dropCurrent()?.cancel()
        listener.cancel()
    }
}
