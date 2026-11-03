import Foundation

public enum WireError: Error, Equatable, Sendable {
    case malformed
}

public enum WireMessage: Equatable, Sendable {
    case record(TakeID)
    case pause
    case resume
    case stop
    case writeSidecar(takeID: TakeID, bytes: Data)
    case ready
    case media(MediaTime)
    case failed(String)
    case sidecarWritten(TakeID)

    public func jsonUTF8() -> Data {
        Data(encodedObject().utf8)
    }

    public init(jsonUTF8 data: Data) throws {
        guard !data.isEmpty else {
            throw WireError.malformed
        }
        let object = try JSONSerialization.jsonObject(with: data)
        guard let dict = object as? [String: Any], let op = dict["op"] as? String else {
            throw WireError.malformed
        }
        switch op {
        case "record":
            self = .record(try Self.takeID(dict))
        case "pause":
            self = .pause
        case "resume":
            self = .resume
        case "stop":
            self = .stop
        case "writeSidecar":
            let id = try Self.takeID(dict)
            guard let encoded = dict["bytes"] as? String, let bytes = Data(base64Encoded: encoded) else {
                throw WireError.malformed
            }
            self = .writeSidecar(takeID: id, bytes: bytes)
        case "ready":
            self = .ready
        case "media":
            guard let milliseconds = Self.integer(dict["milliseconds"]), milliseconds >= 0 else {
                throw WireError.malformed
            }
            self = .media(MediaTime(milliseconds: milliseconds))
        case "failed":
            guard let message = dict["message"] as? String else {
                throw WireError.malformed
            }
            self = .failed(message)
        case "sidecarWritten":
            self = .sidecarWritten(try Self.takeID(dict))
        default:
            throw WireError.malformed
        }
    }

    private func encodedObject() -> String {
        switch self {
        case .record(let id):
            return "{\"op\":\"record\",\"takeId\":\(jsonQuoted(id.uuid.uuidString))}"
        case .pause:
            return "{\"op\":\"pause\"}"
        case .resume:
            return "{\"op\":\"resume\"}"
        case .stop:
            return "{\"op\":\"stop\"}"
        case .writeSidecar(let id, let bytes):
            let encoded = bytes.base64EncodedString()
            return "{\"op\":\"writeSidecar\",\"takeId\":\(jsonQuoted(id.uuid.uuidString)),\"bytes\":\(jsonQuoted(encoded))}"
        case .ready:
            return "{\"op\":\"ready\"}"
        case .media(let time):
            return "{\"op\":\"media\",\"milliseconds\":\(time.milliseconds)}"
        case .failed(let message):
            return "{\"op\":\"failed\",\"message\":\(jsonQuoted(message))}"
        case .sidecarWritten(let id):
            return "{\"op\":\"sidecarWritten\",\"takeId\":\(jsonQuoted(id.uuid.uuidString))}"
        }
    }

    private static func takeID(_ dict: [String: Any]) throws -> TakeID {
        guard let raw = dict["takeId"] as? String, let uuid = UUID(uuidString: raw) else {
            throw WireError.malformed
        }
        return TakeID(uuid)
    }

    private static func integer(_ value: Any?) -> Int? {
        if let int = value as? Int {
            return int
        }
        if let number = value as? NSNumber {
            return number.intValue
        }
        return nil
    }
}

private func jsonQuoted(_ text: String) -> String {
    var out = "\""
    for scalar in text.unicodeScalars {
        switch scalar {
        case "\"":
            out.append("\\\"")
        case "\\":
            out.append("\\\\")
        case "\n":
            out.append("\\n")
        case "\r":
            out.append("\\r")
        case "\t":
            out.append("\\t")
        default:
            if scalar.value < 0x20 {
                out.append(String(format: "\\u%04x", scalar.value))
            } else {
                out.append(String(scalar))
            }
        }
    }
    out.append("\"")
    return out
}
