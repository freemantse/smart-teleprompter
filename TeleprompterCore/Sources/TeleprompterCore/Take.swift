import Foundation

public enum MediaTimeError: Error, Equatable, Sendable {
    case invalidSeconds
}

public struct MediaTime: Hashable, Sendable, Comparable {
    public let milliseconds: Int

    public var seconds: Double {
        Double(milliseconds) / 1000
    }

    public static var zero: MediaTime {
        MediaTime(milliseconds: 0)
    }

    public init(seconds: Double) throws {
        guard seconds.isFinite, seconds >= 0 else {
            throw MediaTimeError.invalidSeconds
        }
        let rounded = (seconds * 1000).rounded()
        guard rounded <= Double(Int.max) else {
            throw MediaTimeError.invalidSeconds
        }
        self.milliseconds = Int(rounded)
    }

    init(milliseconds: Int) {
        precondition(milliseconds >= 0)
        self.milliseconds = milliseconds
    }

    public static func < (lhs: MediaTime, rhs: MediaTime) -> Bool {
        lhs.milliseconds < rhs.milliseconds
    }
}

public enum PromptFractionError: Error, Equatable, Sendable {
    case outOfRange
}

public struct PromptFraction: Hashable, Sendable, Comparable {
    public let value: Double

    public init(_ value: Double) throws {
        guard value.isFinite, value >= 0, value <= 1 else {
            throw PromptFractionError.outOfRange
        }
        self.value = value
    }

    init(trusted value: Double) {
        self.value = value
    }

    public static var start: PromptFraction {
        PromptFraction(trusted: 0)
    }

    public static func < (lhs: PromptFraction, rhs: PromptFraction) -> Bool {
        lhs.value < rhs.value
    }
}

public struct ScriptText: Hashable, Sendable {
    public let text: String

    public init(_ raw: String) {
        var text = raw.replacingOccurrences(of: "\r\n", with: "\n")
        text = text.replacingOccurrences(of: "\r", with: "\n")
        text = text.replacingOccurrences(of: "\u{0}", with: "")
        self.text = text
    }
}

public struct TakeID: Hashable, Sendable {
    public let uuid: UUID

    public init(_ uuid: UUID) {
        self.uuid = uuid
    }
}

public struct TakeMark: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case sessionStart
        case pause
        case resume
        case sessionEnd
    }

    public let kind: Kind
    public let tMediaSec: MediaTime

    init(kind: Kind, tMediaSec: MediaTime) {
        self.kind = kind
        self.tMediaSec = tMediaSec
    }
}

public enum TakeFault: Error, Equatable, Sendable {
    case timeWentBackwards(current: MediaTime, reported: MediaTime)
    case mediaMovedWhileHeld(frozen: MediaTime, reported: MediaTime)
    case nudgeWhileHeld
    case resumeWhileRolling(current: MediaTime, reported: MediaTime)
}

public enum TakeLayout {
    public static func mediaRelativePath(_ id: TakeID) -> String {
        "Takes/\(id.uuid.uuidString).mov"
    }

    public static func sidecarRelativePath(_ id: TakeID) -> String {
        "Takes/\(id.uuid.uuidString).json"
    }
}

public enum PromptLayout {
    public static let cueFromTop = 0.25

    public static func offsetY(
        fraction: PromptFraction,
        contentHeight: Double,
        viewportHeight: Double
    ) -> Double {
        let span = max(contentHeight - viewportHeight, 0)
        let unclamped = fraction.value * span - cueFromTop * viewportHeight
        return min(max(unclamped, 0), span)
    }

    public static func fraction(
        afterDragFrom starting: PromptFraction,
        contentOffsetDelta: Double,
        contentHeight: Double,
        viewportHeight: Double
    ) -> PromptFraction {
        let span = max(contentHeight - viewportHeight, 0)
        if contentOffsetDelta == 0 || span == 0 {
            return starting
        }
        let raw = starting.value + contentOffsetDelta / span
        let clamped = min(max(raw, 0), 1)
        return PromptFraction(trusted: clamped)
    }
}

private struct TakeHead: Equatable, Sendable {
    var id: TakeID
    var script: ScriptText
    var pauses: [MediaTime]
    var fraction: PromptFraction
}

private enum TakeClock: Equatable, Sendable {
    case rolling(cursor: MediaTime)
    case held
}

public struct LiveTake: Equatable, Sendable {
    public enum Phase: Equatable, Sendable {
        case rolling
        case held
    }

    private var head: TakeHead
    private var clock: TakeClock

    public var id: TakeID { head.id }
    public var script: ScriptText { head.script }

    public var phase: Phase {
        switch clock {
        case .rolling:
            return .rolling
        case .held:
            return .held
        }
    }

