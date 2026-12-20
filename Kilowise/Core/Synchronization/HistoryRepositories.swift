import Foundation
import SwiftData

@MainActor
protocol DriveRepositoryProtocol {
    func cached(serverID: UUID, carID: Int) -> [DriveRecord]
    func refresh(client: any VehicleDataAPI, serverID: UUID, carID: Int, page: Int, filter: DateRangeFilter) async throws -> [DriveRecord]
    /// The client is only made when the drive is not stored here already: making one
    /// reads the keychain, and what is on the phone has to open without it.
    func detail(client: @autoclosure () throws -> any VehicleDataAPI, serverID: UUID, carID: Int, driveID: Int) async throws -> DriveDetailResult
}

@MainActor
final class DriveRepository: DriveRepositoryProtocol {
    private let context: ModelContext
    init(context: ModelContext) { self.context = context }

    // Version only the sampled payload, keeping the existing cache key and offline copy.
    private static let sampledKind = "drive.sampled.v2"

    func cached(serverID: UUID, carID: Int) -> [DriveRecord] { cached(serverID: serverID, carID: carID, limit: 500) }

    /// Newest first. No limit means the whole history, which is what a list or a
    /// total over a chosen period has to be worked out from.
    func cached(serverID: UUID, carID: Int, limit: Int?) -> [DriveRecord] {
        let server = serverID.uuidString
        var descriptor = FetchDescriptor<DriveRecord>(
            predicate: #Predicate { $0.serverID == server && $0.carID == carID },
            sortBy: [SortDescriptor(\.startDate, order: .reverse)]
        )
        if let limit { descriptor.fetchLimit = limit }
        return (try? context.fetch(descriptor)) ?? []
    }

    /// The most recent drive that has ended.
    func latest(serverID: UUID, carID: Int) -> DriveRecord? {
        cachedCompleted(serverID: serverID, carID: carID, limit: 1).first
    }

    /// Newest completed drives, newest first.
    func cachedCompleted(serverID: UUID, carID: Int, limit: Int) -> [DriveRecord] {
        guard limit > 0 else { return [] }
        let server = serverID.uuidString
        var descriptor = FetchDescriptor<DriveRecord>(
            predicate: #Predicate { $0.serverID == server && $0.carID == carID && $0.endDate != nil },
            sortBy: [SortDescriptor(\.startDate, order: .reverse)]
        )
        descriptor.fetchLimit = limit
        return (try? context.fetch(descriptor)) ?? []
    }

