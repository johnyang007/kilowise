import Foundation

/// A drive as the lists and the totals need it.
///
/// Values, not store records: a history can run to thousands of drives, and
/// filtering them on each keystroke must not go through SwiftData property by
/// property.
struct DriveEntry: Identifiable, Equatable, Sendable {
    let id: Int
    let cacheKey: String
    let start: Date?
    let end: Date?
    let origin: String?
    let destination: String?
    let distance: Double?
    let minutes: Int?
    let energy: Double?
    let efficiency: Double?
    let startLevel: Int?
    let endLevel: Int?
    let outsideTemperature: Double?
    /// Where it started and ended, for whichever ends have a position.
    var stops: [VisitedEndpoint] = []
}

/// What a charger is, as far as an owner cares: a stop, or an overnight.
enum ChargeKind: String, CaseIterable, Sendable {
    case fast, slow

    /// No onboard charger takes more than this, so a session that averaged more
    /// was fed direct current.
    static let onboardLimitKW = 22.0

    /// The charger's own word where there is one, and the average power until
    /// then. The one rule, so that a row and its page cannot disagree.
    init(isFastCharger: Bool?, averagePower: Double?) {
        self = (isFastCharger ?? ((averagePower ?? 0) > Self.onboardLimitKW)) ? .fast : .slow
    }
}

/// Figures of a session that its row, its page and the totals all work out.
enum ChargeMath {
    static func averagePower(added: Double?, minutes: Int?) -> Double? {
        guard let added, added > 0, let minutes, minutes > 0 else { return nil }
        return added / (Double(minutes) / 60)
    }

    /// What was paid for: the energy drawn from the wall, or what reached the pack
    /// where nothing metered the wall.
    static func energyBought(used: Double?, added: Double?) -> Double? {
        [used, added].compactMap { $0 }.first { $0 > 0 }
    }
}

struct ChargeEntry: Identifiable, Equatable, Sendable {
    let id: Int
    let cacheKey: String
    let start: Date?
    let end: Date?
    let address: String?
    let energyAdded: Double?
    let energyUsed: Double?
    /// Nil when the server has no tariff for the session, which it reports as 0.
    let cost: Double?
    let minutes: Int?
    let startLevel: Int?
    let endLevel: Int?
    let coordinate: CoordinateDTO?
    let peakPower: Double?
    let isFastCharger: Bool?

    var averagePower: Double? { ChargeMath.averagePower(added: energyAdded, minutes: minutes) }
    var energyBought: Double? { ChargeMath.energyBought(used: energyUsed, added: energyAdded) }
    var kind: ChargeKind { ChargeKind(isFastCharger: isFastCharger, averagePower: averagePower) }
}

extension DriveEntry {
    init(_ record: DriveRecord, fallback: (CoordinateDTO) -> String? = { _ in nil }) {
        let origin = record.startAddress?.nilIfEmpty ?? record.startCoordinate.flatMap(fallback)
        let destination = record.endAddress?.nilIfEmpty ?? (record.endDate != nil ? record.endCoordinate.flatMap(fallback) : nil)
        self.init(
            id: record.driveID, cacheKey: record.cacheKey, start: record.startDate, end: record.endDate,
            origin: origin, destination: destination,
            distance: record.distance, minutes: record.durationMinutes, energy: record.energy,
            efficiency: record.efficiency, startLevel: record.startLevel, endLevel: record.endLevel,
            outsideTemperature: record.outsideTemp, stops: record.visitedEndpoints(fallback: fallback)
        )
    }

    /// "Home → Office", with whichever end is known.
    func route(locale: Locale = AppText.locale) -> String {
        Self.route(from: origin, to: destination, locale: locale)
    }

    static func route(from origin: String?, to destination: String?, locale: Locale) -> String {
        let origin = origin?.nilIfEmpty, destination = destination?.nilIfEmpty
        guard origin != nil || destination != nil else { return locale.appString("Route not reported") }
        return "\(origin ?? "—") → \(destination ?? "—")"
    }
}

extension ChargeEntry {
    init(_ record: ChargeRecord, fallback: (CoordinateDTO) -> String? = { _ in nil }) {
        let position = record.reportedCoordinate
        let address = record.address?.nilIfEmpty ?? position.flatMap(fallback)
        self.init(
            id: record.chargeID, cacheKey: record.cacheKey, start: record.startDate, end: record.endDate,
            address: address, energyAdded: record.energyAdded, energyUsed: record.energyUsed,
            cost: (record.cost ?? 0) > 0 ? record.cost : nil, minutes: record.durationMinutes,
            startLevel: record.startLevel, endLevel: record.endLevel,
            coordinate: position,
            peakPower: record.peakPower, isFastCharger: record.isFastCharger
        )
    }
}

extension ChargeDetailDTO {
    var peakPower: Double? { chargeDetails.compactMap { $0.chargerDetails?.chargerPower }.filter { $0 > 0 }.max() }
    var averagePower: Double? { ChargeMath.averagePower(added: chargeEnergyAdded, minutes: durationMin) }

    /// Nil when the samples do not say, which is not the same as "no": a session
    /// can have been stored without any.
    var isFastCharger: Bool? {
        let answers = chargeDetails.compactMap { $0.fastChargerInfo?.fastChargerPresent }
        if answers.contains(true) { return true }
        if let peakPower { return peakPower > ChargeKind.onboardLimitKW }
        return answers.isEmpty ? nil : false
    }

    var kind: ChargeKind { ChargeKind(isFastCharger: isFastCharger, averagePower: averagePower) }
}
