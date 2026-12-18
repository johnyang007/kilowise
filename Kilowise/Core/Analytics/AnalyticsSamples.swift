import Foundation

struct AnalyticsDriveSample: Identifiable, Sendable {
    let id: Int
    let date: Date
    let distance: Double?
    let durationMinutes: Int?
    let energy: Double?
    let efficiency: Double?
    let destination: String?
    /// Average outside temperature over the drive, in the server's unit.
    var temperature: Double?
    /// Odometer at the end of the drive, in the server's length unit.
    var odometer: Double?
}

struct AnalyticsChargeSample: Identifiable, Sendable {
    let id: Int
    let date: Date
    let energy: Double?
    let cost: Double?
    let durationMinutes: Int?
    let location: String?
}

extension AnalyticsDriveSample {
    /// - Parameter units: converts the recorded temperature to the scale the
    ///   owner reads; the stored value is returned unchanged without it.
    init?(record: DriveRecord, units: UnitsDTO? = nil) {
        guard let date = record.startDate else { return nil }
        self.init(
            id: record.driveID,
            date: date,
            distance: record.distance,
            durationMinutes: record.durationMinutes,
            energy: record.energy,
            efficiency: record.efficiency,
            destination: record.endAddress,
            temperature: units?.displayTemperature(record.outsideTemp) ?? record.outsideTemp,
            odometer: record.odometerEnd
        )
    }
}

enum DemoAnalyticsFactory {
    static let destinations = ["Downtown", "Trailhead", "Airport", "Office", "Grocery"]

    static func samples(now: Date = .now, calendar: Calendar = .current) -> (drives: [AnalyticsDriveSample], charges: [AnalyticsChargeSample]) {
        let chargingLocations = ["Home", "Office garage", "Tesla Supercharger"]
        var drives: [AnalyticsDriveSample] = []
        var charges: [AnalyticsChargeSample] = []
        // The newest day ends with a charge that finishes at 22:12. Before then it
        // has to be yesterday's, or the demo car's last charge is in the future.
        let finished = calendar.date(bySettingHour: 22, minute: 30, second: 0, of: now) ?? now
        let newestDay = now >= finished ? now : calendar.date(byAdding: .day, value: -1, to: now) ?? now

        for dayOffset in 0..<62 {
            guard let day = calendar.date(byAdding: .day, value: -dayOffset, to: newestDay) else { continue }
            if dayOffset % 5 != 0 {
                let hour = 7 + (dayOffset * 3) % 15
                let date = calendar.date(bySettingHour: hour, minute: 20, second: 0, of: day) ?? day
                let distance = 7.0 + Double((dayOffset * 11) % 39)
                drives.append(
                    AnalyticsDriveSample(
                        id: dayOffset * 10,
                        date: date,
                        distance: distance,
                        durationMinutes: Int(distance * 1.7) + 5,
                        energy: distance * (0.15 + Double(dayOffset % 5) * 0.006),
                        efficiency: 148 + Double((dayOffset * 7) % 34),
                        destination: destinations[dayOffset % destinations.count],
                        temperature: temperature(dayOffset: dayOffset),
                        odometer: odometer(dayOffset: dayOffset)
                    )
                )
                if dayOffset % 4 == 1 {
                    let secondDate = calendar.date(bySettingHour: 18, minute: 10, second: 0, of: day) ?? day
                    drives.append(
                        AnalyticsDriveSample(
                            id: dayOffset * 10 + 1,
                            date: secondDate,
                            distance: 5 + Double(dayOffset % 9),
                            durationMinutes: 18 + dayOffset % 12,
                            energy: 1.4 + Double(dayOffset % 4) * 0.3,
                            efficiency: 154 + Double((dayOffset * 5) % 27),
                            destination: destinations[(dayOffset + 2) % destinations.count],
                            temperature: temperature(dayOffset: dayOffset) + 2,
                            odometer: odometer(dayOffset: dayOffset) + 6
                        )
                    )
                }
            }

            if dayOffset % 2 == 0 {
                let energy = 14.0 + Double((dayOffset * 3) % 29)
                let locationIndex = dayOffset % chargingLocations.count
                let rate = locationIndex == 0 ? 0.17 : locationIndex == 1 ? 0.23 : 0.39
                charges.append(
                    AnalyticsChargeSample(
                        id: 10_000 + dayOffset,
                        date: calendar.date(bySettingHour: 21, minute: 30, second: 0, of: day) ?? day,
                        energy: energy,
                        cost: energy * rate,
                        durationMinutes: 42 + (dayOffset * 7) % 190,
                        location: chargingLocations[locationIndex]
                    )
                )
            }
        }

        return (drives.sorted { $0.date > $1.date }, charges.sorted { $0.date > $1.date })
    }

    /// A seasonal swing, so the consumption-against-temperature panel has a shape
    /// to show rather than one band.
    private static func temperature(dayOffset: Int) -> Double {
        14 + 12 * sin(Double(dayOffset) / 62 * 2 * .pi)
    }

    /// Counts up towards the demo car's odometer as the days approach today.
    private static func odometer(dayOffset: Int) -> Double {
        18_642 - Double(dayOffset) * 21
    }
}