    func refresh(client: any VehicleDataAPI, serverID: UUID, carID: Int, page: Int, filter: DateRangeFilter) async throws -> [DriveRecord] {
        let response = try await client.drives(carID: carID, page: page, show: 30, filter: filter)
        for dto in response.drives {
            let key = DriveRecord.key(serverID: serverID, carID: carID, id: dto.driveId)
            let descriptor = FetchDescriptor<DriveRecord>(predicate: #Predicate { $0.cacheKey == key })
            if let existing = try context.fetch(descriptor).first {
                existing.startDate = dto.startDate?.value; existing.endDate = dto.endDate?.value
                existing.startAddress = dto.startAddress; existing.endAddress = dto.endAddress
                existing.distance = dto.odometerDetails?.odometerDistance; existing.durationMinutes = dto.durationMin
                existing.speedMax = dto.speedMax; existing.speedAverage = dto.speedAvg
                existing.energy = dto.energyConsumedNet; existing.efficiency = dto.consumptionNet; existing.updatedAt = .now
                existing.apply(dto)
            } else { context.insert(DriveRecord(serverID: serverID, carID: carID, dto: dto)) }
        }
        try context.save()
        return cached(serverID: serverID, carID: carID)
    }

    /// The stored payload for a drive, still encoded.
    ///
    /// For the history rows, which want a route and not a decoded drive: decoding
    /// twenty thousand samples belongs off the main actor, and this hands over the
    /// bytes so it can happen there.
    func cachedDetailPayload(serverID: UUID, carID: Int, driveID: Int) -> Data? {
        cachedDetail(serverID: serverID, carID: carID, driveID: driveID)?.payload
    }

    private func cachedDetail(serverID: UUID, carID: Int, driveID: Int) -> DetailCacheRecord? {
        let key = DriveRecord.key(serverID: serverID, carID: carID, id: driveID)
        let descriptor = FetchDescriptor<DetailCacheRecord>(predicate: #Predicate { $0.cacheKey == key })
        return try? context.fetch(descriptor).first
    }

    /// The drive as listed, for the page to show while its detail loads.
    func record(serverID: UUID, carID: Int, driveID: Int) -> DriveRecord? {
        let key = DriveRecord.key(serverID: serverID, carID: carID, id: driveID)
        let descriptor = FetchDescriptor<DriveRecord>(predicate: #Predicate { $0.cacheKey == key })
        return try? context.fetch(descriptor).first
    }

    /// What is kept here, sampled or full, or else the sampled drive from the server.
    /// Decoded away from the main actor: a long drive is twenty thousand samples.
    func detail(client: @autoclosure () throws -> any VehicleDataAPI, serverID: UUID, carID: Int, driveID: Int) async throws -> DriveDetailResult {
        if let kept = await decodedDetail(serverID: serverID, carID: carID, driveID: driveID) { return kept }
        return try await fetchAndKeep(client: client(), serverID: serverID, carID: carID, driveID: driveID)
    }

    /// Before climate polls were preserved, sampled drives used the same kind as
    /// full drives. Refresh those only after the cached detail is on screen.
    func refreshLegacySample(
        client: @autoclosure () throws -> any VehicleDataAPI, serverID: UUID, carID: Int, driveID: Int
    ) async throws -> DriveDetailResult? {
        guard let kept = cachedDetail(serverID: serverID, carID: carID, driveID: driveID),
              kept.isSampled, kept.kind == "drive" else { return nil }
        let result = try await client().drive(carID: carID, driveID: driveID, detail: .sampled)
        try Task.checkCancellation()
        guard result.drive.endDate?.value != nil, kept.isSampled else { return nil }
        try keep(result, serverID: serverID, carID: carID)
        return result
    }

    /// Every sample, for the full-screen map: from here if the full drive is kept,
    /// otherwise from the server, replacing a sampled copy.
    func fullDetail(client: @autoclosure () throws -> any VehicleDataAPI, serverID: UUID, carID: Int, driveID: Int) async throws -> DriveDetailResult {
        if let kept = await decodedDetail(serverID: serverID, carID: carID, driveID: driveID), !kept.isSampled { return kept }
        return try await fetchAndKeep(client: client(), serverID: serverID, carID: carID, driveID: driveID, detail: .full)
    }

    private func decodedDetail(serverID: UUID, carID: Int, driveID: Int) async -> DriveDetailResult? {
        guard let record = cachedDetail(serverID: serverID, carID: carID, driveID: driveID) else { return nil }
        let payload = record.payload
        return await Task.detached(priority: .userInitiated) {
            try? ProtobufResponse(payload).drive(expectedID: driveID)
        }.value
    }

    /// Asks the server for a drive and keeps it once it has ended, so that it is
    /// downloaded once however many times it is drawn or opened.
    func fetchAndKeep(
        client: any VehicleDataAPI, serverID: UUID, carID: Int, driveID: Int, detail: DriveDetailMode = .sampled
    ) async throws -> DriveDetailResult {
        let result = try await client.drive(carID: carID, driveID: driveID, detail: detail)
        try keep(result, serverID: serverID, carID: carID)
        return result
    }

    /// Keeps a drive that has ended. A drive still in progress is not kept: it
    /// would be missing the rest. A full copy replaces a sampled one, never the
    /// other way round.
    private func keep(_ result: DriveDetailResult, serverID: UUID, carID: Int) throws {
        let detail = result.drive
        guard detail.endDate?.value != nil else { return }
        let kept = cachedDetail(serverID: serverID, carID: carID, driveID: detail.driveId)
        if let kept, !kept.isSampled || (result.isSampled && kept.kind != "drive") { return }
        let payload = try result.wireData ?? LocalProtobuf.encode(detail, sampled: result.isSampled)
        let kind = result.isSampled ? Self.sampledKind : "drive"
        if let kept {
            kept.payload = payload
            kept.kind = kind
            kept.isSampled = result.isSampled
            kept.cachedAt = .now
        } else {
            let key = DriveRecord.key(serverID: serverID, carID: carID, id: detail.driveId)
            context.insert(DetailCacheRecord(
                key: key, serverID: serverID, carID: carID, kind: kind, backendID: detail.driveId,
                payload: payload, completed: true, isSampled: result.isSampled
            ))
        }
        try context.save()
    }

    /// Keeps a batch of ended drives, encoding payloads and simplifying routes
    /// off the main actor before writing to SwiftData in a single save.
    @discardableResult
    func keepBatch(_ results: [DriveDetailResult], serverID: UUID, carID: Int) async -> Int {
        let ended = results.filter { $0.drive.endDate?.value != nil }
        guard !ended.isEmpty else { return 0 }

        var toEncode: [DriveDetailResult] = []
        var seenIDs = Set<Int>()
        for result in ended {
            let driveID = result.drive.driveId
            guard seenIDs.insert(driveID).inserted else { continue }
            if let kept = cachedDetail(serverID: serverID, carID: carID, driveID: driveID),
               !kept.isSampled || result.isSampled {
                continue
            }
            toEncode.append(result)
        }
        guard !toEncode.isEmpty else { return 0 }
        let itemsToEncode = toEncode

        let encoded: [(DriveDetailResult, Data, [CoordinateDTO])] = await Task.detached(priority: .utility) {
            return itemsToEncode.compactMap { result in
                guard !Task.isCancelled,
                      let payload = try? (result.wireData ?? LocalProtobuf.encode(result.drive, sampled: result.isSampled)) else { return nil }
                let simplified = RouteSimplifier.simplify(
                    result.drive.driveDetails.map(\.coordinate),
                    tolerance: HistoryPreviews.routeTolerance
                )
                return (result, payload, simplified)
            }
        }.value

        guard !Task.isCancelled, !encoded.isEmpty else { return 0 }

        var written = 0
        for (result, payload, simplified) in encoded {
            let driveID = result.drive.driveId
            let key = DriveRecord.key(serverID: serverID, carID: carID, id: driveID)
            if let kept = cachedDetail(serverID: serverID, carID: carID, driveID: driveID) {
                guard kept.isSampled, !result.isSampled else { continue }
                kept.payload = payload
                kept.kind = "drive"
                kept.isSampled = false
                kept.cachedAt = .now
                written += 1
            } else {
                context.insert(DetailCacheRecord(
                    key: key, serverID: serverID, carID: carID,
                    kind: result.isSampled ? Self.sampledKind : "drive", backendID: driveID,
                    payload: payload, completed: true, isSampled: result.isSampled
                ))
                written += 1
            }
            if !simplified.isEmpty {
                HistoryPreviews.shared.store(route: simplified, for: key)
            }
        }
        guard written > 0 else { return 0 }
        do {
            try context.save()
            return written
        } catch {
            return 0
        }
    }

    /// Fetches the newest ended drives that are not kept here yet, sampled and in
    /// as few requests as the server allows, so the ones most likely to be opened
    /// next open without waiting.
    ///
    /// Stops at the first failure: a server that cannot answer one request will
    /// not answer the next either. Returns how many were kept.
    func prefetchRecent(
        client: any VehicleDataAPI,
        serverID: UUID,
        carID: Int,
        limit: Int,
        batcher: DriveDetailBatcher = .shared
    ) async -> Int {
        let server = serverID.uuidString
        var descriptor = FetchDescriptor<DriveRecord>(
            predicate: #Predicate { $0.serverID == server && $0.carID == carID && $0.endDate != nil },
            sortBy: [SortDescriptor(\.startDate, order: .reverse)]
        )
        descriptor.fetchLimit = limit * 4
        let candidates = ((try? context.fetch(descriptor)) ?? []).map(\.driveID)
        let missing = Array(candidates
            .filter { cachedDetail(serverID: serverID, carID: carID, driveID: $0) == nil }
            .prefix(limit))
        guard !missing.isEmpty, !Task.isCancelled else { return 0 }
        let repository = self
        @MainActor final class KeptCounter { var value = 0 }
        let kept = KeptCounter()
        _ = await batcher.prefetch(
            serverID: serverID,
            carID: carID,
            driveIDs: missing,
            client: client,
            persist: { @MainActor fetched in
                kept.value = await repository.keepBatch(fetched, serverID: serverID, carID: carID)
            }
        )
        return kept.value
    }
}

/// Coalesces concurrent drive-detail requests for scrolling list thumbnails
/// into batched `detail=sampled` fetches, deduplicates against both sibling
/// rows and background prefetches, and cancels unneeded work when rows leave
/// the viewport.
actor DriveDetailBatcher {
    static let shared = DriveDetailBatcher()

    typealias PersistHandler = @Sendable ([DriveDetailResult]) async -> Void

    private struct Scope: Hashable, Sendable {
        let serverID: UUID
        let carID: Int
    }

    private struct DriveKey: Hashable, Sendable {
        let scope: Scope
        let driveID: Int
    }

    private struct PendingBucket {
        var order: [Int] = []
        var waiters: [Int: [UUID: CheckedContinuation<DriveDetailResult?, Never>]] = [:]
        var client: (any VehicleDataAPI)?
        var persist: PersistHandler?
        var timer: Task<Void, Never>?
    }

    private struct InFlightBatch {
        let id = UUID()
        let scope: Scope
        let driveIDs: [Int]
        let isPrefetch: Bool
        var task: Task<Void, Never>?
    }

    private let coalesceWindow: Duration
    private let maxBatchSize: Int
    private var pending: [Scope: PendingBucket] = [:]
    private var inFlightWaiters: [DriveKey: [UUID: CheckedContinuation<DriveDetailResult?, Never>]] = [:]
    private var inFlightBatchByDrive: [DriveKey: UUID] = [:]
    private var batches: [UUID: InFlightBatch] = [:]

    init(coalesceWindow: Duration = .milliseconds(40), maxBatchSize: Int = 20) {
        self.coalesceWindow = coalesceWindow
        self.maxBatchSize = max(1, maxBatchSize)
    }

    /// Requests one sampled drive detail, coalescing with neighbouring rows
    /// requested within `coalesceWindow` or attaching to an already in-flight fetch.
    func fetch(
        serverID: UUID,
        carID: Int,
        driveID: Int,
        client: any VehicleDataAPI,
        persist: @escaping PersistHandler
    ) async -> DriveDetailResult? {
        guard !Task.isCancelled else { return nil }
        let scope = Scope(serverID: serverID, carID: carID)
        let key = DriveKey(scope: scope, driveID: driveID)
        let waiterID = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                enqueue(
                    key: key,
                    waiterID: waiterID,
                    continuation: continuation,
                    client: client,
                    persist: persist
                )
            }
        } onCancel: {
            Task { await self.cancelWaiter(key: key, waiterID: waiterID) }
        }
    }

    /// Runs a background prefetch batch immediately while registering its drive
    /// IDs as in-flight so visible list rows share the same response instead of
    /// issuing duplicate requests.
    func prefetch(
        serverID: UUID,
        carID: Int,
        driveIDs: [Int],
        client: any VehicleDataAPI,
        persist: @escaping PersistHandler
    ) async -> [DriveDetailResult] {
        guard !driveIDs.isEmpty, !Task.isCancelled else { return [] }
        let scope = Scope(serverID: serverID, carID: carID)
        var seen = Set<Int>()
        let toFetch = driveIDs.filter { id in
            guard seen.insert(id).inserted else { return false }
            return inFlightBatchByDrive[DriveKey(scope: scope, driveID: id)] == nil
        }
        guard !toFetch.isEmpty else { return [] }

        var absorbedWaiters: [Int: [UUID: CheckedContinuation<DriveDetailResult?, Never>]] = [:]
        if var bucket = pending[scope] {
            let fetchSet = Set(toFetch)
            for id in toFetch {
                if let waiting = bucket.waiters.removeValue(forKey: id) {
                    absorbedWaiters[id] = waiting
                }
            }
            bucket.order.removeAll { fetchSet.contains($0) }
            if bucket.order.isEmpty {
                bucket.timer?.cancel()
                pending.removeValue(forKey: scope)
            } else {
                pending[scope] = bucket
            }
        }

        let batch = InFlightBatch(scope: scope, driveIDs: toFetch, isPrefetch: true)
        let batchID = batch.id
        for id in toFetch {
            let key = DriveKey(scope: scope, driveID: id)
            inFlightBatchByDrive[key] = batchID
            inFlightWaiters[key] = absorbedWaiters[id] ?? [:]
        }
        batches[batchID] = batch

        let work = Task.detached(priority: .utility) { () -> [DriveDetailResult] in
            let fetched = (try? await client.drives(carID: carID, ids: toFetch, detail: .sampled)) ?? []
            if !fetched.isEmpty, !Task.isCancelled {
                await persist(fetched)
            }
            return fetched
        }

        let fetched = await withTaskCancellationHandler {
            await work.value
        } onCancel: {
            work.cancel()
        }
        completeBatch(batchID: batchID, results: fetched)
        return fetched
    }

    private func enqueue(
        key: DriveKey,
        waiterID: UUID,
        continuation: CheckedContinuation<DriveDetailResult?, Never>,
        client: any VehicleDataAPI,
        persist: @escaping PersistHandler
    ) {
        guard !Task.isCancelled else {
            continuation.resume(returning: nil)
            return
        }

        if inFlightBatchByDrive[key] != nil {
            inFlightWaiters[key, default: [:]][waiterID] = continuation
            return
        }

        var bucket = pending[key.scope] ?? PendingBucket()
        if bucket.waiters[key.driveID] == nil {
            bucket.order.append(key.driveID)
        }
        bucket.waiters[key.driveID, default: [:]][waiterID] = continuation
        bucket.client = client
        bucket.persist = persist

        if bucket.order.count >= maxBatchSize {
            bucket.timer?.cancel()
            bucket.timer = nil
            pending[key.scope] = bucket
            flush(scope: key.scope)
            return
        }

        if bucket.timer == nil {
            let delay = coalesceWindow
            let scope = key.scope
            bucket.timer = Task.detached(priority: .userInitiated) { [weak self] in
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
                await self?.flush(scope: scope)
            }
        }
        pending[key.scope] = bucket
    }

    private func flush(scope: Scope) {
        guard var bucket = pending.removeValue(forKey: scope) else { return }
        bucket.timer?.cancel()
        bucket.timer = nil

        let ids = bucket.order.filter { !(bucket.waiters[$0]?.isEmpty ?? true) }
        guard !ids.isEmpty, let client = bucket.client, let persist = bucket.persist else { return }

        let slice = Array(ids.prefix(maxBatchSize))
        let overflow = Array(ids.dropFirst(maxBatchSize))
        if !overflow.isEmpty {
            var next = PendingBucket()
            next.order = overflow
            next.client = client
            next.persist = persist
            for id in overflow {
                if let waiting = bucket.waiters[id] { next.waiters[id] = waiting }
            }
            let delay = coalesceWindow
            next.timer = Task.detached(priority: .userInitiated) { [weak self] in
                try? await Task.sleep(for: delay)
                guard !Task.isCancelled else { return }
                await self?.flush(scope: scope)
            }
            pending[scope] = next
        }

        var batch = InFlightBatch(scope: scope, driveIDs: slice, isPrefetch: false)
        let batchID = batch.id
        for id in slice {
            let key = DriveKey(scope: scope, driveID: id)
            inFlightBatchByDrive[key] = batchID
            inFlightWaiters[key] = bucket.waiters[id] ?? [:]
        }

        batch.task = Task.detached(priority: .userInitiated) { [weak self] in
            let fetched = (try? await client.drives(carID: scope.carID, ids: slice, detail: .sampled)) ?? []
            if !fetched.isEmpty, !Task.isCancelled {
                await persist(fetched)
            }
            await self?.completeBatch(batchID: batchID, results: fetched)
        }
        batches[batchID] = batch
    }

    private func completeBatch(batchID: UUID, results: [DriveDetailResult]) {
        guard let batch = batches.removeValue(forKey: batchID) else { return }
        let byID = Dictionary(results.map { ($0.drive.driveId, $0) }, uniquingKeysWith: { first, _ in first })
        for id in batch.driveIDs {
            let key = DriveKey(scope: batch.scope, driveID: id)
            if inFlightBatchByDrive[key] == batchID {
                inFlightBatchByDrive.removeValue(forKey: key)
            }
            if let waiters = inFlightWaiters.removeValue(forKey: key) {
                let value = byID[id]
                for continuation in waiters.values {
                    continuation.resume(returning: value)
                }
            }
        }
    }

    private func cancelWaiter(key: DriveKey, waiterID: UUID) {
        if var bucket = pending[key.scope],
           let continuation = bucket.waiters[key.driveID]?.removeValue(forKey: waiterID) {
            continuation.resume(returning: nil)
            if bucket.waiters[key.driveID]?.isEmpty == true {
                bucket.waiters.removeValue(forKey: key.driveID)
                bucket.order.removeAll { $0 == key.driveID }
            }
            if bucket.order.isEmpty {
                bucket.timer?.cancel()
                pending.removeValue(forKey: key.scope)
            } else {
                pending[key.scope] = bucket
            }
            return
        }

        if let continuation = inFlightWaiters[key]?.removeValue(forKey: waiterID) {
            continuation.resume(returning: nil)
            if let batchID = inFlightBatchByDrive[key],
               let batch = batches[batchID],
               !batch.isPrefetch {
                let anyRemaining = batch.driveIDs.contains { id in
                    !(inFlightWaiters[DriveKey(scope: batch.scope, driveID: id)]?.isEmpty ?? true)
                }
                if !anyRemaining {
                    batches.removeValue(forKey: batchID)
                    for id in batch.driveIDs {
                        let itemKey = DriveKey(scope: batch.scope, driveID: id)
                        if inFlightBatchByDrive[itemKey] == batchID {
                            inFlightBatchByDrive.removeValue(forKey: itemKey)
                        }
                        inFlightWaiters.removeValue(forKey: itemKey)
                    }
                    batch.task?.cancel()
                }
            }
        }
    }
}

@MainActor
protocol ChargeRepositoryProtocol {
    func cached(serverID: UUID, carID: Int) -> [ChargeRecord]
    func refresh(client: any VehicleDataAPI, serverID: UUID, carID: Int, page: Int, filter: DateRangeFilter) async throws -> [ChargeRecord]
    /// The client is only made when the charge is not stored here already: making one
    /// reads the keychain, and what is on the phone has to open without it.
    func detail(client: @autoclosure () throws -> any VehicleDataAPI, serverID: UUID, carID: Int, chargeID: Int) async throws -> ChargeDetailDTO
}

@MainActor
final class ChargeRepository: ChargeRepositoryProtocol {
    fileprivate let context: ModelContext
    init(context: ModelContext) { self.context = context }

