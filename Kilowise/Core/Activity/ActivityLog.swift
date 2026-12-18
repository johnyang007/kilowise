import Foundation

/// What the owner has asked to see. One filter for both lists, because a period
/// or a place chosen while looking at drives still applies when they turn to the
/// charges made on them.
struct ActivityFilter: Equatable, Sendable {
    var search = ""
    var from: Date?
    /// Inclusive: the whole of this day counts.
    var through: Date?
    var place: String?
    /// In the units the app is showing, since that is what was typed.
    var minimumDistance: Double?
    var maximumDistance: Double?
    var chargeKind: ChargeKind?

    /// How many of the filter sheet's choices are in force for drives. The search
    /// field is on screen and speaks for itself.
    var driveChoices: Int { common + [minimumDistance, maximumDistance].compactMap { $0 }.count }
    var chargeChoices: Int { common + (chargeKind == nil ? 0 : 1) }
    private var common: Int { (from == nil && through == nil ? 0 : 1) + (place == nil ? 0 : 1) }

    func drives(_ entries: [DriveEntry], units: UnitsDTO, calendar: Calendar = .current) -> [DriveEntry] {
        let window = self.window(calendar)
        return entries.filter { entry in
            let names = [entry.origin, entry.destination].compactMap { $0 }
            let distance = units.displayDistance(entry.distance)
            return window.contains(entry.start)
                && matches(names)
                && (minimumDistance.map { (distance ?? -1) >= $0 } ?? true)
                && (maximumDistance.map { (distance ?? .infinity) <= $0 } ?? true)
        }
    }

    func charges(_ entries: [ChargeEntry], calendar: Calendar = .current) -> [ChargeEntry] {
        let window = self.window(calendar)
        return entries.filter { entry in
            window.contains(entry.start)
                && matches([entry.address].compactMap { $0 })
                && (chargeKind.map { entry.kind == $0 } ?? true)
        }
    }

    private struct Window {
        let start: Date?
        let end: Date?
        /// An undated record is only in an unbounded window.
        func contains(_ date: Date?) -> Bool {
            guard start != nil || end != nil else { return true }
            guard let date else { return false }
            return date >= (start ?? .distantPast) && date < (end ?? .distantFuture)
        }
    }

    private func window(_ calendar: Calendar) -> Window {
        Window(
            start: from.map(calendar.startOfDay(for:)),
            end: through.flatMap { calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: $0)) }
        )
    }

    private func matches(_ names: [String]) -> Bool {
        if let place, !names.contains(place) { return false }
        let wanted = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return wanted.isEmpty || names.contains { $0.localizedStandardContains(wanted) }
    }
}

/// The entries of one day.
struct ActivityDay<Entry: Identifiable>: Identifiable {
    /// Nil for entries the server gave no date, which sort last.
    let day: Date?
    let entries: [Entry]
    var id: Date { day ?? .distantPast }

    /// Groups entries that are already newest first.
    static func group(_ entries: [Entry], by date: (Entry) -> Date?, calendar: Calendar = .current) -> [ActivityDay] {
        let days = Dictionary(grouping: entries) { date($0).map(calendar.startOfDay(for:)) }
        return days
            .map { ActivityDay(day: $0.key, entries: $0.value) }
            .sorted { $0.id > $1.id }
    }

    static func title(
        _ day: Date?, now: Date = .now, calendar: Calendar = .current, locale: Locale = AppText.locale
    ) -> String {
        guard let day else { return locale.appString("Date not reported") }
        if calendar.isDate(day, inSameDayAs: now) { return locale.appString("Today") }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(day, inSameDayAs: yesterday) {
            return locale.appString("Yesterday")
        }
        var style = Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day().locale(locale)
        if !calendar.isDate(day, equalTo: now, toGranularity: .year) { style = style.year() }
        return day.formatted(style)
    }
}

struct DriveTotals: Equatable, Sendable {
    let count: Int
    let distance: Double
    let minutes: Int
    let energy: Double
    /// Energy over distance, from the drives that report both. Averaging each
    /// drive's own figure would let a trip round the block count as much as a
    /// motorway run.
    let efficiency: Double?

    init(_ entries: [DriveEntry]) {
        count = entries.count
        distance = entries.compactMap(\.distance).reduce(0, +)
        minutes = entries.compactMap(\.minutes).reduce(0, +)
        energy = entries.compactMap(\.energy).reduce(0, +)
        let measured = entries.filter { ($0.distance ?? 0) > 0 && ($0.energy ?? 0) > 0 }
        let covered = measured.compactMap(\.distance).reduce(0, +)
        efficiency = covered > 0 ? measured.compactMap(\.energy).reduce(0, +) * 1_000 / covered : nil
    }
}

struct ChargeTotals: Equatable, Sendable {
    let count: Int
    let energyAdded: Double
    /// Nil when no session has a price, rather than zero.
    let cost: Double?
    /// Over the sessions that have both a price and an energy, per unit drawn from the wall, which is
    /// what is paid for.
    let pricePerKWh: Double?
    /// Share of the energy added that came from fast chargers, 0...1.
    let fastShare: Double?

    init(_ entries: [ChargeEntry]) {
        count = entries.count
        energyAdded = entries.compactMap(\.energyAdded).reduce(0, +)
        let prices = entries.compactMap(\.cost)
        cost = prices.isEmpty ? nil : prices.reduce(0, +)
        let metered = entries.filter { $0.cost != nil && $0.energyBought != nil }
        let bought = metered.compactMap(\.energyBought).reduce(0, +)
        pricePerKWh = bought > 0 ? metered.compactMap(\.cost).reduce(0, +) / bought : nil
        let fast = entries.filter { $0.kind == .fast }.compactMap(\.energyAdded).reduce(0, +)
        fastShare = energyAdded > 0 ? fast / energyAdded : nil
    }
}

/// Why a list is empty. Each reason has a different remedy, so they are not one
/// message.
enum ActivityListState: Equatable, Sendable {
    case list
    /// The first pass over the server's history is still going.
    case collecting
    /// Nothing is saved here and the server cannot be reached.
    case offline
    /// There is history, and the filter excludes all of it.
    case noMatches
    /// The server has nothing for this car yet.
    case empty

    static func resolve(total: Int, matching: Int, isCollecting: Bool, isOffline: Bool) -> ActivityListState {
        if matching > 0 { return .list }
        if total > 0 { return .noMatches }
        if isOffline { return .offline }
        return isCollecting ? .collecting : .empty
    }
}

/// The places that come up most, for the filter to offer by name.
enum ActivityPlaces {
    static func frequent(_ names: [String?], limit: Int = 12) -> [String] {
        var counts: [String: Int] = [:]
        for case let name? in names { counts[name, default: 0] += 1 }
        return counts
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .prefix(limit)
            .map(\.key)
    }
}
