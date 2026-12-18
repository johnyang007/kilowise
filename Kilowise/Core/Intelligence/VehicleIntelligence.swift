import Foundation

enum VehicleInsightSeverity: Int, Sendable, Equatable {
    case warning
    case critical
}

struct VehicleInsight: Identifiable, Sendable, Equatable {
    let id: String
    let title: String
    let message: String
    let severity: VehicleInsightSeverity
}

/// Runs the checks away from the main actor; a long history is a lot of rows.
actor VehicleIntelligenceService {
    static let shared = VehicleIntelligenceService()

    func insights(
        drives: [AnalyticsDriveSample],
        status: VehicleStatus?
    ) -> [VehicleInsight] {
        VehicleIntelligenceEngine().insights(drives: drives, status: status)
    }
}

/// Finds what is worth telling an owner about in the recorded history.
struct VehicleIntelligenceEngine {
    func insights(
        drives unsortedDrives: [AnalyticsDriveSample],
        status: VehicleStatus?
    ) -> [VehicleInsight] {
        let drives = unsortedDrives.sorted { $0.date < $1.date }
        var results: [VehicleInsight] = []

        if let battery = status?.batteryDetails?.batteryLevel,
           battery <= 20,
           status?.chargingDetails?.pluggedIn != true {
            results.append(
                VehicleInsight(
                    id: "low-battery",
                    title: AppText.string("Low battery needs attention"),
                    message: AppText.format("The last reported battery level is %@%% and the vehicle is not plugged in.", "\(battery)"),
                    severity: battery <= 10 ? .critical : .warning
                )
            )
        }

        let efficiencyValues = drives.compactMap { drive in drive.efficiency.map { (drive.date, $0) } }
        let recentEfficiency = efficiencyValues.suffix(8).map { $0.1 }
        let baselineEfficiency = efficiencyValues.dropLast(min(8, efficiencyValues.count)).suffix(24).map { $0.1 }
        if let recent = mean(recentEfficiency), let baseline = mean(baselineEfficiency), baseline > 0, recent > baseline * 1.12 {
            let increase = (recent / baseline - 1) * 100
            results.append(
                VehicleInsight(
                    id: "efficiency-change",
                    title: AppText.string("Energy use is trending higher"),
                    message: AppText.format("Recent reported consumption is about %@%% above your prior baseline.", "\(Int(increase.rounded()))"),
                    severity: .warning
                )
            )
        }

        return results.sorted { $0.severity.rawValue > $1.severity.rawValue }
    }

    private func mean(_ values: [Double]) -> Double? {
        values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
    }
}
