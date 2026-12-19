import Foundation
import SwiftProtobuf
@testable import Kilowise

/// Keep test input readable. Only binary messages cross the test transports.
enum WireFixtures {
    private static let dates: Set<String> = [
        "date", "start_date", "end_date", "state_since", "installed_at", "generated_at",
        "observed_at", "first_drive_at", "last_drive_at", "first_seen_at", "updated_at"
    ]

    private static func fields(_ value: Any) -> Any {
        if let items = value as? [Any] { return items.map(fields) }
        guard let object = value as? [String: Any] else { return value }
        var result = [String: Any]()
        for (name, field) in object {
            if dates.contains(name) {
                if let string = field as? String, let date = FlexibleDateParser.date(from: string) {
                    result[name + "_us"] = Int64((date.timeIntervalSince1970 * 1_000_000).rounded())
                }
            } else if name == "points", let pairs = field as? [[Double]] {
                result[name] = pairs.flatMap { $0 }
            } else {
                result[name] = fields(field)
            }
        }
        return result
    }

    static func headers(_ request: URLRequest) -> [String: String] {
        ["Content-Type": request.url!.path.hasSuffix("/api/ping") ? "application/json" : ProtobufResponse.mediaType]
    }

    static func reply(_ text: String, path: String = "", status: Int = 200) throws -> Data {
        let input = Data(text.utf8)
        if path.hasSuffix("/api/ping") { return input }
        var options = JSONDecodingOptions()
        options.ignoreUnknownFields = true
        if status >= 400 { return try KWProblemBody(jsonUTF8Data: input, options: options).serializedData() }
        guard let object = fields(try JSONSerialization.jsonObject(with: input)) as? [String: Any],
              var data = object["data"] as? [String: Any] else { throw ClientError.decoding }
        if var state = data["state"] as? [String: Any], state["vehicle_id"] == nil {
            state["vehicle_id"] = path.split(separator: "/").dropLast().last.flatMap { Int($0) } ?? 1
            data["state"] = state
        }
        let meta = object["meta"] ?? [:]
        func encode(_ kind: String, _ value: Any) throws -> KWReply {
            var envelope: [String: Any] = ["meta": meta]
            if !kind.isEmpty && kind != "meta" { envelope[kind] = value }
            let bytes = try JSONSerialization.data(withJSONObject: envelope)
            return try KWReply(jsonUTF8Data: bytes, options: options)
        }
        if path.hasSuffix("/drives/details"), let drives = data["drives"] as? [[String: Any]] {
            var batch = KWReply()
            batch.batch.items = try drives.map { try encode("drive", ["drive": $0]).serializedData() }
            return try batch.serializedData()
        }
        let kind = path.hasSuffix("/v2") ? "discovery"
            : data["segments"] != nil ? "track"
            : data.keys.filter { $0 != "meta" }.sorted().first ?? ""
        return try encode(kind, data).serializedData()
    }

    static func frame(_ text: String, id: Int = 1, delta: Bool = false) throws -> Data {
        let response = try ProtobufResponse(reply(text))
        guard case .state(let state) = response.message.body, state.hasState else { throw ClientError.decoding }
        var frame = KWFrame()
        frame.sequence = UInt64(id)
        frame.delta = delta
        frame.state = state.state
        frame.meta = response.message.meta
        return try frame.serializedData()
    }

    static func packet(_ text: String, id: Int = 1, delta: Bool = false) throws -> Data {
        let body = try frame(text, id: id, delta: delta)
        return withUnsafeBytes(of: UInt32(body.count).bigEndian) { Data($0) } + body
    }

    static func decode(body: Data, carID: Int) -> StatusDataDTO? {
        guard let bytes = try? frame(String(decoding: body, as: UTF8.self)) else { return nil }
        var assembler = LiveStateAssembler(carID: carID)
        return assembler.consume(bytes)
    }
}
