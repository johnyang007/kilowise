import Foundation

/// The one thing worth knowing about the car, decided before anything is drawn.
///
/// The order is the point: what cannot be trusted comes before what is wrong,
/// what is wrong before what is merely so, and "all is well" last of all, because
/// it may only be said when nothing above it was true *and* the car was read as
/// locked. A missing reading is not a good one.
struct NowConclusion: Equatable, Sendable {
    enum Opening: Hashable, Sendable { case door, trunk, frunk, window }

    enum Subject: Hashable, Sendable {
        /// The readings on screen are old, and why.
        case serverUnreachable, carOffline
        case open(Opening), unlocked
        case tyres([TyreCorner])
        case lowBattery(isCritical: Bool)
        case chargeComplete, pluggedIn
        case fine
        /// Nothing is known to be wrong, and not enough is known to say so.
        case resting(isAsleep: Bool)
    }

    let subject: Subject

    init(subject: Subject) { self.subject = subject }

    init(
        status: VehicleStatus?,
        lastAwake: VehicleStatus? = nil,
        tyres: TyreSnapshot? = nil,
        isServerUnreachable: Bool = false
    ) {
        subject = Self.subject(
            status: status, lastAwake: lastAwake, tyres: tyres, isServerUnreachable: isServerUnreachable
        )
    }

    private static func subject(
        status: VehicleStatus?, lastAwake: VehicleStatus?, tyres: TyreSnapshot?, isServerUnreachable: Bool
    ) -> Subject {
        let summary = VehicleHeroSummary(status: status)
        if isServerUnreachable { return .serverUnreachable }
        if summary.activity == .offline { return .carOffline }

        let isAwake = status?.reportsLiveTelemetry == true
        // A sleeping car answers `locked: false` to everything, and an open door
        // last night may have been closed since. Only a car that is awake is
        // believed about either.
        if isAwake, let car = status?.carStatus {
            if let opening = opening(car) { return .open(opening) }
            if car.locked == false { return .unlocked }
        }
        if case .warning(let corners)? = tyres?.verdict { return .tyres(corners) }
        if summary.activity != .pluggedIn, let level = summary.batteryFraction, level <= 0.2 {
            return .lowBattery(isCritical: level <= 0.1)
        }
        if summary.activity == .pluggedIn {
            return status?.chargingDetails?.chargingState?.lowercased() == "complete" ? .chargeComplete : .pluggedIn
        }
        if (isAwake ? status : lastAwake)?.carStatus?.locked == true { return .fine }
        return .resting(isAsleep: summary.activity == .asleep)
    }

    private static func opening(_ car: CarStatusDTO) -> Opening? {
        if car.doorsOpen == true { return .door }
        if car.trunkOpen == true { return .trunk }
        if car.frunkOpen == true { return .frunk }
        return car.windowsOpen == true ? .window : nil
    }

    /// What is wrong with a car whose page leads with something else: when the
    /// charge will be done, or where it is going.
    ///
    /// A moving car has somebody in it, so its locks and a window down are left
    /// to them. The battery is on both pages already.
    static func notices(status: VehicleStatus?, tyres: TyreSnapshot?, isMoving: Bool) -> [Subject] {
        var notices: [Subject] = []
        if status?.reportsLiveTelemetry == true, let car = status?.carStatus {
            if let opening = opening(car) {
                if !(isMoving && opening == .window) { notices.append(.open(opening)) }
            } else if car.locked == false, !isMoving {
                notices.append(.unlocked)
            }
        }
        if case .warning(let corners)? = tyres?.verdict { notices.append(.tyres(corners)) }
        return notices
    }

    /// Whether somebody should do something about it.
    var needsAttention: Bool {
        switch subject {
        case .open, .unlocked, .tyres, .lowBattery: true
        default: false
        }
    }

    /// Whether what is on screen is from an earlier time than now.
    var isStale: Bool { subject == .serverUnreachable || subject == .carOffline }

    var tone: Tone? {
        switch subject {
        case .open, .unlocked, .lowBattery(isCritical: true): .alert
        default: nil
        }
    }

    /// The first sentence.
    func lead(locale: Locale = AppText.locale) -> String {
        switch subject {
        case .serverUnreachable: locale.appString("Your server can't be reached.")
        case .carOffline: locale.appString("The car can't be reached right now.")
        case .open(.door): locale.appString("A door is open.")
        case .open(.trunk): locale.appString("The trunk is open.")
        case .open(.frunk): locale.appString("The frunk is open.")
        case .open(.window): locale.appString("A window is open.")
        case .unlocked: locale.appString("The car is unlocked.")
        case .tyres(let corners):
            corners.count == 1
                ? locale.appFormat("%@ tyre is low.", locale.appString(corners[0].title))
                : locale.appFormat("%@ tyres are low.", "\(corners.count)")
        case .lowBattery(let isCritical):
            locale.appString(isCritical ? "The battery is very low." : "The battery is low.")
        case .chargeComplete: locale.appString("Charging is complete.")
        case .pluggedIn: locale.appString("Plugged in, not charging.")
        case .fine: locale.appString("All is well.")
        case .resting(let isAsleep): locale.appString(isAsleep ? "The car is asleep." : "The car is parked.")
        }
    }

    /// The second: the number behind the first, or what to do about it.
    func detail(range: String?, readAt: Date?, now: Date = .now, locale: Locale = AppText.locale) -> String? {
        switch subject {
        case .serverUnreachable, .carOffline:
            readAt.map { locale.appFormat("These readings are from %@.", RelativeTime.full(since: $0, now: now, locale: locale)) }
        case .tyres: locale.appString("Add air before you drive.")
        default: range.map { locale.appFormat("%@ of range left.", $0) }
        }
    }

    /// What is wrong in a few words, for a list of cars.
    func warning(locale: Locale = AppText.locale) -> String? {
        guard needsAttention else { return nil }
        // The sentence without its full stop, in whichever script that is.
        return lead(locale: locale).trimmingCharacters(in: CharacterSet(charactersIn: ".。"))
    }
}
