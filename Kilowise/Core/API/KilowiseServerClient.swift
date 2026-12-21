import Foundation
import SwiftProtobuf

/// All business requests use the v2 Protobuf contract. The independent
/// service liveness probe remains JSON.
struct KilowiseServerClient: VehicleDataAPI, Sendable {
    let baseURL: URL
    let authentication: Authentication
    private let transport: any HTTPTransport
    private let timeout: TimeInterval
    private let driveDetailSupport: DriveDetailSupport
    private let liveStreamSupport: LiveStreamSupport

    /// Ask for the units the server itself is configured for, so the app keeps
    /// rendering in the owner's chosen scale without having to convert.
    ///
    /// Shared with the event stream: readings that arrive by two routes have to be
    /// on the same scale, or a speed changes by a factor of 1.6 depending on
    /// whether the poll or the stream delivered it.
    static let unitSystem = "teslamate"

    init(
        baseURL: URL,
        authentication: Authentication,
        transport: any HTTPTransport = URLSession.shared,
        timeout: TimeInterval = 30,
        driveDetailSupport: DriveDetailSupport = .shared,
        liveStreamSupport: LiveStreamSupport = .shared
    ) {
        self.driveDetailSupport = driveDetailSupport
        self.liveStreamSupport = liveStreamSupport
        self.baseURL = baseURL
        self.authentication = authentication
        self.transport = transport
        self.timeout = timeout
    }

    // MARK: - Probing

    func capabilities() async throws -> BackendCapabilities {
        let response = try await get("v2")
        guard case .discovery(let data) = response.message.body else { throw ClientError.decoding }
        return data.model
    }

    /// Negotiated binary stream extensions for this server. Falls back to
    /// full-frame streaming if `/v2` cannot be probed.
    func liveStreamCapabilities() async -> LiveStreamCapabilities {
        do {
            return try await liveStreamSupport.capabilities(for: baseURL) { try await capabilities() }
        } catch {
            return .fullFrames
        }
    }

    // MARK: - VehicleDataAPI

    func ping() async throws {
        let body = try await request("api/ping", query: [], accept: "application/json")
        guard (try? JSONDecoder().decode(BackendPingDTO.self, from: body))?.message == "pong" else {
            throw ClientError.decoding
        }
    }

    func cars() async throws -> CarsDataDTO {
        let response = try await get("v2/vehicles")
        guard case .vehicles(let data) = response.message.body else { throw ClientError.decoding }
        return CarsDataDTO(cars: data.vehicles.map { $0.backendVehicle.carDTO })
    }

    func car(carID: Int) async throws -> CarsDataDTO {
        let response = try await get("v2/vehicles/\(carID)")
        guard case .vehicle(let data) = response.message.body, data.hasVehicle,
              data.vehicle.id == carID else { throw ClientError.decoding }
        return CarsDataDTO(cars: [data.vehicle.backendVehicle.carDTO])
    }

    func status(carID: Int) async throws -> StatusDataDTO {
        let response = try await get("v2/vehicles/\(carID)/state", query: unitQuery)
        guard case .state(let data) = response.message.body, data.hasState,
              data.state.vehicleID == carID else { throw ClientError.decoding }
        return BackendEnvelope(
            data: BackendStateWrapperDTO(state: data.state.model), meta: response.message.meta.model
        ).statusData(carID: carID)
    }

    private var unitQuery: [URLQueryItem] { [URLQueryItem(name: "units", value: Self.unitSystem)] }

