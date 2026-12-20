import Foundation

/// The period the insights page is showing. One choice for the footprint, the
/// charging ledger and the driving figures; battery health always uses everything.
enum InsightsPeriod: String, CaseIterable, Sendable {
    case month, year, pastYear

    var title: String {
        switch self {
        case .month: "30 days"
        case .year: "This year"
        case .pastYear: "Past year"
        }
    }

    /// Ends at the next midnight, so that the range stays the
    /// same all day and can name a cached answer.
    func range(now: Date = .now, calendar: Calendar = .current) -> Range<Date>? {
        let today = calendar.startOfDay(for: now)
        guard let end = calendar.date(byAdding: .day, value: 1, to: today) else { return nil }
        switch self {
        case .month: return calendar.date(byAdding: .day, value: -29, to: today).map { $0..<end }
        case .year: return calendar.dateInterval(of: .year, for: now).map { $0.start..<end }
        case .pastYear: return calendar.date(byAdding: .day, value: -364, to: today).map { $0..<end }
        }
    }

    /// How wide one column of a chart is. A month of months is two columns.
    var column: Calendar.Component { self == .month ? .day : .month }
}

/// A day's or a month's driving and charging.
struct InsightsColumn: Identifiable, Equatable, Sendable {
    let start: Date
    let drives: DriveTotals
    let charges: ChargeTotals
    var id: Date { start }

    static func make(
        drives: [DriveEntry], charges: [ChargeEntry], by unit: Calendar.Component, calendar: Calendar = .current
    ) -> [InsightsColumn] {
        func column(_ date: Date?) -> Date? { date.flatMap { calendar.dateInterval(of: unit, for: $0)?.start } }
        let driven = Dictionary(grouping: drives) { column($0.start) }
        let charged = Dictionary(grouping: charges) { column($0.start) }
        return Set(driven.keys).union(charged.keys).compactMap { $0 }.sorted().map {
            InsightsColumn(start: $0, drives: DriveTotals(driven[$0] ?? []), charges: ChargeTotals(charged[$0] ?? []))
        }
    }

    /// The columns that used least and most per unit of distance.
    ///
    /// Columns with hardly any driving are left out: a day with one trip round
    /// the block from cold is always the worst, and says nothing.
    static func extremes(_ columns: [InsightsColumn]) -> (best: InsightsColumn, worst: InsightsColumn)? {
        let measured = columns.filter { $0.drives.efficiency != nil }
        guard !measured.isEmpty else { return nil }
        let typical = measured.map(\.drives.distance).reduce(0, +) / Double(measured.count)
        let ranked = measured
            .filter { $0.drives.distance >= typical / 4 }
            .sorted { ($0.drives.efficiency ?? 0) < ($1.drives.efficiency ?? 0) }
        guard ranked.count > 1, let best = ranked.first, let worst = ranked.last else { return nil }
        return (best, worst)
    }
}

/// Consumption within one band of outside temperature.
struct TemperatureBand: Identifiable, Equatable, Sendable {
    /// In the scale the owner reads.
    let lower: Double
    let width: Double
    let efficiency: Double
    let drives: Int
    var id: Double { lower }

    var label: String { "\(Int(lower))–\(Int(lower + width))°" }

    /// Weighted by distance rather than by drive: a two-mile trip from cold is
    /// nearly all warm-up, and would drag a plain mean with it.
    static func bands(_ drives: [DriveEntry], units: UnitsDTO) -> [TemperatureBand] {
        // Five degrees is a readable band in Celsius and far too narrow in Fahrenheit.
        let width = units.temperatureSymbol == "°F" ? 10.0 : 5.0
        let usable = drives.filter {
            $0.outsideTemperature != nil && ($0.energy ?? 0) > 0 && ($0.distance ?? 0) > 0
        }
        return Dictionary(grouping: usable) { drive in
            ((units.displayTemperature(drive.outsideTemperature) ?? 0) / width).rounded(.down) * width
        }
        .map { lower, drives in
            TemperatureBand(
                lower: lower, width: width, efficiency: DriveTotals(drives).efficiency ?? 0, drives: drives.count
            )
        }
        .sorted { $0.lower < $1.lower }
    }

    /// How much more the coldest band uses than the thriftiest, as a ratio, and
    /// which band that was: one driven only once is passed over, so it need not be
    /// the first on the chart.
    static func coldPenalty(_ bands: [TemperatureBand]) -> (band: TemperatureBand, ratio: Double)? {
        let measured = bands.filter { $0.drives > 1 && $0.efficiency > 0 }
        guard measured.count > 1, let coldest = measured.first,
              let best = measured.dropFirst().map(\.efficiency).min(), coldest.efficiency > best else { return nil }
        return (coldest, coldest.efficiency / best - 1)
    }
}

/// Everything the insights page says about one period.
struct InsightsSnapshot: Equatable, Sendable {
    let period: InsightsPeriod
    let drives: DriveTotals
    let charges: ChargeTotals
    let columns: [InsightsColumn]
    let temperatures: [TemperatureBand]
    let places: [VisitedPlace]
    let sites: [ChargingSite]

    init(
        period: InsightsPeriod, drives: [DriveEntry], charges: [ChargeEntry], units: UnitsDTO,
        now: Date = .now, calendar: Calendar = .current
    ) {
        let range = period.range(now: now, calendar: calendar)
        func isIncluded(_ date: Date?) -> Bool {
            guard let range else { return true }
            return date.map(range.contains) ?? false
        }
        let drives = drives.filter { isIncluded($0.start) }
        let charges = charges.filter { isIncluded($0.start) }
        self.period = period
        self.drives = DriveTotals(drives)
        self.charges = ChargeTotals(charges)
        columns = InsightsColumn.make(drives: drives, charges: charges, by: period.column, calendar: calendar)
        temperatures = TemperatureBand.bands(drives, units: units)
        places = VisitedPlacesModel.places(from: VisitedPlacesModel.visits(drives.map(\.stops)), limit: .max)
        sites = ChargingSiteBuilder.sites(from: charges)
    }
}
