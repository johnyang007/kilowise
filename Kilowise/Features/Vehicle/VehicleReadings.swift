import Foundation

/// What the parked card says about the car itself: locked, watched, how warm.
///
/// Built apart from the view because the decision that matters is which reading
/// to believe. A sleeping car answers `locked: false` to everything, meaning "I
/// have no reading", and repeating that as "Unlocked" is the most alarming thing
/// this app could get wrong. Only a reading taken while the car was awake is used,
/// and one that is not from now says when it was.
struct VehicleReadings: Equatable {
    struct Chip: Equatable, Identifiable {
        let id: String
        let text: String
        let symbol: String
        var tone: Tone = .neutral
    }

    let chips: [Chip]
    /// When the readings were taken, if the car is not awake to repeat them.
    let readWhileAwakeAt: Date?
    let coordinate: CoordinateDTO?

    init(
        status: VehicleStatus?,
        lastAwake: VehicleStatus?,
        lastAwakeAt: Date?,
        units: UnitsDTO?,
        locale: Locale = AppText.locale
    ) {
        let isAwake = status?.reportsLiveTelemetry == true
        let reading = isAwake ? status : lastAwake
        readWhileAwakeAt = isAwake || reading == nil ? nil : lastAwakeAt
        coordinate = [status, lastAwake].lazy
            .compactMap { $0?.carGeodata?.location }
            .first { $0.isReported }
        chips = [
            Self.lock(reading?.carStatus, isCurrent: isAwake, locale: locale),
            Self.sentry(reading?.carStatus, locale: locale),
            Self.climate(reading?.climateDetails, units: units ?? .metricDefaults, locale: locale)
        ].compactMap { $0 }
    }

    private static func lock(_ car: CarStatusDTO?, isCurrent: Bool, locale: Locale) -> Chip {
        guard let car else { return Chip(id: "lock", text: locale.appString("Lock state unknown"), symbol: "lock.slash") }
        // A door left open last night is worth saying and not worth alarming
        // about: the car may well have been closed since it fell asleep.
        let warning: Tone = isCurrent ? .alert : .neutral
        let openings: [(Bool?, String)] = [
            (car.doorsOpen, "Door open"),
            (car.trunkOpen, "Trunk open"),
            (car.frunkOpen, "Frunk open"),
            (car.windowsOpen, "Window open")
        ]
        if let open = openings.first(where: { $0.0 == true }) {
            return Chip(id: "lock", text: locale.appString(open.1), symbol: "exclamationmark.triangle.fill", tone: warning)
        }
        switch car.locked {
        case true?: return Chip(id: "lock", text: locale.appString("Locked"), symbol: "lock.fill", tone: .charge)
        case false?: return Chip(id: "lock", text: locale.appString("Unlocked"), symbol: "lock.open.fill", tone: warning)
        case nil: return Chip(id: "lock", text: locale.appString("Lock state unknown"), symbol: "lock.slash")
        }
    }

    private static func sentry(_ car: CarStatusDTO?, locale: Locale) -> Chip? {
        guard let isOn = car?.sentryMode else { return nil }
        return Chip(
            id: "sentry",
            text: locale.appString(isOn ? "Sentry on" : "Sentry off"),
            symbol: isOn ? "eye.fill" : "eye.slash",
            tone: isOn ? .fast : .neutral
        )
    }

    private static func climate(_ climate: ClimateDetailsDTO?, units: UnitsDTO, locale: Locale) -> Chip? {
        guard let climate else { return nil }
        let inside = climate.insideTemp.map { ValueFormatting.temperature($0, units: units, digits: 0) }
        let outside = climate.outsideTemp.map { ValueFormatting.temperature($0, units: units, digits: 0) }
        let text: String
        switch (inside, outside) {
        case let (inside?, outside?): text = locale.appFormat("Cabin %1$@ · Outside %2$@", inside, outside)
        case let (inside?, nil): text = locale.appFormat("Cabin %@", inside)
        case let (nil, outside?): text = locale.appFormat("Outside %@", outside)
        case (nil, nil): return nil
        }
        let isOn = climate.isClimateOn == true
        return Chip(id: "climate", text: text, symbol: isOn ? "fan.fill" : "thermometer.medium", tone: isOn ? .live : .neutral)
    }
}

extension VehicleStatus {
    /// Whether the charger feeds the pack directly.
    ///
    /// No server says so outright, but the voltage does: an onboard charger sees
    /// the mains, and direct current arrives at the pack's own voltage. The power
    /// settles the case where the voltage is missing — no onboard charger takes
    /// more than 22 kW.
    var isFastCharging: Bool {
        guard isCharging else { return false }
        if let voltage = chargingDetails?.chargerVoltage, voltage > 0 { return voltage > 300 }
        return (chargingDetails?.reportedPower ?? 0) > 22
    }
}

/// The sentence a charging car leads with, and the one beside it.
struct ChargeHeadline: Equatable {
    /// "80% at 14:15.", or "Full at 14:15." only when full is where it will stop.
    let title: String
    /// "About 8 min to go."
    let detail: String
    /// "About 62% in an hour", and only for a charge that lasts longer than that.
    let hourAhead: String?

    init?(projection: ChargeProjection?, now: Date = .now, locale: Locale = AppText.locale) {
        guard let projection, !projection.isComplete, let completes = projection.completesAt else { return nil }
        let sameDay = Calendar.current.isDate(completes, inSameDayAs: now)
        let time = completes.appFormatted(date: sameDay ? .omitted : .abbreviated, time: .shortened)
        let limit = Int(projection.limit.rounded())
        title = limit >= 100 ? locale.appFormat("Full at %@.", time) : locale.appFormat("%1$@%% at %2$@.", "\(limit)", time)
        let remaining = completes.timeIntervalSince(now)
        detail = locale.appFormat("About %@ to go.", ValueFormatting.duration(minutes: max(Int((remaining / 60).rounded()), 1)))
        hourAhead = remaining > 3_600
            ? locale.appFormat("About %@%% in an hour", "\(Int(projection.level(after: 3_600).rounded()))")
            : nil
    }
}
