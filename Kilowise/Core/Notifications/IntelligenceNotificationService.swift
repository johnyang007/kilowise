import Foundation
import UserNotifications

enum IntelligenceNotificationKeys {
    static let enabled = "intelligence.notifications.enabled"
    static let lowBattery = "intelligence.notifications.lowBattery"
    static let chargeComplete = "intelligence.notifications.chargeComplete"
    static let anomalies = "intelligence.notifications.anomalies"
    static let softwareUpdates = "intelligence.notifications.softwareUpdates"
    static let lowBatteryThreshold = "intelligence.notifications.lowBatteryThreshold"
}

struct IntelligenceNotificationPreferences: Sendable, Equatable {
    var enabled: Bool
    var lowBattery: Bool
    var chargeComplete: Bool
    var anomalies: Bool
    var softwareUpdates: Bool
    var lowBatteryThreshold: Int

    static func stored(in defaults: UserDefaults = .standard) -> Self {
        func bool(_ key: String, fallback: Bool) -> Bool {
            defaults.object(forKey: key) == nil ? fallback : defaults.bool(forKey: key)
        }
        let savedThreshold = defaults.object(forKey: IntelligenceNotificationKeys.lowBatteryThreshold) as? Int
        return Self(
            enabled: bool(IntelligenceNotificationKeys.enabled, fallback: false),
            lowBattery: bool(IntelligenceNotificationKeys.lowBattery, fallback: true),
            chargeComplete: bool(IntelligenceNotificationKeys.chargeComplete, fallback: true),
            anomalies: bool(IntelligenceNotificationKeys.anomalies, fallback: true),
            softwareUpdates: bool(IntelligenceNotificationKeys.softwareUpdates, fallback: true),
            lowBatteryThreshold: min(max(savedThreshold ?? 20, 10), 40)
        )
    }
}

enum IntelligenceNotificationAuthorization: Sendable, Equatable {
    case notDetermined
    case denied
    case authorized
}

/// Which car an alert is about.
///
/// Every identifier and fingerprint starts with this. They used to be the same
/// for every car, so looking at a second one cancelled the first one's pending
/// "charge complete" — and its low battery counted as already announced.
struct VehicleNotificationScope: Sendable, Equatable {
    let serverID: UUID
    let carID: Int

    func identifier(_ kind: String) -> String {
        "tessalytics.\(serverID.uuidString).\(carID).\(kind)"
    }

    /// The alerts a fresh status may replace. Anomalies are absent: they come
    /// from the history, not from a reading.
    var statusIdentifiers: [String] {
        ["low-battery", "charge-complete", "software-update"].map(identifier)
    }
}

struct PlannedIntelligenceNotification: Identifiable, Sendable, Equatable {
    let id: String
    let title: String
    let body: String
    let delay: TimeInterval?
    let fingerprint: String
}

struct IntelligenceNotificationPlanner {
    func statusNotifications(
        status: VehicleStatus,
        scope: VehicleNotificationScope,
        vehicleName: String,
        preferences: IntelligenceNotificationPreferences
    ) -> [PlannedIntelligenceNotification] {
        guard preferences.enabled else { return [] }
        var planned: [PlannedIntelligenceNotification] = []

        if preferences.lowBattery,
           let level = status.batteryDetails?.batteryLevel,
           level <= preferences.lowBatteryThreshold,
           status.chargingDetails?.pluggedIn != true {
            planned.append(
                PlannedIntelligenceNotification(
                    id: scope.identifier("low-battery"),
                    title: AppText.format("%@ battery is low", vehicleName),
                    body: AppText.format("The last reported level is %@%%. Consider charging before your next drive.", "\(level)"),
                    delay: nil,
                    fingerprint: "low-battery-\(level / 5)"
                )
            )
        }

        if preferences.chargeComplete,
           status.chargingDetails?.pluggedIn == true,
           status.chargingDetails?.chargingState?.localizedCaseInsensitiveContains("charging") == true,
           let hours = status.chargingDetails?.timeToFullCharge,
           hours > 0 {
            let target = status.chargingDetails?.chargeLimitSoc ?? 100
            planned.append(
                PlannedIntelligenceNotification(
                    id: scope.identifier("charge-complete"),
                    title: AppText.format("%@ should be ready", vehicleName),
                    body: AppText.format("The charge should reach its %@%% limit.", "\(target)"),
                    delay: max(60, hours * 3_600),
                    fingerprint: "charge-complete-\(target)"
                )
            )
        }

        if preferences.softwareUpdates,
           status.carVersions?.updateAvailable == true {
            let version = status.carVersions?.updateVersion?.nilIfEmpty
            planned.append(
                PlannedIntelligenceNotification(
                    id: scope.identifier("software-update"),
                    title: AppText.string("Software update available"),
                    body: version.map { AppText.format("%1$@ can update to %2$@.", vehicleName, $0) }
                        ?? AppText.format("%@ can update to a new version.", vehicleName),
                    delay: nil,
                    fingerprint: "software-\(version ?? "unknown")"
                )
            )
        }
        return planned
    }

