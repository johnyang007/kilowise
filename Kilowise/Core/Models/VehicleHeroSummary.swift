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

    /// - Parameter placeName: where the car is, resolved on the device from its
    ///   coordinate. A geofence still wins when there is one: "Home" is what the
    ///   owner called the place, and no geocoder will improve on that.
    init(status: VehicleStatus?, placeName: String? = nil) {
        // Resolved on this device from the coordinate, and from nothing else.
        //
        // The server's geofence was the first choice here and it was wrong more
        // often than it was right: TeslaMate names a place only when a *drive*
        // ended inside one an owner had drawn, so a car parked anywhere else kept
        // reporting the last named place it had visited — a home address, shown
        // for days, for a car that was nowhere near it. A geocoded coordinate is
        // about where the car is now, which is the only thing this line claims.
        let location = placeName?.nilIfEmpty
        let state = status?.state?.lowercased()
        let shift = status?.drivingDetails?.shiftState?.uppercased()
        let chargingState = status?.chargingDetails?.chargingState?.lowercased()
        let isDriving = state == "driving" || (shift.map { ["D", "R", "N"].contains($0) } ?? false)
        let isCharging = chargingState == "charging" || (status?.chargingDetails?.reportedPower ?? 0) > 0
        let isPluggedIn = status?.chargingDetails?.pluggedIn == true

        placeText = location
        shiftState = shift?.nilIfEmpty
        selfDriving = status?.selfDrivingMode
        isStoppedInDrive = status?.isStoppedInDrive ?? false
        if isDriving {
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
        } else if state == "offline" {
            activity = .offline
            stateNoun = "Offline"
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
