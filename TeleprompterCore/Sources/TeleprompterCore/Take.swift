import Foundation

/// What happened at one point of the take.
public enum TimelineKind: String, Codable, Equatable, Sendable, CaseIterable {
    case start
    case pause
    case resume
    case stop
    case advance
    case hold
    case jumpBack

    public init(_ command: SessionCommand) {
        switch command {
        case .start:
            self = .start
        case .pause:
            self = .pause
        case .resume:
            self = .resume
        case .stop:
            self = .stop
        }
    }
}

/// Who moved the prompt.
public enum MoveSource: String, Codable, Equatable, Sendable {
    case speech
    case tap
    /// Fixed-pace scrolling, used when voice follow is off.
    case pace
}

/// One timeline event, placed on the movie timeline.
///
/// `position` is the prompt cursor after the event: the number of script words read,
/// so `scriptWords[position]` is the next word. `line` is the overlay line at that cursor.
public struct TakeEvent: Codable, Equatable, Sendable {
    public let kind: TimelineKind
    public let tMediaSec: Double
    public let position: Int?
    public let line: Int?
    /// For advance and jumpBack, the cursor before the move.
    public let from: Int?
    public let source: MoveSource?
    /// The last words the recognizer heard, as recognized.
    public let spoken: String?

    public init(
        kind: TimelineKind,
        tMediaSec: Double,
        position: Int? = nil,
        line: Int? = nil,
        from: Int? = nil,
        source: MoveSource? = nil,
        spoken: String? = nil
    ) {
        self.kind = kind
        self.tMediaSec = tMediaSec
        self.position = position
        self.line = line
        self.from = from
        self.source = source
        self.spoken = spoken
    }
}

/// Everything that one movie file saw: controls and prompt moves.
///
/// `tMediaSec` is time in the saved movie. A paused stretch is not in the file,
/// so Resume lands on the same time as the Pause before it.
public struct TakeLog: Equatable, Sendable {
    public private(set) var events: [TakeEvent] = []
    public private(set) var phase = SessionPhase.idle
    /// The microphone the take recorded from, and each change while it ran.
    public private(set) var audioInputs: [AudioInputStamp] = []

    public init() {}

    /// Records a control at the movie's recorded duration, with the prompt cursor at that moment.
    /// Returns false and records nothing when the control does not change the phase,
    /// or when the take already stopped.
    @discardableResult
    public mutating func record(
        _ command: SessionCommand,
        mediaSec: Double,
        position: Int? = nil,
        line: Int? = nil
    ) -> Bool {
        let next = phase.apply(command)
        guard next != phase, !(phase == .idle && !events.isEmpty) else {
            return false
        }
        let t: Double
        switch (phase, command) {
        case (.idle, _):
            t = 0
        case (.paused, _):
            t = lastTime
        default:
            t = time(mediaSec)
        }
        events.append(TakeEvent(kind: TimelineKind(command), tMediaSec: t, position: position, line: line))
        phase = next
        return true
    }

    /// Records a prompt move. Only a rolling take records moves; the prompt is frozen otherwise.
    @discardableResult
    public mutating func note(
        _ move: FollowMove,
        source: MoveSource,
        spoken: String?,
        line: Int?,
        mediaSec: Double
    ) -> Bool {
        guard phase == .recording else {
            return false
        }
        let event: TakeEvent
        let t = time(mediaSec)
        switch move {
        case let .advance(from, to):
            event = TakeEvent(kind: .advance, tMediaSec: t, position: to, line: line, from: from, source: source, spoken: spoken)
        case let .jumpBack(from, to):
            event = TakeEvent(kind: .jumpBack, tMediaSec: t, position: to, line: line, from: from, source: source, spoken: spoken)
        case let .hold(at):
            event = TakeEvent(kind: .hold, tMediaSec: t, position: at, line: line, source: source, spoken: spoken)
        }
        events.append(event)
        return true
    }

    /// Records the active microphone. Ignored before Start, after Stop, and when it did not change.
    @discardableResult
    public mutating func route(_ input: AudioInput, mediaSec: Double) -> Bool {
        guard phase != .idle, audioInputs.last?.input != input else {
            return false
        }
        let t = phase == .paused ? lastTime : time(mediaSec)
        audioInputs.append(AudioInputStamp(tMediaSec: max(t, audioInputs.last?.tMediaSec ?? 0), input: input))
        return true
    }

    private var lastTime: Double {
        events.last?.tMediaSec ?? 0
    }

    /// Movie time in milliseconds that never goes backward.
    private func time(_ mediaSec: Double) -> Double {
        mediaSec.isFinite ? max(lastTime, Self.millis(mediaSec)) : lastTime
    }

    private static func millis(_ seconds: Double) -> Double {
        (seconds * 1000).rounded() / 1000
    }
}

/// The JSON written next to `Takes/<id>.mov` as `Takes/<id>.json`.
public struct TakeSidecar: Codable, Equatable, Sendable {
    public static let currentVersion = 2

    public let version: Int
    public let id: String
    public let movie: String
    /// The full script as typed.
    public let script: String
    /// The script words that event positions count. `position` 0 is before the first word.
    public let scriptWords: [String]
    public let events: [TakeEvent]
    /// The microphone that recorded the movie, and each change while it ran.
    public let audioInputs: [AudioInputStamp]

    public init(id: String, script: Script, events: [TakeEvent], audioInputs: [AudioInputStamp] = []) {
        version = Self.currentVersion
        self.id = id
        movie = TakeFiles.movieName(id)
        self.script = script.text
        scriptWords = script.words.map(\.text)
        self.events = events
        self.audioInputs = audioInputs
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
