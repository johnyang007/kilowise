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
        let server = serverID.uuidString
        var descriptor = FetchDescriptor<DriveRecord>(
            predicate: #Predicate { $0.serverID == server && $0.carID == carID && $0.endDate != nil },
            sortBy: [SortDescriptor(\.startDate, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        return (try? context.fetch(descriptor))?.first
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

    /// Every sample, for the full-screen map: from here if the full drive is kept,
    /// otherwise from the server, replacing a sampled copy.
    func fullDetail(client: @autoclosure () throws -> any VehicleDataAPI, serverID: UUID, carID: Int, driveID: Int) async throws -> DriveDetailResult {
        if let kept = await decodedDetail(serverID: serverID, carID: carID, driveID: driveID), !kept.isSampled { return kept }
        return try await fetchAndKeep(client: client(), serverID: serverID, carID: carID, driveID: driveID, detail: .full)
    }

    private func decodedDetail(serverID: UUID, carID: Int, driveID: Int) async -> DriveDetailResult? {
        guard let record = cachedDetail(serverID: serverID, carID: carID, driveID: driveID) else { return nil }
        let payload = record.payload, isSampled = record.isSampled
        guard let decoded = await Task.detached(priority: .userInitiated, operation: {
            try? JSONDecoder.tessalytics.decode(DriveDetailDTO.self, from: payload)
        }).value else { return nil }
        return DriveDetailResult(drive: decoded, isSampled: isSampled)
    }

    /// Asks the server for a drive and keeps it once it has ended, so that it is
    /// downloaded once however many times it is drawn or opened.
    func fetchAndKeep(
        client: any VehicleDataAPI, serverID: UUID, carID: Int, driveID: Int, detail: DriveDetailMode = .sampled
    ) async throws -> DriveDetailResult {
        let result = try await client.drive(carID: carID, driveID: driveID, detail: detail)
        try await keep(result, serverID: serverID, carID: carID)
        return result
    }

    /// Keeps a drive that has ended. A drive still in progress is not kept: it
    /// would be missing the rest. A full copy replaces a sampled one, never the
    /// other way round.
    ///
    /// Encoded away from the main actor, for the same reason it is decoded there.
    private func keep(_ result: DriveDetailResult, serverID: UUID, carID: Int) async throws {
        let detail = result.drive
        guard detail.endDate?.value != nil else { return }
        if let kept = cachedDetail(serverID: serverID, carID: carID, driveID: detail.driveId),
           !kept.isSampled || result.isSampled { return }
        let payload = try await Task.detached(priority: .utility) { try JSONEncoder().encode(detail) }.value
        // Looked up again: another caller may have kept it while this one was encoding.
        if let kept = cachedDetail(serverID: serverID, carID: carID, driveID: detail.driveId) {
            guard kept.isSampled, !result.isSampled else { return }
            kept.payload = payload
            kept.isSampled = false
            kept.cachedAt = .now
        } else {
            let key = DriveRecord.key(serverID: serverID, carID: carID, id: detail.driveId)
            context.insert(DetailCacheRecord(
                key: key, serverID: serverID, carID: carID, kind: "drive", backendID: detail.driveId,
                payload: payload, completed: true, isSampled: result.isSampled
            ))
        }
        try context.save()
    }

    /// Fetches the newest ended drives that are not kept here yet, sampled and in
    /// as few requests as the server allows, so the ones most likely to be opened
    /// next open without waiting.
    ///
    /// Stops at the first failure: a server that cannot answer one request will
    /// not answer the next either. Returns how many were kept.
    func prefetchRecent(client: any VehicleDataAPI, serverID: UUID, carID: Int, limit: Int) async -> Int {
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
        guard !missing.isEmpty, !Task.isCancelled,
              let results = try? await client.drives(carID: carID, ids: missing, detail: .sampled)
        else { return 0 }
        var kept = 0
        for result in results {
            guard !Task.isCancelled, (try? await keep(result, serverID: serverID, carID: carID)) != nil else { break }
            if result.drive.endDate?.value != nil { kept += 1 }
        }
        return kept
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
        if let cache = try context.fetch(descriptor).first,
           let decoded = try? JSONDecoder.tessalytics.decode(ChargeDetailDTO.self, from: cache.payload) {
            if try keepCharger(of: decoded, key: key) { try context.save() }
            return decoded
        }
        let detail = try await client().charge(carID: carID, chargeID: chargeID).charge
        if detail.endDate?.value != nil {
            _ = try keepCharger(of: detail, key: key)
            context.insert(DetailCacheRecord(key: key, serverID: serverID, carID: carID, kind: "charge", backendID: chargeID,
                                             payload: try JSONEncoder().encode(detail), completed: true))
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
    static var tessalytics: JSONDecoder { let decoder = JSONDecoder(); decoder.keyDecodingStrategy = .convertFromSnakeCase; return decoder }
}