    public var mediaTime: MediaTime {
        switch clock {
        case .rolling(let cursor):
            return cursor
        case .held:
            return head.pauses[head.pauses.count - 1]
        }
    }

    public var promptFraction: PromptFraction { head.fraction }

    public var events: [TakeMark] {
        derivedEvents(pauses: head.pauses, held: phase == .held, end: nil)
    }

    public static func begin(id: TakeID, script: ScriptText) -> LiveTake {
        LiveTake(
            head: TakeHead(id: id, script: script, pauses: [], fraction: .start),
            clock: .rolling(cursor: .zero)
        )
    }

    public func nudge(to fraction: PromptFraction) -> Result<LiveTake, TakeFault> {
        guard case .rolling = clock else {
            return .failure(.nudgeWhileHeld)
        }
        var copy = self
        copy.head.fraction = fraction
        return .success(copy)
    }

    public func pause(at time: MediaTime) -> Result<LiveTake, TakeFault> {
        switch clock {
        case .rolling(let cursor):
            guard time >= cursor else {
                return .failure(.timeWentBackwards(current: cursor, reported: time))
            }
            var copy = self
            copy.head.pauses.append(time)
            copy.clock = .held
            return .success(copy)
        case .held:
            let frozen = mediaTime
            guard time == frozen else {
                return .failure(.mediaMovedWhileHeld(frozen: frozen, reported: time))
            }
            return .success(self)
        }
    }

    public func resume(at time: MediaTime) -> Result<LiveTake, TakeFault> {
        switch clock {
        case .held:
            let frozen = mediaTime
            guard time == frozen else {
                return .failure(.mediaMovedWhileHeld(frozen: frozen, reported: time))
            }
            var copy = self
            copy.clock = .rolling(cursor: time)
            return .success(copy)
        case .rolling(let cursor):
            guard time == cursor else {
                return .failure(.resumeWhileRolling(current: cursor, reported: time))
            }
            return .success(self)
        }
    }

    public func stop(at time: MediaTime) -> Result<SealedTake, TakeFault> {
        switch clock {
        case .rolling(let cursor):
            guard time >= cursor else {
                return .failure(.timeWentBackwards(current: cursor, reported: time))
            }
            return .success(SealedTake(head: head, end: time, fromHeld: false))
        case .held:
            let frozen = mediaTime
            guard time == frozen else {
                return .failure(.mediaMovedWhileHeld(frozen: frozen, reported: time))
            }
            return .success(SealedTake(head: head, end: frozen, fromHeld: true))
        }
    }
}

public struct SealedTake: Equatable, Sendable {
    fileprivate var head: TakeHead
    fileprivate var end: MediaTime
    fileprivate var fromHeld: Bool

    public var id: TakeID { head.id }
    public var script: ScriptText { head.script }
    public var mediaTime: MediaTime { end }

    public var events: [TakeMark] {
        derivedEvents(pauses: head.pauses, held: fromHeld, end: end)
    }

    public func sidecarData() -> Data {
        sidecarJSON(id: id, script: script, events: events)
    }
}

private func derivedEvents(
    pauses: [MediaTime],
    held: Bool,
    end: MediaTime?
) -> [TakeMark] {
    var marks = [TakeMark(kind: .sessionStart, tMediaSec: .zero)]
    for (index, pause) in pauses.enumerated() {
        marks.append(TakeMark(kind: .pause, tMediaSec: pause))
        let isLast = index == pauses.count - 1
        if held && isLast {
            continue
        }
        marks.append(TakeMark(kind: .resume, tMediaSec: pause))
    }
    if let end {
        marks.append(TakeMark(kind: .sessionEnd, tMediaSec: end))
    }
    return marks
}

private func kindName(_ kind: TakeMark.Kind) -> String {
    switch kind {
    case .sessionStart:
        return "session_start"
    case .pause:
        return "pause"
    case .resume:
        return "resume"
    case .sessionEnd:
        return "session_end"
    }
}

private func mediaNumber(_ time: MediaTime) -> String {
    let whole = time.milliseconds / 1000
    let fraction = time.milliseconds % 1000
    return "\(whole).\(String(format: "%03d", fraction))"
}

private func jsonString(_ text: String) -> String {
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

private func sidecarJSON(id: TakeID, script: ScriptText, events: [TakeMark]) -> Data {
    let rows = events.map { mark in
        "{\"kind\":\(jsonString(kindName(mark.kind))),\"tMediaSec\":\(mediaNumber(mark.tMediaSec))}"
    }
    let body = """
    {"takeId":\(jsonString(id.uuid.uuidString)),"mediaPath":\(jsonString(TakeLayout.mediaRelativePath(id))),"script":\(jsonString(script.text)),"events":[\(rows.joined(separator: ","))]}
    """
    return Data(body.utf8)
}
