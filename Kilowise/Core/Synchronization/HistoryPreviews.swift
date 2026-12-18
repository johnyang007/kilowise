import Foundation
import SwiftData

/// What a charge's row shows that only its detail knows.
struct ChargePreview: Equatable, Sendable {
    /// Power over the session, thinned for a thumbnail.
    let power: [Double]
    let peakPower: Double?
    let kind: ChargeKind

    init(_ detail: ChargeDetailDTO) {
        power = detail.curvePoints(limit: 40).compactMap(\.power)
        peakPower = detail.peakPower
        kind = detail.kind
    }
}

/// The small drawings the history rows carry: a drive's route and a charge's
/// curve.
///
/// Both used to be derived inside the row itself, on the main actor, from the
/// full detail payload — up to twenty thousand samples decoded and then reduced
/// by Douglas-Peucker, per row, while the list was being dragged. Worse, a row
/// scrolled out and back recomputed all of it, because a recycled row runs its
/// task again.
///
/// So: computed once, off the main actor, and kept here by the record's cache key,
/// which names the server and the car as well as the drive — two cars both have a
/// drive number 12. A row that returns to the screen costs a dictionary lookup.
@MainActor
final class HistoryPreviews {
    static let shared = HistoryPreviews()

    /// Enough for a long scroll without holding a session's worth of coordinates
    /// for a list nobody is looking at any more.
    private static let limit = 200
    /// Simplification tolerance in degrees for list-sized route thumbnails.
    nonisolated static let routeTolerance = 0.00025

    private var routes: [String: [CoordinateDTO]] = [:]
    private var routeOrder: [String] = []
    private var charges: [String: ChargePreview] = [:]
    private var chargeOrder: [String] = []

    private init() {}

    func route(for key: String) -> [CoordinateDTO]? { routes[key] }

    func store(route: [CoordinateDTO], for key: String) {
        if routes.updateValue(route, forKey: key) == nil { routeOrder.append(key) }
        while routeOrder.count > Self.limit {
            routes.removeValue(forKey: routeOrder.removeFirst())
        }
    }

    func charge(for key: String) -> ChargePreview? { charges[key] }

    func store(charge: ChargePreview, for key: String) {
        if charges.updateValue(charge, forKey: key) == nil { chargeOrder.append(key) }
        while chargeOrder.count > Self.limit {
            charges.removeValue(forKey: chargeOrder.removeFirst())
        }
    }

    func remove(serverID: UUID) {
        let prefix = "\(serverID.uuidString):"
        routeOrder.removeAll { key in
            guard key.hasPrefix(prefix) else { return false }
            routes.removeValue(forKey: key)
            return true
        }
        chargeOrder.removeAll { key in
            guard key.hasPrefix(prefix) else { return false }
            charges.removeValue(forKey: key)
            return true
        }
    }

    func removeAll() {
        routes.removeAll()
        routeOrder.removeAll()
        charges.removeAll()
        chargeOrder.removeAll()
    }

    /// A drive's route from an undecoded payload, decoded and reduced away from
    /// the main actor.
    nonisolated static func route(from payload: Data) async -> [CoordinateDTO] {
        await Task.detached(priority: .utility) {
            guard let detail = try? JSONDecoder.tessalytics.decode(RouteOnlyDrivePayload.self, from: payload) else {
                return []
            }
            let coordinates = detail.driveDetails.map { CoordinateDTO(latitude: $0.latitude, longitude: $0.longitude) }
            return RouteSimplifier.simplify(coordinates, tolerance: Self.routeTolerance)
        }.value
    }

    nonisolated static func route(from coordinates: [CoordinateDTO]) async -> [CoordinateDTO] {
        await Task.detached(priority: .utility) {
            RouteSimplifier.simplify(coordinates, tolerance: Self.routeTolerance)
        }.value
    }
}

/// Minimal decodable projection of `DriveDetailDTO` so thumbnail extraction
/// skips parsing dates, telemetry scalars, and nested climate objects.
private struct RouteOnlyDrivePayload: Decodable, Sendable {
    struct Point: Decodable, Sendable {
        let latitude: Double
        let longitude: Double
    }
    let driveDetails: [Point]
}
