import Foundation

extension LatestActivity {
    var start: Date? {
        switch self {
        case .drive(let d): d.start
        case .charge(let c): c.start
        }
    }

    var levels: (start: Int?, end: Int?) {
        switch self {
        case .drive(let d): (d.startLevel, d.endLevel)
        case .charge(let c): (c.startLevel, c.endLevel)
        }
    }

    var rowID: String {
        switch self {
        case .drive(let d): "drive-card-\(d.id)"
        case .charge(let c): "charge-card-\(c.id)"
        }
    }
}

/// Newest first, so the top of each stroke represents the end of the event.
struct BatteryTimeline {
    struct Scale {
        let lower: Int
        let upper: Int

        init(_ levels: [Int?]) {
            let valid = levels.compactMap { $0 }.filter { (0...100).contains($0) }
            lower = max(0, ((valid.min() ?? 0) - 5) / 10 * 10)
            upper = min(100, ((valid.max() ?? 100) + 14) / 10 * 10)
        }

        func position(_ level: Int?) -> Double? {
            guard let level, (lower...upper).contains(level) else { return nil }
            return Double(level - lower) / Double(upper - lower)
        }
    }

    struct Row: Identifiable {
        let event: LatestActivity
        let parkedMinutes: Int?
        let previousLevel: Int?
        var id: String { event.id }
    }

    let entries: [LatestActivity]
    let days: [ActivityDay<Row>]
    let scale: Scale
    let drives: DriveTotals
    let charges: ChargeTotals

    init(drives: [DriveEntry], charges: [ChargeEntry], showParking: Bool = true, calendar: Calendar = .current) {
        self.drives = DriveTotals(drives)
        self.charges = ChargeTotals(charges)
        let events = (drives.map(LatestActivity.drive) + charges.map(LatestActivity.charge))
            .sorted { ($0.start ?? .distantPast) > ($1.start ?? .distantPast) }
        entries = events
        scale = Scale(events.flatMap { [$0.levels.start, $0.levels.end] })
        let groups = ActivityDay.group(events, by: \.start, calendar: calendar)
        days = groups.map { group in
            let rows = group.entries.enumerated().map { index, event -> Row in
                var minutes: Int?
                var level: Int?
                // A filtered-out trip must never be described as time parked.
                if showParking, index + 1 < group.entries.count, let start = event.start,
                   let end = group.entries[index + 1].end, start >= end {
                    minutes = Int(start.timeIntervalSince(end) / 60)
                    level = group.entries[index + 1].levels.end
                }
                return Row(event: event, parkedMinutes: minutes, previousLevel: level)
            }
            return ActivityDay(day: group.day, entries: rows)
        }
    }
}

/// Calendar arithmetic stays in the timeline's time zone, including DST boundaries.
struct ActivityCalendarMonth {
    let days: [Date]
    let leadingBlanks: Int
    private let interval: DateInterval

    init(containing date: Date, calendar: Calendar) {
        let interval = calendar.dateInterval(of: .month, for: date) ?? DateInterval(start: date, duration: 0)
        self.interval = interval
        leadingBlanks = (calendar.component(.weekday, from: interval.start) - calendar.firstWeekday + 7) % 7
        let count = calendar.range(of: .day, in: .month, for: date)?.count ?? 0
        days = (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: interval.start) }
    }

    func rows(in groups: [ActivityDay<BatteryTimeline.Row>]) -> [BatteryTimeline.Row] {
        groups.flatMap { group -> [BatteryTimeline.Row] in
            guard let day = group.day, day >= interval.start, day < interval.end else { return [] }
            return group.entries
        }
    }
}
