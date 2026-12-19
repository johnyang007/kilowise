import Foundation
import SwiftProtobuf

/// Keep the received bytes beside the typed response. A batch contains complete
/// single-drive responses, so cache writes never re-encode telemetry samples.
struct ProtobufResponse: Sendable {
    static let mediaType = "application/protobuf"
    let bytes: Data
    let message: KWReply

    init(_ bytes: Data) throws {
        guard let message = try? KWReply(serializedBytes: bytes), message.body != nil else {
            throw ClientError.decoding
        }
        self.bytes = bytes
        self.message = message
    }

    var units: UnitsDTO? { message.meta.hasUnits ? message.meta.units.model.unitsDTO : nil }

    func drive(expectedID: Int? = nil) throws -> DriveDetailResult {
        guard case .drive(let data) = message.body, data.hasDrive,
              expectedID == nil || Int(data.drive.id) == expectedID,
              Int32(exactly: data.drive.id) != nil else { throw ClientError.decoding }
        return DriveDetailResult(
            drive: data.drive.model.detailDTO, isSampled: message.meta.detail.model.isSampled, wireData: bytes
        )
    }

    func charge(carID: Int, expectedID: Int? = nil) throws -> ChargeDataDTO {
        guard case .charge(let data) = message.body else { throw ClientError.decoding }
        guard data.hasCharge else { throw ClientError.notFound }
        guard expectedID == nil || Int(data.charge.id) == expectedID,
              Int32(exactly: data.charge.id) != nil else { throw ClientError.decoding }
        return ChargeDataDTO(
            car: CarReferenceDTO(carId: carID, carName: nil), charge: data.charge.model.detailDTO,
            units: units, wireData: bytes
        )
    }

    func track() throws -> [[CoordinateDTO]] {
        guard case .track(let data) = message.body else { throw ClientError.decoding }
        return try data.segments.map { segment in
            let values = segment.points
            guard values.count.isMultiple(of: 2) else { throw ClientError.decoding }
            return stride(from: 0, to: values.count, by: 2).map {
                CoordinateDTO(latitude: values[$0], longitude: values[$0 + 1])
            }
        }
    }
}
