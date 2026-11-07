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
    /// Words the recognizer heard, in time order.
    public private(set) var words: [SpokenWord] = []

    public init() {}

    /// Adds recognized words. Ignored before Start. Words that arrive just after Stop still
    /// count, since the recognizer finishes its last utterance a moment later.
    /// A word that ended before the movie began is dropped; one that straddles 0 starts at 0.
    public mutating func hear(_ heard: [SpokenWord]) {
        guard !events.isEmpty else {
            return
        }
        for var word in heard where word.end > 0 || word.start == 0 {
            if word.start < 0 {
                word = SpokenWord(
                    text: word.text,
                    start: 0,
                    end: word.end,
                    conf: word.conf,
                    utterance: word.utterance,
                    scriptIndex: word.scriptIndex
                )
            }
            let at = words.firstIndex(where: { $0.start > word.start }) ?? words.count
            words.insert(word, at: at)
        }
    }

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

/// Camera and file facts for the movie.
public struct VideoInfo: Codable, Equatable, Sendable {
    public let width: Int
    public let height: Int
    public let fps: Double
    public let codec: String
    public let mirrored: Bool

    public init(width: Int, height: Int, fps: Double, codec: String, mirrored: Bool) {
        self.width = width
        self.height = height
        self.fps = (fps * 100).rounded() / 100
        self.codec = codec
        self.mirrored = mirrored
    }
}

/// Facts about the take as a file.
public struct TakeInfo: Codable, Equatable, Sendable {
    /// The take name, such as `take(3)`. Unique within its date folder.
    public let id: String
    public let movie: String
    /// The date folder, such as `07_11_2026`: the day Start was tapped.
    public let folder: String
    /// When Start was tapped, ISO-8601 with the local offset.
    public let recordedAt: String
    /// The speech recognition language, such as `en-US` or `zh-HK`.
    public let language: String
    /// The saved movie's length. Paused stretches are not in it.
    public let durationSec: Double
    public let video: VideoInfo?
    /// The microphone it started recording from.
    public let mic: String?
}

/// The script as typed, and the words that `scriptIndex` and event positions count.
public struct ScriptInfo: Codable, Equatable, Sendable {
    public let text: String
    /// One entry per script word; one per character for Chinese.
    public let words: [String]
}

/// The JSON written next to `<dd_MM_yyyy>/take(N).mov` as `<dd_MM_yyyy>/take(N).json`.
///
/// Read `summary` first: it is small and says which line attempts to keep, where the
/// silences and ad-libs are, and where Pause joined the movie. `words` and `events` are the
/// facts it was built from. Every time is in seconds of the movie file.
public struct TakeSidecar: Codable, Equatable, Sendable {
    public static let currentVersion = 4

    public let version: Int
    public let take: TakeInfo
    public let summary: TakeSummary
    public let words: [SpokenWord]
    public let script: ScriptInfo
    public let events: [TakeEvent]
    /// The microphone that recorded the movie, and each change while it ran.
    public let audioInputs: [AudioInputStamp]

    /// Aligns `words` to the script and builds the summary.
    public init(
        id: String,
        script: Script,
        events: [TakeEvent],
        audioInputs: [AudioInputStamp] = [],
        words: [SpokenWord] = [],
        folder: String = "",
        recordedAt: String = "",
        language: String = "",
        durationSec: Double? = nil,
        video: VideoInfo? = nil
    ) {
        let duration = Millis.round(durationSec ?? events.last?.tMediaSec ?? 0)
        let indices = TakeSummary.align(script: script, words: words, events: events, from: events.first?.position ?? 0)
        var aligned = words
        for i in aligned.indices {
            aligned[i].scriptIndex = indices[i]
        }
        version = Self.currentVersion
        take = TakeInfo(
            id: id,
            movie: TakeFiles.movieName(id),
            folder: folder,
            recordedAt: recordedAt,
            language: language,
            durationSec: duration,
            video: video,
            mic: audioInputs.first?.input.label
        )
        summary = TakeSummary.make(script: script, words: aligned, events: events, durationSec: duration)
        self.words = aligned
        self.script = ScriptInfo(text: script.text, words: script.words.map(\.text))
        self.events = events
        self.audioInputs = audioInputs
    }

    /// Pretty JSON in field order: version, take, summary, words, script, events, audioInputs.
    /// Always in that order, with each word and event on one line (see `OrderedJSON`), so the
    /// first lines of the file are the take facts and the summary.
    public func encoded() throws -> Data {
        Data(try OrderedJSON.string(self).utf8)
    }

    public static func decode(_ data: Data) throws -> TakeSidecar {
        try JSONDecoder().decode(TakeSidecar.self, from: data)
    }
}

/// Where takes go: `Documents/<dd_MM_yyyy>/take(N).mov` and `take(N).json`,
/// dated by the day Start was tapped.
public enum TakeFiles {
    public static let movieExtension = "mov"

    /// The date folder name for a take started at `date`, such as `07_11_2026`.
    public static func dayFolderName(for date: Date, timeZone: TimeZone = .current) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.day, .month, .year], from: date)
        return String(format: "%02d_%02d_%04d", parts.day ?? 0, parts.month ?? 0, parts.year ?? 0)
    }

    public static func dayFolder(in documents: URL, for date: Date, timeZone: TimeZone = .current) -> URL {
        documents.appendingPathComponent(dayFolderName(for: date, timeZone: timeZone), isDirectory: true)
    }

    /// ISO-8601 start time with the local offset, for the sidecar.
    public static func timestamp(_ date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = timeZone
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    /// `take(3)` for 3.
    public static func takeID(_ number: Int) -> String {
        "take(\(number))"
    }

    /// The take number in a name such as `take(3).mov` or `take(3).json`, or nil.
    public static func takeNumber(in name: String) -> Int? {
        let stem = (name as NSString).deletingPathExtension
        guard stem.hasPrefix("take("), stem.hasSuffix(")") else {
            return nil
        }
        let digits = stem.dropFirst("take(".count).dropLast()
        guard !digits.isEmpty, digits.allSatisfy(\.isASCIIDigit), let number = Int(digits), number > 0 else {
            return nil
        }
        return number
    }

    /// One past the highest take number among `existing` file names. 1 when the folder
    /// has no takes. A binned take was never saved, so its number goes to the next take.
    public static func nextTakeNumber(existing: [String]) -> Int {
        (existing.compactMap(takeNumber(in:)).max() ?? 0) + 1
    }

    public static func movieName(_ id: String) -> String {
        "\(id).\(movieExtension)"
    }

    public static func sidecarName(_ id: String) -> String {
        "\(id).json"
    }

    /// Writes `<id>.json` into `folder` and returns its URL.
    @discardableResult
    public static func write(_ sidecar: TakeSidecar, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent(sidecarName(sidecar.take.id))
        try sidecar.encoded().write(to: url, options: .atomic)
        return url
    }
}

private extension Character {
    var isASCIIDigit: Bool {
        ("0"..."9").contains(self)
    }
}
