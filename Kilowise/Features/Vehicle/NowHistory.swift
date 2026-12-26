import CoreLocation
import SwiftData
import SwiftUI

/// The last thing the car finished doing.
///
/// Values, not store records: this is held on screen across a sync, and reading
/// a record after a server or the demo has been deleted ends the app.
enum LatestActivity: Equatable, Identifiable {
    case drive(DriveEntry)
    case charge(ChargeEntry)

    var id: String {
        switch self {
        case .drive(let entry): "drive-\(entry.id)"
        case .charge(let entry): "charge-\(entry.id)"
        }
    }

    var end: Date? {
        switch self {
        case .drive(let entry): entry.end
        case .charge(let entry): entry.end
        }
    }

    var route: AppRoute {
        switch self {
        case .drive(let entry): .drive(entry.id)
        case .charge(let entry): .charge(entry.id)
        }
    }

    static func latest(
        drive: DriveRecord?,
        charge: ChargeRecord?,
        fallback: (CoordinateDTO) -> String? = { _ in nil }
    ) -> LatestActivity? {
        switch (drive, charge) {
        case let (drive?, charge?):
            (drive.endDate ?? .distantPast) >= (charge.endDate ?? .distantPast)
                ? .drive(DriveEntry(drive, fallback: fallback))
                : .charge(ChargeEntry(charge, fallback: fallback))
        case let (drive?, nil): .drive(DriveEntry(drive, fallback: fallback))
        case let (nil, charge?): .charge(ChargeEntry(charge, fallback: fallback))
        case (nil, nil): nil
        }
    }
}

/// Where the last drive ended: what the place is called and since when the car
/// has been there.
struct LastStop: Equatable, Sendable {
    let name: String?
    let at: Date
    let coordinate: CoordinateDTO

    /// Nil unless the car is still there. A drive the server has not finished
    /// recording leaves the last one's destination looking like the present.
    func matching(_ car: CoordinateDTO?) -> LastStop? {
        guard let car else { return nil }
        let distance = CLLocation(latitude: car.latitude, longitude: car.longitude)
            .distance(from: CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude))
        return distance <= 250 ? self : nil
    }
}

/// What the Now page says about the past: the last thing that happened, what
/// else did today, and what standing still costs.
struct NowHistory: Equatable {
    var latest: LatestActivity?
    var today: [LatestActivity] = []
    var stop: LastStop?
    var standbyPercentPerDay: Double?

    /// What the page lists: today, newest first, or on a day without anything
    /// yet the last thing there was.
    func summary(limit: Int?) -> (isToday: Bool, activities: [LatestActivity])? {
        if !today.isEmpty { return (true, limit.map { Array(today.prefix($0)) } ?? today) }
        return latest.map { (false, [$0]) }
    }

    @MainActor
    static func load(environment: AppEnvironment, context: ModelContext, now: Date = .now) -> NowHistory {
        guard let profile = environment.selectedProfile, let vehicle = environment.selectedVehicle else { return NowHistory() }
        let driveStore = DriveRepository(context: context), chargeStore = ChargeRepository(context: context)
        // Normally a single small fetch covers today. Expand only on busy days.
        let midnight = Calendar.current.startOfDay(for: now)
        var limit = 32
        var drives = driveStore.cachedCompleted(serverID: profile.id, carID: vehicle.id, limit: limit)
        while drives.count == limit && (drives.last?.endDate ?? .distantPast) >= midnight {
            limit *= 2
            drives = driveStore.cachedCompleted(serverID: profile.id, carID: vehicle.id, limit: limit)
        }
        limit = 32
        var charges = chargeStore.cached(serverID: profile.id, carID: vehicle.id, limit: limit)
        while charges.count == limit && (charges.last?.endDate ?? .distantPast) >= midnight {
            limit *= 2
            charges = chargeStore.cached(serverID: profile.id, carID: vehicle.id, limit: limit)
        }
        let charge = chargeStore.latest(serverID: profile.id, carID: vehicle.id)
        environment.enqueueMissingPlaceNames(for: drives.first.map { [$0] } ?? [], charges: charge.map { [$0] } ?? [])
        let fallback: (CoordinateDTO) -> String? = { environment.placeAddresses.cachedName(for: $0) }
        let isToday: (Date?) -> Bool = { $0.map { Calendar.current.isDate($0, inSameDayAs: now) } ?? false }

        let today = drives.filter { isToday($0.endDate) }.map { LatestActivity.drive(DriveEntry($0, fallback: fallback)) }
            + charges.filter { isToday($0.endDate) }.map { LatestActivity.charge(ChargeEntry($0, fallback: fallback)) }
        return NowHistory(
            latest: .latest(drive: drives.first, charge: charge, fallback: fallback),
            today: today.sorted { ($0.end ?? .distantPast) > ($1.end ?? .distantPast) },
            stop: drives.first.flatMap { drive in
                guard let end = drive.endDate, let coordinate = drive.endCoordinate else { return nil }
                return LastStop(name: DriveEntry(drive, fallback: fallback).destination, at: end, coordinate: coordinate)
            }
        )
    }

