import Foundation
import SwiftData
@testable import Kilowise

/// Answers requests by path, and remembers what was asked.
final class RoutedTransport: HTTPTransport, @unchecked Sendable {
    typealias Route = @Sendable (URLRequest) -> String?

    private let lock = NSLock()
    private var routes: [(suffix: String, body: Route)] = []
    private var recorded: [URLRequest] = []
    private var isDown = false
    private var delays: [(suffix: String, duration: Duration)] = []

    var requests: [URLRequest] { lock.withLock { recorded } }

    func requests(endingWith suffix: String) -> [URLRequest] {
        requests.filter { ($0.url?.path ?? "").hasSuffix(suffix) }
    }

    func on(_ suffix: String, _ body: @escaping Route) {
        lock.withLock {
            routes.removeAll { $0.suffix == suffix }
            routes.append((suffix, body))
        }
    }

    func on(_ suffix: String, _ body: String) { on(suffix) { _ in body } }

    /// Answers this path only after a wait, so a test can act while it is asked.
    func delay(_ suffix: String, by duration: Duration) { lock.withLock { delays.append((suffix, duration)) } }

    /// Every request fails the way an unreachable server does.
    func goOffline(_ offline: Bool = true) { lock.withLock { isDown = offline } }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let (route, down, wait): (Route?, Bool, Duration?) = lock.withLock {
            recorded.append(request)
            let path = request.url?.path ?? ""
            return (
                routes.first { path.hasSuffix($0.suffix) }?.body,
                isDown,
                delays.first { path.hasSuffix($0.suffix) }?.duration
            )
        }
        if let wait {
            // The way `URLSession` reports a cancelled request.
            do { try await Task.sleep(for: wait) } catch { throw URLError(.cancelled) }
        }
        if down { throw URLError(.cannotConnectToHost) }
        let body = route?(request)
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: body == nil ? 404 : 200,
            httpVersion: nil,
            headerFields: ["Content-Type": "application/json"]
        )!
        return (Data((body ?? "{}").utf8), response)
    }
}

/// The account's shared list, held in memory.
final class MemoryUbiquitousStore: UbiquitousStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Data] = [:]

    func data(forKey key: String) -> Data? { lock.withLock { values[key] } }
    func set(_ data: Data?, forKey key: String) { lock.withLock { values[key] = data } }
    @discardableResult func synchronize() -> Bool { true }
}

struct EmptyCredentialStore: CredentialStore {
    func save(_ credentials: StoredCredentials, profileID: UUID) throws {}
    func credentials(profileID: UUID) throws -> StoredCredentials? { nil }
    func delete(profileID: UUID) throws {}
}

/// A notification centre that keeps what it was given.
final class RecordingNotificationCenter: NotificationScheduling, @unchecked Sendable {
    private let lock = NSLock()
    private var scheduled: [String: PlannedIntelligenceNotification] = [:]
    private var history: [String] = []

    var pending: Set<String> { lock.withLock { Set(scheduled.keys) } }
    /// Every identifier ever added, including replacements.
    var added: [String] { lock.withLock { history } }

    func authorization() async -> IntelligenceNotificationAuthorization { .authorized }

    func removePending(identifiers: [String]) {
        lock.withLock { identifiers.forEach { scheduled[$0] = nil } }
    }

    func removeAllPending() { lock.withLock { scheduled.removeAll() } }

    func add(_ planned: PlannedIntelligenceNotification) async throws {
        lock.withLock {
            scheduled[planned.id] = planned
            history.append(planned.id)
        }
    }
}

@MainActor
enum TestSupport {
    static let baseURL = URL(string: "https://backend.invalid")!

    /// In memory, or on disk where what is being tested is a second launch.
    static func container(at url: URL? = nil) throws -> ModelContainer {
        let schema = Schema([
            ServerProfileRecord.self, VehicleRecord.self, DriveRecord.self, ChargeRecord.self,
            DetailCacheRecord.self, BatteryHealthRecord.self, FirmwareUpdateRecord.self,
            GlobalSettingsRecord.self, SyncMetadataRecord.self, TrackRecord.self
        ])
        return try ModelContainer(
            for: schema,
            configurations: [
                url.map { ModelConfiguration(schema: schema, url: $0, cloudKitDatabase: .none) }
                    ?? ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
            ]
        )
    }

    static func defaults(_ name: String = UUID().uuidString) -> UserDefaults {
        let defaults = UserDefaults(suiteName: "tests.\(name)")!
        defaults.removePersistentDomain(forName: "tests.\(name)")
        return defaults
    }

    /// `UserDefaults` may be used from any thread, which the iOS SDK does not say
    /// in a way the compiler can read. The environment and the service share one.
    static func notifications(
        center: RecordingNotificationCenter = RecordingNotificationCenter(), sharing defaults: UserDefaults
    ) -> IntelligenceNotificationService {
        nonisolated(unsafe) let defaults = defaults
        return IntelligenceNotificationService(center: center, defaults: defaults)
    }

    static func profile() -> ServerProfile {
        ServerProfile(
            id: UUID(),
            name: "Garage",
            baseURL: baseURL,
            authenticationMethod: .none,
            allowsLocalHTTP: false
        )
    }

    static func vehicle(_ id: Int, server: UUID, name: String? = nil) -> Vehicle {
        Vehicle(
            serverID: server,
            id: id,
            name: name ?? "Car \(id)",
            model: nil,
            trim: nil,
            totalDrives: nil,
            totalCharges: nil,
            totalUpdates: nil
        )
    }
}
