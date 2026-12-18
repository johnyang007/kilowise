import Foundation

/// One wheel, and the two readings the car gives for it.
enum TyreCorner: String, CaseIterable, Identifiable {
    case frontLeft, frontRight, rearLeft, rearRight

    var id: String { rawValue }

    var title: String {
        switch self {
        case .frontLeft: "Front left"
        case .frontRight: "Front right"
        case .rearLeft: "Rear left"
        case .rearRight: "Rear right"
        }
    }

    func pressure(_ tyres: TPMSDTO?) -> Double? {
        switch self {
        case .frontLeft: TPMSDTO.reported(tyres?.tpmsPressureFl)
        case .frontRight: TPMSDTO.reported(tyres?.tpmsPressureFr)
        case .rearLeft: TPMSDTO.reported(tyres?.tpmsPressureRl)
        case .rearRight: TPMSDTO.reported(tyres?.tpmsPressureRr)
        }
    }

    /// The car's own soft-pressure flag, when it reports one.
    func warning(_ tyres: TPMSDTO?) -> Bool? {
        switch self {
        case .frontLeft: tyres?.tpmsWarningFl
        case .frontRight: tyres?.tpmsWarningFr
        case .rearLeft: tyres?.tpmsWarningRl
        case .rearRight: tyres?.tpmsWarningRr
        }
    }

    func warns(_ tyres: TPMSDTO?) -> Bool { warning(tyres) == true }

    /// What the car said about this corner, distinguishing "fine" from "unknown".
    func detail(_ tyres: TPMSDTO?) -> String {
        switch warning(tyres) {
        case true: "The car flagged this one"
        case false: "No warning"
        default: pressure(tyres) == nil ? "No sensor reading" : "The car did not say"
        }
    }
}
