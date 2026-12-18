import Foundation

/// The figures a drive's page shows that are worked out rather than reported.
struct DriveFigures: Equatable, Sendable {
    let startLevel: Int?
    let endLevel: Int?
    /// From the distance and the time, for the sessions the server gives no
    /// average for.
    let averageSpeed: Double?
    let climbed: Double?
    let descended: Double?
    let outsideTemperature: Double?

    init(_ detail: DriveDetailDTO) {
        let levels = detail.driveDetails.compactMap(\.batteryLevel)
        startLevel = levels.first
        endLevel = levels.last
        averageSpeed = detail.speedAvg ?? {
            guard let distance = detail.odometerDetails?.odometerDistance,
                  let minutes = detail.durationMin, minutes > 0 else { return nil }
            return distance / (Double(minutes) / 60)
        }()
        let heights = detail.driveDetails.compactMap(\.elevation)
        let steps = zip(heights.dropFirst(), heights).map { $0.0 - $0.1 }
        // The server's figures come from every sample; the ones here may be thinned.
        climbed = detail.ascent ?? (steps.isEmpty ? nil : steps.filter { $0 > 0 }.reduce(0, +))
        descended = detail.descent ?? (steps.isEmpty ? nil : steps.filter { $0 < 0 }.map(abs).reduce(0, +))
        let temperatures = detail.driveDetails.compactMap { $0.climateInfo?.outsideTemp }
        outsideTemperature = temperatures.isEmpty ? nil : temperatures.reduce(0, +) / Double(temperatures.count)
    }
}

struct ChargeFigures: Equatable, Sendable {
    let startLevel: Int?
    let endLevel: Int?
    /// Share of the energy drawn that reached the pack, 0...1. Nil when either
    /// figure is missing, or when they disagree about which is larger.
    let efficiency: Double?
    /// Nil when the server has no tariff, which it reports as zero.
    let cost: Double?
    let pricePerKWh: Double?
    let averagePower: Double?
    let peakPower: Double?
    let kind: ChargeKind
    /// "CCS · Tesla", or the cable where there is no fast charger to name.
    let charger: String?

    init(_ detail: ChargeDetailDTO) {
        let levels = detail.chargeDetails.compactMap(\.batteryLevel)
        startLevel = detail.batteryDetails?.resolvedStartLevel ?? levels.first
        endLevel = detail.batteryDetails?.resolvedEndLevel ?? levels.last
        let added = detail.chargeEnergyAdded ?? 0, used = detail.chargeEnergyUsed ?? 0
        efficiency = added > 0 && used >= added ? added / used : nil
        let price = (detail.cost ?? 0) > 0 ? detail.cost : nil
        cost = price
        let bought = ChargeMath.energyBought(used: used, added: added)
        pricePerKWh = price.flatMap { price in bought.map { price / $0 } }
        averagePower = detail.averagePower
        peakPower = detail.peakPower
        kind = detail.kind
        let sample = detail.chargeDetails.last { $0.fastChargerInfo?.fastChargerPresent == true } ?? detail.chargeDetails.last
        let names = [sample?.fastChargerInfo?.fastChargerType, sample?.fastChargerInfo?.fastChargerBrand]
            .compactMap { $0?.nilIfEmpty }
            .filter { $0 != "<invalid>" }
        charger = names.isEmpty
            ? sample?.connChargeCable?.nilIfEmpty.flatMap { $0 == "<invalid>" ? nil : $0 }
            : names.joined(separator: " · ")
    }
}

extension ChargeDetailDTO {
    /// Readings of the charger, taken only while it was delivering.
    ///
    /// Voltage and current collapse the moment it stops, which is the end of the
    /// session and not a reading; drawn, it is a cliff that drags the axis to
    /// zero. The car's AC current sensor also reads nothing throughout a DC
    /// charge, and this leaves that series empty rather than flat along the foot.
    func whileDelivering(_ value: (ChargerDetailsDTO) -> Double?) -> [(Date, Double?)] {
        chargeDetails.compactMap { point in
            guard let date = point.date?.value, let charger = point.chargerDetails,
                  (charger.chargerPower ?? 0) > 0, let reading = value(charger), reading > 0 else { return nil }
            return (date, reading)
        }
    }
}
