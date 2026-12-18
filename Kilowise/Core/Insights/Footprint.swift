import Foundation
import SwiftData

/// The driven path over a period, or why there is none to draw.
enum Footprint: Equatable, Sendable {
    case ready([[CoordinateDTO]])
    /// The server cannot be reached and this period was never fetched. The path
    /// for all time is stored, but its journeys carry no dates, so it must not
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
    func footprint(for period: InsightsPeriod, now: Date = .now) async -> Footprint {
        guard let profile = selectedProfile, let vehicle = selectedVehicle else { return .ready([]) }
        guard let range = period.range(now: now) else {
            return .ready(await storedTrack(serverID: profile.id, carID: vehicle.id))
        }
        let newestDrive = DriveRepository(context: modelContext)
            .cached(serverID: profile.id, carID: vehicle.id, limit: 1).first?.startDate
        let key = FootprintCache.Key(serverID: profile.id, carID: vehicle.id, period: period)
        if let held = footprints.segments(for: key, range: range, newestDrive: newestDrive) { return .ready(held) }
        do {
            let segments: [[CoordinateDTO]]
            if isDemoMode {
                segments = DemoExperience.track(in: modelContext, serverID: profile.id, carID: vehicle.id, range: range)
            } else {
                segments = try await backendClient(for: profile)
                    .track(carID: vehicle.id, filter: DateRangeFilter(start: range.lowerBound, end: range.upperBound))
                    .filter { $0.count > 1 }
            }
            footprints.store(segments, for: key, range: range, newestDrive: newestDrive)
            return .ready(segments)
        } catch ClientError.transport {
            return .offline
        } catch {
            return .failed(error.userFacingMessage)
        }
    }

    /// The path for all time, which is kept on the device. Decoded off the main
    /// actor: it can hold tens of thousands of points.
    private func storedTrack(serverID: UUID, carID: Int) async -> [[CoordinateDTO]] {
        let key = TrackRecord.key(serverID: serverID, carID: carID)
        var descriptor = FetchDescriptor<TrackRecord>(predicate: #Predicate { $0.cacheKey == key })
        descriptor.fetchLimit = 1
        guard let encoded = try? modelContext.fetch(descriptor).first?.encodedSegments else { return [] }
        return await Task.detached { TrackRecord.decode(encoded).filter { $0.count > 1 } }.value
    }
}