    func cached(serverID: UUID, carID: Int) -> [ChargeRecord] { cached(serverID: serverID, carID: carID, limit: 500) }

    /// Newest first. No limit means the whole history, which is what a list or a
    /// total over a chosen period has to be worked out from.
    func cached(serverID: UUID, carID: Int, limit: Int?) -> [ChargeRecord] {
        let server = serverID.uuidString
        var descriptor = FetchDescriptor<ChargeRecord>(
            predicate: #Predicate { $0.serverID == server && $0.carID == carID },
            sortBy: [SortDescriptor(\.startDate, order: .reverse)]
        )
        if let limit { descriptor.fetchLimit = limit }
        return (try? context.fetch(descriptor)) ?? []
    }

    /// The most recent session that has ended.
    func latest(serverID: UUID, carID: Int) -> ChargeRecord? {
        let server = serverID.uuidString
        var descriptor = FetchDescriptor<ChargeRecord>(
            predicate: #Predicate { $0.serverID == server && $0.carID == carID && $0.endDate != nil },
            sortBy: [SortDescriptor(\.startDate, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first
    }

    /// The charge as listed, for the detail page to fall back on when a cached
    /// detail payload pre-dates a server-side address backfill.
    func record(serverID: UUID, carID: Int, chargeID: Int) -> ChargeRecord? {
        let key = ChargeRecord.key(serverID: serverID, carID: carID, id: chargeID)
        let descriptor = FetchDescriptor<ChargeRecord>(predicate: #Predicate { $0.cacheKey == key })
        return try? context.fetch(descriptor).first
    }

    func refresh(client: any VehicleDataAPI, serverID: UUID, carID: Int, page: Int, filter: DateRangeFilter) async throws -> [ChargeRecord] {
        let response = try await client.charges(carID: carID, page: page, show: 30, filter: filter)
        for dto in response.charges {
            let key = ChargeRecord.key(serverID: serverID, carID: carID, id: dto.chargeId)
            let descriptor = FetchDescriptor<ChargeRecord>(predicate: #Predicate { $0.cacheKey == key })
            if let existing = try context.fetch(descriptor).first {
                existing.startDate = dto.startDate?.value; existing.endDate = dto.endDate?.value; existing.address = dto.address
                existing.energyAdded = dto.chargeEnergyAdded; existing.energyUsed = dto.chargeEnergyUsed
                existing.cost = dto.cost; existing.durationMinutes = dto.durationMin; existing.updatedAt = .now
                existing.apply(dto)
            } else { context.insert(ChargeRecord(serverID: serverID, carID: carID, dto: dto)) }
        }
        try context.save()
        return cached(serverID: serverID, carID: carID)
    }

    func detail(client: @autoclosure () throws -> any VehicleDataAPI, serverID: UUID, carID: Int, chargeID: Int) async throws -> ChargeDetailDTO {
        let key = ChargeRecord.key(serverID: serverID, carID: carID, id: chargeID)
        let descriptor = FetchDescriptor<DetailCacheRecord>(predicate: #Predicate { $0.cacheKey == key })
        if let payload = try context.fetch(descriptor).first?.payload,
           let decoded = await Task.detached(priority: .userInitiated, operation: {
               try? ProtobufResponse(payload).charge(carID: carID, expectedID: chargeID).charge
           }).value {
            if try keepCharger(of: decoded, key: key) { try context.save() }
            return decoded
        }
        let result = try await client().charge(carID: carID, chargeID: chargeID)
        let detail = result.charge
        if detail.endDate?.value != nil {
            _ = try keepCharger(of: detail, key: key)
            context.insert(DetailCacheRecord(key: key, serverID: serverID, carID: carID, kind: "charge", backendID: chargeID,
                                             payload: try result.wireData ?? LocalProtobuf.encode(detail), completed: true))
            try context.save()
        }
        return detail
    }
}

extension ChargeRepository {
    /// Copies onto the session what only its detail knows: the power it reached
    /// and what it was plugged into. The list endpoint reports neither.
    ///
    /// A detail that does not say leaves the session as it was, so that "unknown"
    /// is never kept as "slow". Returns whether anything was written, for the
    /// caller to save.
    private func keepCharger(of detail: ChargeDetailDTO, key: String) throws -> Bool {
        guard let isFastCharger = detail.isFastCharger else { return false }
        let descriptor = FetchDescriptor<ChargeRecord>(predicate: #Predicate { $0.cacheKey == key })
        guard let record = try context.fetch(descriptor).first, record.isFastCharger == nil else { return false }
        record.peakPower = detail.peakPower
        record.isFastCharger = isFastCharger
        return true
    }
}

extension JSONDecoder {
    static var kilowise: JSONDecoder { let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase; return decoder }
}