    func insightNotifications(
        insights: [VehicleInsight],
        scope: VehicleNotificationScope,
        vehicleName: String,
        preferences: IntelligenceNotificationPreferences,
        now: Date = .now
    ) -> [PlannedIntelligenceNotification] {
        guard preferences.enabled, preferences.anomalies else { return [] }
        // At most one alert a week for each kind. The message carries a percentage
        // that moves with every drive, so a fingerprint of the text would announce
        // the same trend again and again now that this runs on every sync.
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .current
        let week = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: now)
        let period = "\(week.yearForWeekOfYear ?? 0)-W\(week.weekOfYear ?? 0)"
        return insights
            .map { insight in
                PlannedIntelligenceNotification(
                    id: scope.identifier("insight.\(insight.id)"),
                    title: "\(vehicleName): \(insight.title)",
                    body: insight.message,
                    delay: nil,
                    fingerprint: "insight-\(insight.id)-\(period)"
                )
            }
    }
}

/// The part of the notification centre this app uses, so that tests can see what
/// was scheduled and cancelled.
protocol NotificationScheduling: Sendable {
    func authorization() async -> IntelligenceNotificationAuthorization
    func removePending(identifiers: [String])
    func removeAllPending()
    func add(_ planned: PlannedIntelligenceNotification) async throws
}

struct SystemNotificationCenter: NotificationScheduling {
    func authorization() async -> IntelligenceNotificationAuthorization {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return .authorized
        case .denied:
            return .denied
        case .notDetermined:
            return .notDetermined
        @unknown default:
            return .denied
        }
    }

    func removePending(identifiers: [String]) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    func removeAllPending() { UNUserNotificationCenter.current().removeAllPendingNotificationRequests() }

    func add(_ planned: PlannedIntelligenceNotification) async throws {
        let content = UNMutableNotificationContent()
        content.title = planned.title
        content.body = planned.body
        content.sound = .default
        let trigger = planned.delay.map { UNTimeIntervalNotificationTrigger(timeInterval: max(1, $0), repeats: false) }
        try await UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: planned.id, content: content, trigger: trigger)
        )
    }
}

actor IntelligenceNotificationService {
    static let shared = IntelligenceNotificationService()

    private let center: any NotificationScheduling
    private let defaults: UserDefaults
    private let planner = IntelligenceNotificationPlanner()

    init(center: any NotificationScheduling = SystemNotificationCenter(), defaults: UserDefaults = .standard) {
        self.center = center
        self.defaults = defaults
    }

    func authorization() async -> IntelligenceNotificationAuthorization {
        await center.authorization()
    }

    func requestAuthorization() async throws -> Bool {
        try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])
    }

    /// Everything still waiting to fire. In practice that is "charge complete",
    /// the only alert scheduled ahead, for every car that has one.
    func cancelPending() { center.removeAllPending() }

    func cancelPending(for scopes: [VehicleNotificationScope]) {
        center.removePending(identifiers: scopes.flatMap(\.statusIdentifiers))
    }

    /// Asked whether or not alerts are on: what an earlier reading scheduled has
    /// to go either way.
    func updateStatusNotifications(
        status: VehicleStatus,
        scope: VehicleNotificationScope,
        vehicleName: String,
        preferences: IntelligenceNotificationPreferences
    ) async {
        // This car's alerts only. Another car's "charge complete" is still due.
        center.removePending(identifiers: scope.statusIdentifiers)
        guard preferences.enabled, await authorization() == .authorized else { return }
        let requests = planner.statusNotifications(
            status: status,
            scope: scope,
            vehicleName: vehicleName,
            preferences: preferences
        )
        for request in requests {
            await schedule(request, alwaysReplace: request.delay != nil)
        }
    }

    func publishInsightNotifications(
        insights: [VehicleInsight],
        scope: VehicleNotificationScope,
        vehicleName: String,
        preferences: IntelligenceNotificationPreferences
    ) async {
        guard preferences.enabled, await authorization() == .authorized else { return }
        let requests = planner.insightNotifications(
            insights: insights,
            scope: scope,
            vehicleName: vehicleName,
            preferences: preferences
        )
        for request in requests { await schedule(request, alwaysReplace: false) }
    }

    func sendTestNotification() async throws {
        try await center.add(
            PlannedIntelligenceNotification(
                id: "tessalytics.test",
                title: AppText.string("Kilowise alerts are on"),
                body: AppText.string("Alerts about your car will appear here."),
                delay: 1,
                fingerprint: "test"
            )
        )
    }

    private func schedule(_ planned: PlannedIntelligenceNotification, alwaysReplace: Bool) async {
        let defaultsKey = "intelligence.notification.fingerprint.\(planned.id)"
        if !alwaysReplace, defaults.string(forKey: defaultsKey) == planned.fingerprint { return }

        do {
            try await center.add(planned)
            defaults.set(planned.fingerprint, forKey: defaultsKey)
        } catch {
            // Notification delivery is best-effort; the in-app insight remains available.
        }
    }
}
