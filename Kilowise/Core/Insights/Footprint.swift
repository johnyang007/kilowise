import Foundation
import SwiftData

/// The driven path over a period, or why there is none to draw.
enum Footprint: Equatable, Sendable {
    case ready([[CoordinateDTO]])
    /// The server cannot be reached and this period was never fetched. The path
    /// for the past year is stored, but its journeys carry no dates, so it must not
    /// stand in for a shorter period.
    case offline
    case failed(String)
}

/// Paths fetched for a period, kept until the car drives again.
///
/// In memory only: each is hundreds of kilobytes, and is one request to replace.
struct FootprintCache {
    struct Key: Hashable {
        let serverID: UUID
        let carID: Int
        let period: InsightsPeriod
    }

    private struct Entry {
        let range: Range<Date>
        let newestDrive: Date?
        let segments: [[CoordinateDTO]]
    }

    private var entries: [Key: Entry] = [:]

    /// Nil when there is nothing held, when the period has moved on to a new day,
    /// or when a drive has been recorded since.
    func segments(for key: Key, range: Range<Date>, newestDrive: Date?) -> [[CoordinateDTO]]? {
        guard let entry = entries[key], entry.range == range, entry.newestDrive == newestDrive else { return nil }
        return entry.segments
    }

    mutating func store(_ segments: [[CoordinateDTO]], for key: Key, range: Range<Date>, newestDrive: Date?) {
        entries[key] = Entry(range: range, newestDrive: newestDrive, segments: segments)
    }

    mutating func removeAll() { entries = [:] }
}

extension AppEnvironment {
    /// Not on the move: choosing somewhere to go is not a thing to put in front of
    /// a driver, and the car's own navigation is running.
    var canSendToCar: Bool { !isLiveDriving && status?.isDriving != true }

    /// The selected car's path over a period.
    func footprint(for period: InsightsPeriod, now: Date = .now, background: Bool = false) async -> Footprint {
        guard let profile = selectedProfile, let vehicle = selectedVehicle,
              let range = period.range(now: now) else { return .ready([]) }
        let newestDrive = DriveRepository(context: modelContext)
            .cached(serverID: profile.id, carID: vehicle.id, limit: 1).first?.startDate
        let key = FootprintCache.Key(serverID: profile.id, carID: vehicle.id, period: period)
        if let held = footprints.segments(for: key, range: range, newestDrive: newestDrive) { return .ready(held) }

        let record = period == .pastYear ? storedTrack(for: key) : nil
        if let record, record.windowStart == range.lowerBound,
           newestDrive.map({ (record.coversUntil ?? .distantPast) >= $0 }) ?? true {
            if background { return .ready([]) }
            return await decodedTrack(record.encodedSegments)
        }
        do {
            let segments: [[CoordinateDTO]]
            if isDemoMode {
                segments = DemoExperience.track(in: modelContext, serverID: profile.id, carID: vehicle.id, range: range)
            } else {
                let response = try await backendClient(for: profile).trackResponse(
                    carID: vehicle.id, every: 15, maxPoints: 24_000,
                    filter: DateRangeFilter(start: range.lowerBound, end: range.upperBound), dedupe: true
                )
                segments = try await Task.detached { try response.track().filter { $0.count > 1 } }.value
                try Task.checkCancellation()
                guard selectedProfile?.id == profile.id, selectedVehicle?.id == vehicle.id else { return .ready([]) }
                if period == .pastYear {
                    // Re-read after suspension in case a concurrent sync finished first.
                    if let existing = storedTrack(for: key) {
                        if let start = existing.windowStart, start > range.lowerBound { return .ready(segments) }
                        if existing.windowStart == range.lowerBound,
                           let covered = existing.coversUntil, covered > (newestDrive ?? .distantPast) {
                            return await decodedTrack(existing.encodedSegments)
                        }
                        existing.update(segments: segments, coversUntil: newestDrive,
                                        windowStart: range.lowerBound, wireData: response.bytes)
                    } else {
                        modelContext.insert(TrackRecord(serverID: profile.id, carID: vehicle.id, segments: segments,
                                                        coversUntil: newestDrive, windowStart: range.lowerBound,
                                                        wireData: response.bytes))
                    }
                    do { try modelContext.save() }
                    catch { diagnostics.record(.failure, error.userFacingMessage, detail: String(describing: error)) }
                }
            }
            footprints.store(segments, for: key, range: range, newestDrive: newestDrive)
            return .ready(segments)
        } catch ClientError.transport {
            if !background, let record { return await decodedTrack(record.encodedSegments) }
            return .offline
        } catch {
            return .failed(error.userFacingMessage)
        }
    }

    private func decodedTrack(_ data: Data) async -> Footprint {
        await Task.detached { Footprint.ready(TrackRecord.decode(data).filter { $0.count > 1 }) }.value
    }

    private func storedTrack(for key: FootprintCache.Key) -> TrackRecord? {
        let cacheKey = TrackRecord.key(serverID: key.serverID, carID: key.carID)
        var descriptor = FetchDescriptor<TrackRecord>(predicate: #Predicate { $0.cacheKey == cacheKey })
        descriptor.fetchLimit = 1
        return try? modelContext.fetch(descriptor).first
    }
}