    /// From the whole history, as the battery page works it out, so that the two
    /// never quote different numbers. Asked for after the page is up.
    @MainActor
    static func standby(environment: AppEnvironment, context: ModelContext) -> Double? {
        guard let profile = environment.selectedProfile, let vehicle = environment.selectedVehicle else { return nil }
        return StandbyDrainModel.medianPercentPerDay(StandbyDrainModel.periods(
            drives: DriveRepository(context: context).cached(serverID: profile.id, carID: vehicle.id, limit: nil),
            charges: ChargeRepository(context: context).cached(serverID: profile.id, carID: vehicle.id, limit: nil)
        ))
    }
}

/// A folded row exposes only its header. The following card overlaps the background,
/// leaving the full label and its tap target clear.
struct ActivityLine: View {
    @Environment(AppEnvironment.self) private var environment
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var typeSize
    let activity: LatestActivity
    let showsTime: Bool
    let expanded: Bool
    let overlaps: Bool

    private var cardColors: [Color] {
        if tone == .live {
            return [Palette.driveCardStart.color, Palette.driveCardEnd.color]
        }
        let ink = tone == .fast
            ? Color(red: 0.56, green: 0.25, blue: 0.07)
            : Color(red: 0.06, green: 0.36, blue: 0.30)
        return [ink, ink, ink.opacity(0.83)]
    }

    var body: some View {
        let overlap: CGFloat = overlaps ? 16 : 0
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        VStack(alignment: .leading, spacing: 18) {
            AdaptiveRow(spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: symbol)
                        .frame(width: expanded ? 40 : 30, height: expanded ? 40 : 30)
                        .background(.white.opacity(0.18), in: .rect(cornerRadius: 11))
                        .accessibilityHidden(true)
                    Text(title).textRole(.title).lineLimit(typeSize.isAccessibilitySize ? nil : (expanded ? 2 : 1))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Text(activity.start?.appFormatted(date: .omitted, time: .shortened) ?? "—")
                    .textRole(.body).fixedSize().frame(minHeight: expanded ? 40 : 30)
            }
            if expanded {
                VStack(spacing: 8) {
                    AdaptiveRow {
                        Text(amount).textRole(.metric).frame(maxWidth: .infinity, alignment: .leading)
                        Text(detail).textRole(.caption).multilineTextAlignment(.trailing)
                    }
                    if let end = activity.levels.end, (0...100).contains(end) {
                        HStack {
                            Image(systemName: "battery.75percent").accessibilityLabel("Battery")
                            GeometryReader { proxy in
                                Capsule().fill(.white.opacity(0.25))
                                    .overlay(alignment: .leading) {
                                        Capsule().fill(.white).frame(width: proxy.size.width * CGFloat(end) / 100)
                                    }
                            }
                            .frame(height: 6)
                            Text(levels(activity.levels.start, end) ?? "\(end)%")
                        }
                        .textRole(.micro)
                    }
                }
            }
        }
        .multilineTextAlignment(.leading)
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, expanded ? 16 : 10)
        .background {
            shape.fill(LinearGradient(colors: cardColors, startPoint: .bottomLeading, endPoint: .topTrailing))
                .padding(.bottom, -overlap)
                .shadow(color: .black.opacity(0.14), radius: 8, y: 2)
        }
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch activity {
        case .drive: "car"
        case .charge(let entry): entry.kind.symbol
        }
    }

    private var tone: Tone {
        switch activity {
        case .drive: .live
        case .charge(let entry): entry.kind.tone
        }
    }

    private var title: String {
        switch activity {
        case .drive(let entry): entry.route(locale: locale)
        case .charge(let entry): entry.address ?? locale.appString("Location not reported")
        }
    }

    private var when: String? {
        guard !showsTime, let start = activity.start else { return nil }
        return ActivityDay<DriveEntry>.title(start, locale: locale)
    }

    private var detail: String {
        switch activity {
        case .drive(let entry):
            [
                when, ValueFormatting.duration(minutes: entry.minutes),
                entry.efficiency.map { ValueFormatting.efficiency($0, units: environment.statusUnits, digits: 0) }
            ].compactMap { $0 }.joined(separator: " · ")
        case .charge(let entry):
            [when, ValueFormatting.duration(minutes: entry.minutes), entry.cost.map { ValueFormatting.currency($0) }]
                .compactMap { $0 }.joined(separator: " · ")
        }
    }

    private var amount: String {
        switch activity {
        case .drive(let entry): ValueFormatting.distance(entry.distance, units: environment.statusUnits)
        case .charge(let entry): entry.energyAdded.map { "+\(ValueFormatting.number($0, unit: "kWh"))" } ?? "—"
        }
    }
}