    func drives(carID: Int, page: Int, show: Int = 30, filter: DateRangeFilter = .init()) async throws -> DrivesDataDTO {
        // The backend paginates by cursor, which is strictly better but has no
        // page number. Offsets are emulated by walking cursors, and because the
        // app only ever asks for page 1 in normal use this costs nothing there;
        // a deep page costs one request per page skipped.
        var cursor: String?
        for _ in 1..<max(page, 1) {
            let step = try await drivePage(carID: carID, show: show, filter: filter, cursor: cursor)
            guard let next = step.meta?.page?.next else {
                return DrivesDataDTO(car: CarReferenceDTO(carId: carID, carName: nil), drives: [], units: step.meta?.units?.unitsDTO)
            }
            cursor = next
        }
        let response = try await drivePage(carID: carID, show: show, filter: filter, cursor: cursor)
        return DrivesDataDTO(
            car: CarReferenceDTO(carId: carID, carName: nil),
            drives: response.data.drives.map(\.summaryDTO),
            units: response.meta?.units?.unitsDTO
        )
    }

    private func drivePage(
        carID: Int,
        show: Int,
        filter: DateRangeFilter,
        cursor: String?
    ) async throws -> BackendEnvelope<BackendDriveListDTO> {
        var query = [
            URLQueryItem(name: "limit", value: String(min(max(show, 1), 500))),
            URLQueryItem(name: "units", value: Self.unitSystem)
        ]
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        query.append(contentsOf: filter.backendQuery)
        let response = try await get("v2/vehicles/\(carID)/drives", query: query)
        guard case .drives(let data) = response.message.body else { throw ClientError.decoding }
        return BackendEnvelope(
            data: BackendDriveListDTO(drives: data.drives.map(\.model)), meta: response.message.meta.model
        )
    }

    func drive(carID: Int, driveID: Int) async throws -> DriveDataDTO {
        let response = try await driveResponse(carID, driveID, .full)
        return DriveDataDTO(
            car: CarReferenceDTO(carId: carID, carName: nil),
            drive: try response.drive(expectedID: driveID).drive, units: response.units
        )
    }

    private func driveResponse(_ carID: Int, _ driveID: Int, _ mode: DriveDetailMode) async throws -> ProtobufResponse {
        try await get("v2/vehicles/\(carID)/drives/\(driveID)", query: unitQuery + [
            URLQueryItem(name: "samples", value: "true"),
            URLQueryItem(name: "detail", value: mode.rawValue)
        ])
    }

    func drive(carID: Int, driveID: Int, detail: DriveDetailMode) async throws -> DriveDetailResult {
        try await driveResponse(carID, driveID, detail).drive(expectedID: driveID)
    }

    func drives(carID: Int, ids: [Int], detail: DriveDetailMode) async throws -> [DriveDetailResult] {
        var seen = Set<Int>()
        let unique = ids.filter { seen.insert($0).inserted }
        guard !unique.isEmpty else { return [] }
        let limit: Int?
        do {
            limit = try await driveDetailSupport.batchLimit(for: baseURL) { try await capabilities() }
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            limit = nil
        }
        guard let limit else { return try await drivesOneAtATime(carID: carID, ids: unique, detail: detail) }

        var results: [DriveDetailResult] = []
        for start in stride(from: 0, to: unique.count, by: limit) {
            let chunk = unique[start..<min(start + limit, unique.count)]
            let response = try await get(
                "v2/vehicles/\(carID)/drives/details",
                query: [
                    URLQueryItem(name: "ids", value: chunk.map(String.init).joined(separator: ",")),
                    URLQueryItem(name: "detail", value: detail.rawValue),
                    URLQueryItem(name: "units", value: Self.unitSystem)
                ]
            )
            guard case .batch(let batch) = response.message.body else { throw ClientError.decoding }
            var remaining = Set(chunk)
            for bytes in batch.items {
                let item = try ProtobufResponse(bytes).drive()
                guard remaining.remove(item.drive.driveId) != nil else { throw ClientError.decoding }
                results.append(item)
            }
        }
        return results
    }

