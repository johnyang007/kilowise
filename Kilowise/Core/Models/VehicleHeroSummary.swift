import Foundation

struct VehicleHeroSummary: Equatable {
    enum Activity: Equatable {
        case driving, charging, pluggedIn, parked, asleep, offline, unavailable

        var symbol: String {
            switch self {
            case .driving: "location.north.line.fill"
            case .charging: "bolt.fill"
            case .pluggedIn: "powerplug.fill"
            case .parked: "parkingsign.circle.fill"
            case .asleep: "moon.zzz.fill"
            case .offline: "wifi.slash"
            case .unavailable: "exclamationmark.circle"
            }
        }
    }

    let activity: Activity
    /// What the car is doing, in a word or two. An English key, for the view to
    /// localize.
    let stateNoun: String
    /// Where the car is, without a state word in front of it.
    let placeText: String?
    let batteryText: String
    /// 0...1 for the ring gauge, nil when the level is unknown.
    let batteryFraction: Double?
    /// The configured charge limit as a fraction, for the ring's tick.
    let chargeLimitFraction: Double?
    /// What is steering, when the server says. Nil is "the server does not
    /// report it", and draws nothing at all.
    let selfDriving: SelfDrivingMode?
    /// Whether the car is in a drive and standing still.
    let isStoppedInDrive: Bool
    /// The gear the car reports, uppercased — P, R, N or D — or nil when the
    /// server says nothing.
    let shiftState: String?

    /// - Parameter placeName: where the car is, as `AppEnvironment.placeName` has
    ///   it: the owner's own name for the place, or else its geocoded address.
    init(status: VehicleStatus?, placeName: String? = nil) {
        // Only what the caller resolved. The geofence in `status` can be the last
        // drive's rather than the car's own, and telling the two apart takes more
        // than one reading — see `AppEnvironment.placeAlias`.
        let location = placeName?.nilIfEmpty
        let state = status?.state?.lowercased()
        let shift = status?.drivingDetails?.shiftState?.uppercased()
        let chargingState = status?.chargingDetails?.chargingState?.lowercased()
        let isCharging = chargingState == "charging" || (status?.chargingDetails?.reportedPower ?? 0) > 0
        let isPluggedIn = status?.chargingDetails?.pluggedIn == true

        placeText = location
        shiftState = shift?.nilIfEmpty
        selfDriving = status?.selfDrivingMode
        isStoppedInDrive = status?.isStoppedInDrive ?? false
        if state == "offline" {
            activity = .offline
            stateNoun = "Offline"
        } else if status?.isDriving == true {
            activity = .driving
            // Reverse and neutral outrank everything: they are the surprising
            // thing about the reading. And a car at a red light is not "Driving"
            // at 0 mph — standing still in the middle of a journey is its own
            // thing, and saying so is the difference between a screen that looks
            // stuck and one that is telling you what the car is doing.
            stateNoun = status?.drivingDetails?.notableGear
                ?? (status?.isStoppedInDrive == true ? "Stopped" : "Driving")
        } else if isCharging {
            activity = .charging
            stateNoun = "Charging"
        } else if isPluggedIn {
            activity = .pluggedIn
            stateNoun = chargingState == "complete" ? "Charge complete" : "Plugged in"
        } else if state == "asleep" || state == "suspended" {
            activity = .asleep
            stateNoun = "Asleep"
        } else if status != nil {
            activity = .parked
            stateNoun = "Parked"
        } else {
            activity = .unavailable
            stateNoun = "Waiting"
        }

        if let level = status?.batteryDetails?.batteryLevel {
            batteryText = level.formatted()
            batteryFraction = Double(level) / 100
        } else {
            batteryText = "—"
            batteryFraction = nil
        }
        chargeLimitFraction = status?.chargingDetails?.reportedChargeLimit.map { Double($0) / 100 }
    }
}
