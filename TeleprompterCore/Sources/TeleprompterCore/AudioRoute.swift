import Foundation

/// The kind of microphone port iOS routes audio from.
public enum InputKind: String, Codable, Equatable, Sendable, CaseIterable {
    case usb
    case wired
    case lineIn
    case bluetooth
    case builtIn
    case other

    /// Short label for the overlay.
    public var label: String {
        switch self {
        case .usb:
            "USB"
        case .wired:
            "Wired"
        case .lineIn:
            "Line in"
        case .bluetooth:
            "Bluetooth"
        case .builtIn:
            "Built-in"
        case .other:
            "Other"
        }
    }

    /// Lower is preferred. A plugged-in receiver beats a headset, which beats the built-in mic.
    var rank: Int {
        switch self {
        case .usb:
            0
        case .wired:
            1
        case .lineIn:
            2
        case .bluetooth:
            3
        case .other:
            4
        case .builtIn:
            5
        }
    }
}

/// One audio input port, as `AVAudioSession` reports it.
public struct AudioInput: Codable, Equatable, Sendable {
    /// The port name, for example "DJI Mic 2" or "iPhone Microphone".
    public let name: String
    /// The raw `AVAudioSession.Port` value, for example "USBAudio".
    public let port: String
    public let kind: InputKind

    public init(name: String, port: String, kind: InputKind) {
        self.name = name
        self.port = port
        self.kind = kind
    }

    public var isExternal: Bool {
        kind != .builtIn
    }

    /// True when the port name says DJI, as DJI Mic receivers do.
    public var looksLikeDJI: Bool {
        name.range(of: "DJI", options: .caseInsensitive) != nil
    }

    /// "DJI Mic 2 · USB"
    public var label: String {
        "\(name) · \(kind.label)"
    }

    /// The input a take should record from: an external mic when one is connected,
    /// DJI first among equals, else the built-in mic. Nil when there are no inputs.
    public static func preferred(_ inputs: [AudioInput]) -> AudioInput? {
        inputs.enumerated().min { a, b in
            let left = (a.element.kind.rank, a.element.looksLikeDJI ? 0 : 1, a.offset)
            let right = (b.element.kind.rank, b.element.looksLikeDJI ? 0 : 1, b.offset)
            return left < right
        }?.element
    }
}

/// The input that was recording from `tMediaSec` on.
public struct AudioInputStamp: Codable, Equatable, Sendable {
    public let tMediaSec: Double
    public let input: AudioInput

    public init(tMediaSec: Double, input: AudioInput) {
        self.tMediaSec = tMediaSec
        self.input = input
    }
}