    func charges(carID: Int, page: Int, show: Int = 30, filter: DateRangeFilter = .init()) async throws -> ChargesDataDTO {
        var cursor: String?
        for _ in 1..<max(page, 1) {
            let step = try await chargePage(carID: carID, show: show, filter: filter, cursor: cursor)
            guard let next = step.meta?.page?.next else {
                return ChargesDataDTO(car: CarReferenceDTO(carId: carID, carName: nil), charges: [], units: step.meta?.units?.unitsDTO)
            }
            cursor = next
        }
        let response = try await chargePage(carID: carID, show: show, filter: filter, cursor: cursor)
        return ChargesDataDTO(
            car: CarReferenceDTO(carId: carID, carName: nil),
            charges: response.data.charges.map(\.summaryDTO),
            units: response.meta?.units?.unitsDTO
        )
    }

    private func chargePage(
        carID: Int,
        show: Int,
        filter: DateRangeFilter,
        cursor: String?
    ) async throws -> BackendEnvelope<BackendChargeListDTO> {
        var query = [
            URLQueryItem(name: "limit", value: String(min(max(show, 1), 500))),
            URLQueryItem(name: "units", value: Self.unitSystem)
        ]
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        query.append(contentsOf: filter.backendQuery)
        let response = try await get("v2/vehicles/\(carID)/charges", query: query)
        guard case .charges(let data) = response.message.body else { throw ClientError.decoding }
        return BackendEnvelope(
            data: BackendChargeListDTO(charges: data.charges.map(\.model)), meta: response.message.meta.model
        )
    }

    func charge(carID: Int, chargeID: Int) async throws -> ChargeDataDTO {
        try await get(
            "v2/vehicles/\(carID)/charges/\(chargeID)",
            query: unitQuery + [URLQueryItem(name: "samples", value: "true")]
        ).charge(carID: carID, expectedID: chargeID)
    }

    func currentCharge(carID: Int) async throws -> ChargeDataDTO {
        try await get("v2/vehicles/\(carID)/charges/active", query: unitQuery).charge(carID: carID)
    }

    func batteryHealth(carID: Int) async throws -> BatteryHealthDataDTO {
        let response = try await get("v2/vehicles/\(carID)/battery", query: unitQuery)
        guard case .battery(let data) = response.message.body, data.hasBattery else { throw ClientError.decoding }
        return BatteryHealthDataDTO(
            car: CarReferenceDTO(carId: carID, carName: nil),
            batteryHealth: data.battery.model.healthDTO(units: response.message.meta.model.units),
            units: response.units
        )
    }

    func updates(carID: Int) async throws -> UpdatesDataDTO {
        let response = try await get("v2/vehicles/\(carID)/updates")
        guard case .updates(let data) = response.message.body else { throw ClientError.decoding }
        return UpdatesDataDTO(
            car: CarReferenceDTO(carId: carID, carName: nil), updates: data.updates.map { $0.model.updateDTO }
        )
    }

    func globalSettings() async throws -> GlobalSettingsDataDTO {
        let response = try await get("v2/settings")
        guard case .settings(let data) = response.message.body else { throw ClientError.decoding }
        return GlobalSettingsDataDTO(
            settings: GlobalSettingsDTO(teslamateUnits: data.hasSettings ? data.settings.model.units?.unitsDTO : nil)
        )
    }

    func totals(carID: Int) async throws -> BackendTotals {
        let response = try await get("v2/vehicles/\(carID)/totals", query: unitQuery)
        guard case .totals(let data) = response.message.body, data.hasTotals else { throw ClientError.decoding }
        return data.totals.model
    }

