import Foundation

/// One control that reached the movie, placed on the movie timeline.
public struct TakeEvent: Codable, Equatable, Sendable {
    public let kind: SessionCommand
    public let tMediaSec: Double

    public init(kind: SessionCommand, tMediaSec: Double) {
        self.kind = kind
        self.tMediaSec = tMediaSec
    }
}

/// The Start, Pause, Resume, and Stop that one movie file saw.
///
/// `tMediaSec` is time in the saved movie. A paused stretch is not in the file,
/// so Resume lands on the same time as the Pause before it.
public struct TakeLog: Equatable, Sendable {
    public private(set) var events: [TakeEvent] = []
    public private(set) var phase = SessionPhase.idle

    public init() {}

    /// Records a control at the movie's recorded duration.
    /// Returns false and records nothing when the control does not change the phase,
    /// or when the take already stopped.
    @discardableResult
    public mutating func record(_ command: SessionCommand, mediaSec: Double) -> Bool {
        let next = phase.apply(command)
        guard next != phase, !(phase == .idle && !events.isEmpty) else {
            return false
        }
        let last = events.last?.tMediaSec ?? 0
        let t: Double
        switch (phase, command) {
        case (.idle, _):
            t = 0
        case (.paused, _):
            t = last
        default:
            t = mediaSec.isFinite ? max(last, Self.millis(mediaSec)) : last
        }
        events.append(TakeEvent(kind: command, tMediaSec: t))
        phase = next
        return true
    }

    private static func millis(_ seconds: Double) -> Double {
        (seconds * 1000).rounded() / 1000
    }
}

/// The JSON written next to `Takes/<id>.mov` as `Takes/<id>.json`.
public struct TakeSidecar: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public let version: Int
    public let id: String
    public let movie: String
    public let events: [TakeEvent]

    public init(id: String, events: [TakeEvent]) {
        version = Self.currentVersion
        self.id = id
        movie = TakeFiles.movieName(id)
        self.events = events
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> TakeSidecar {
        try JSONDecoder().decode(TakeSidecar.self, from: data)
    }
}

public enum TakeFiles {
    public static let folderName = "Takes"

    public static func folder(in documents: URL) -> URL {
        documents.appendingPathComponent(folderName, isDirectory: true)
    }

    public static func movieName(_ id: String) -> String {
        "\(id).mov"
    }

    public static func sidecarName(_ id: String) -> String {
        "\(id).json"
    }

    /// Writes `<id>.json` into `folder` and returns its URL.
    @discardableResult
    public static func write(_ sidecar: TakeSidecar, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent(sidecarName(sidecar.id))
        try sidecar.encoded().write(to: url, options: .atomic)
        return url
    }
}
