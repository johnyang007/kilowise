import Foundation

/// How the pack has aged, from everything recorded about the car.
///
/// Never limited to a period: a pack ages over years, and thirty days of it is
/// noise.
struct BatteryTrend: Equatable, Sendable {
    var observations: [CapacityObservation] = []
    var medians: [CapacityObservation] = []
    var projectedRange: [ProjectedRangePoint] = []
    var standby: [StandbyPeriod] = []
    /// kWh that reached the pack over the recorded history.
    var energyAdded = 0.0

    var standbyPercentPerDay: Double? { StandbyDrainModel.medianPercentPerDay(standby) }
    var standbyRangePerDay: Double? { StandbyDrainModel.medianRangePerDay(standby) }

    init() {}

    init(drives: [DriveRecord], charges: [ChargeRecord], ratedEfficiency: Double?, units: UnitsDTO?) {
        observations = CapacityModel.observations(charges: charges, ratedEfficiency: ratedEfficiency, units: units)
        medians = CapacityModel.semiMonthlyMedians(observations)
        projectedRange = ProjectedRangeModel.points(drives: drives, charges: charges)
        standby = StandbyDrainModel.periods(drives: drives, charges: charges)
        energyAdded = charges.compactMap(\.energyAdded).reduce(0, +)
    }
}