    /// The driven path, aggregated and simplified by the server.
    ///
    /// 1.7 million position rows cannot be paged onto a phone, and they do not
    /// need to be: the server groups them per drive, drops the points that lie on
    /// a line their neighbours already describe, and answers with a few hundred
    /// kilobytes. One request replaces what would otherwise be hundreds.
    /// - Parameters:
    ///   - filter: Narrows the window. Used by the live map to ask for nothing but
    ///     the drive in progress.
    ///   - minimumSegmentPoints: Segments shorter than this are dropped as noise.
    ///     Worth lowering when the window is a single drive that has only just
    ///     started, where the default would discard the first few positions.
    func track(
        carID: Int,
        every: Int = 10,
        maxPoints: Int = 24_000,
        filter: DateRangeFilter = .init(),
        minimumSegmentPoints: Int? = nil, dedupe: Bool = false
    ) async throws -> [[CoordinateDTO]] {
        try await trackResponse(carID: carID, every: every, maxPoints: maxPoints, filter: filter,
                                minimumSegmentPoints: minimumSegmentPoints, dedupe: dedupe).track()
    }

    func trackResponse(
        carID: Int, every: Int = 10, maxPoints: Int = 24_000,
        filter: DateRangeFilter = .init(), minimumSegmentPoints: Int? = nil, dedupe: Bool = false
    ) async throws -> ProtobufResponse {
        var query = [
            URLQueryItem(name: "every", value: String(every)),
            URLQueryItem(name: "max_points", value: String(maxPoints))
        ]
        if dedupe { query.append(URLQueryItem(name: "dedupe", value: "true")) }
        if let minimumSegmentPoints {
            query.append(URLQueryItem(name: "min_segment_points", value: String(minimumSegmentPoints)))
        }
        query.append(contentsOf: filter.backendQuery)
        return try await get("v2/vehicles/\(carID)/track", query: query)
    }

    // MARK: - Transport

    private func get(_ path: String, query: [URLQueryItem] = []) async throws -> ProtobufResponse {
        let bytes = try await request(path, query: query, accept: ProtobufResponse.mediaType)
        return try ProtobufResponse(bytes)
    }

    private func request(_ path: String, query: [URLQueryItem], accept: String) async throws -> Data {
        guard var components = URLComponents(url: baseURL.appending(path: path), resolvingAgainstBaseURL: false) else {
            throw ClientError.invalidConfiguration
        }
        components.queryItems = query.isEmpty ? nil : query
        guard let url = components.url else { throw ClientError.invalidConfiguration }

        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "GET"
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        authentication.apply(to: &request)

        let maximumAttempts = 2
        var attempt = 0
        while true {
            do {
                try Task.checkCancellation()
                let (data, response) = try await transport.data(for: request)
                guard let http = response as? HTTPURLResponse else { throw ClientError.transport }
                try Self.validate(http.statusCode, body: data)
                guard http.mimeType == accept else { throw ClientError.decoding }
                return data

            } catch is CancellationError { throw CancellationError() }
            catch let error as ClientError {
                guard error.isRetryable, attempt < maximumAttempts else { throw error }
                attempt += 1
                try await Task.sleep(for: .milliseconds(250 * attempt))
            } catch {
                guard attempt < maximumAttempts else { throw ClientError.transport }
                attempt += 1
                try await Task.sleep(for: .milliseconds(250 * attempt))
            }
        }
    }

    /// Maps a status code to an error, preferring the server's own explanation.
    ///
    /// The backend answers failures as typed problem messages, whose `detail`
    /// is written for a person — far more useful than a generic status message.
    private static func validate(_ code: Int, body: Data) throws {
        guard !(200..<300).contains(code) else { return }
        let detail = (try? KWProblemBody(serializedBytes: body))?.detail.nilIfEmpty
        switch code {
        case 401: throw ClientError.badToken
        case 403: throw ClientError.forbidden
        case 404: throw ClientError.notFound
        case 422: throw ClientError.serverMessage(detail ?? "The server rejected a parameter.")
        case 429: throw ClientError.rateLimited
        case 500, 502, 503, 504:
            if let detail { throw ClientError.serverMessage(detail) }
            throw ClientError.backendUnavailable
        default: throw ClientError.unexpectedStatus(code)
        }
    }

    private static var userAgent: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1"
        return "Kilowise/\(version)"
    }
}

