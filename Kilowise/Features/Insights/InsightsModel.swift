import SwiftData
import SwiftUI

/// What the insights page and the pages under it draw from.
///
/// Shared between them, so that opening the ledger does not read thousands of
/// records a second time.
@MainActor
@Observable
final class InsightsModel {
    private(set) var snapshot: InsightsSnapshot?
    private(set) var battery = BatteryTrend()
    /// Nil while it is being fetched.
    private(set) var footprint: Footprint?
    /// How much has been recorded, while that is too little for the charts.
    private(set) var coverage: String?

    struct Key: Equatable {
        let car: CarIdentity?
        let revision: Int
        let placesRevision: Int
        let units: UnitsDTO?
        let ratedEfficiency: Double?
        let period: InsightsPeriod
        let day: Date

        /// The same car and the same records, whatever period is being shown.
        func isSameHistory(as other: Key) -> Bool {
            car == other.car && revision == other.revision && placesRevision == other.placesRevision
                && units == other.units && ratedEfficiency == other.ratedEfficiency
        }
    }

    private struct History {
        let key: Key
        let drives: [DriveEntry]
        let charges: [ChargeEntry]
    }

    private struct FootprintSubject: Equatable {
        let car: CarIdentity?
        let period: InsightsPeriod
    }

    @ObservationIgnored private var history: History?
    @ObservationIgnored private var footprintSubject: FootprintSubject?

    static func key(_ environment: AppEnvironment, period: InsightsPeriod, day: Date = Calendar.current.startOfDay(for: .now)) -> Key {
        Key(
            car: environment.selectedCar, revision: environment.historyRevision,
            placesRevision: environment.placeAddresses.revision,
            units: environment.statusUnits, ratedEfficiency: environment.fleet.battery?.ratedEfficiency, period: period, day: day
        )
    }

    func load(environment: AppEnvironment, context: ModelContext, period: InsightsPeriod) async {
        guard let profile = environment.selectedProfile, let vehicle = environment.selectedVehicle else {
            snapshot = nil
            battery = BatteryTrend()
            coverage = nil
            history = nil
            return
        }
        let key = Self.key(environment, period: period)
        if history?.key.isSameHistory(as: key) != true {
            if history?.key.car != vehicle.identity { snapshot = nil }
            let drives = DriveRepository(context: context).cached(serverID: profile.id, carID: vehicle.id, limit: nil)
            let charges = ChargeRepository(context: context).cached(serverID: profile.id, carID: vehicle.id, limit: nil)
            environment.enqueueMissingPlaceNames(for: drives, charges: charges)
            let fallback: (CoordinateDTO) -> String? = { [placeAddresses = environment.placeAddresses] coordinate in
                placeAddresses.cachedName(for: coordinate)
            }
            battery = BatteryTrend(
                drives: drives, charges: charges,
                ratedEfficiency: key.ratedEfficiency, units: key.units
            )
            coverage = HistoryCoverage.summary(of: drives.compactMap(\.startDate) + charges.compactMap(\.startDate))
            history = History(
                key: key,
                drives: drives.map { DriveEntry($0, fallback: fallback) },
                charges: charges.map { ChargeEntry($0, fallback: fallback) }
            )
        }
        guard let history else { return }
        let units = key.units ?? .metricDefaults
        let made = await Task.detached { [drives = history.drives, charges = history.charges] in
            InsightsSnapshot(period: period, drives: drives, charges: charges, units: units)
        }.value
        guard !Task.isCancelled else { return }
        snapshot = made
    }

    func loadFootprint(environment: AppEnvironment, period: InsightsPeriod) async {
        // Coming back to the page, or a drive arriving, leaves the last one up
        // until there is another. Another car's or another year's has to go.
        let subject = FootprintSubject(car: environment.selectedCar, period: period)
        if subject != footprintSubject { footprint = nil }
        footprintSubject = subject
        let loaded = await environment.footprint(for: period)
        guard !Task.isCancelled else { return }
        footprint = loaded
    }
}