extension BackendEnvelope where T == BackendStateWrapperDTO {
    /// The app's status model, from the backend's own state body.
    ///
    /// Shared by the request route and the event stream. They used to each decode
    /// the body themselves, and only one of them decoded the shape the backend
    /// actually sends — so the stream connected, reported itself live, and threw
    /// every reading away, leaving a poll every thirty seconds as the only thing
    /// that moved the numbers.
    func statusData(carID: Int) -> StatusDataDTO {
        var status = data.state.vehicleStatus
        var observedAt: Date?
        if status.isDriving, let freshness = meta?.freshness {
            // Use server-measured age to tolerate different phone/server clocks.
            let now = Date.now
            observedAt = freshness.ageSeconds.map { now - max(0, $0) } ?? freshness.observedAt?.value
            if freshness.stale == true || now.timeIntervalSince(observedAt ?? now) >= VehicleStatus.driveTimeout {
                status = status.offlineSnapshot(lastSeen: observedAt)
            }
        }
        return StatusDataDTO(
            car: CarReferenceDTO(carId: carID, carName: data.state.name),
            status: status,
            units: meta?.units?.unitsDTO,
            isLiveSourceConnected: meta?.live?.connected,
            drivingObservedAt: observedAt
        )
    }
}

private extension ClientError {
    var isRetryable: Bool {
        switch self {
        case .transport, .backendUnavailable, .rateLimited: true
        default: false
        }
    }
}

private extension DateRangeFilter {
    /// The backend's snake_case parameters, replacing TeslaMateApi's camelCase.
    var backendQuery: [URLQueryItem] {
        var items: [URLQueryItem] = []
        let formatter = ISO8601DateFormatter()
        if let start { items.append(URLQueryItem(name: "start_date", value: formatter.string(from: start))) }
        if let end { items.append(URLQueryItem(name: "end_date", value: formatter.string(from: end))) }
        if let location = location?.nilIfEmpty { items.append(URLQueryItem(name: "location", value: location)) }
        if let minimumDistance { items.append(URLQueryItem(name: "min_distance", value: String(minimumDistance))) }
        if let maximumDistance { items.append(URLQueryItem(name: "max_distance", value: String(maximumDistance))) }
        return items
    }
}

/// Whether each server supports delta patches and adaptive throttling on `/stream`.
///
/// Probed once per server URL from `/v2`. A failed probe is not cached so a
/// transient outage does not permanently lock a server into full frames.
struct LiveStreamCapabilities: Equatable, Sendable {
    let supportsDelta: Bool
    let supportsAdaptive: Bool

    static let fullFrames = LiveStreamCapabilities(supportsDelta: false, supportsAdaptive: false)
}

actor LiveStreamSupport {
    static let shared = LiveStreamSupport()

    private var cached: [URL: LiveStreamCapabilities] = [:]

    func capabilities(
        for server: URL,
        probe: @Sendable () async throws -> BackendCapabilities
    ) async throws -> LiveStreamCapabilities {
        if let known = cached[server] { return known }
        let caps = try await probe()
        let resolved = LiveStreamCapabilities(
            supportsDelta: caps.supportsDeltaStream,
            supportsAdaptive: caps.supportsAdaptiveStream
        )
        cached[server] = resolved
        return resolved
    }
}

/// Whether each server can send several drives at once, asked once per server.
///
/// The answer comes from `/v2`, which says nothing that changes while the app
/// runs. A failed probe is not remembered, so the next batch asks again.
actor DriveDetailSupport {
    static let shared = DriveDetailSupport()

    /// A stored nil means the server was asked and cannot batch.
    private var limits: [URL: Int?] = [:]

    func batchLimit(for server: URL, probe: @Sendable () async throws -> BackendCapabilities) async throws -> Int? {
        if let known = limits[server] { return known }
        let limit = try await probe().driveBatchLimit
        limits[server] = .some(limit)
        return limit
    }
}
