import Foundation

/// Word keys for matching speech to the script.
public enum Words {
    private static let numbers: [String: String] = [
        "0": "zero", "1": "one", "2": "two", "3": "three", "4": "four", "5": "five",
        "6": "six", "7": "seven", "8": "eight", "9": "nine", "10": "ten",
        "11": "eleven", "12": "twelve", "13": "thirteen", "14": "fourteen", "15": "fifteen",
        "16": "sixteen", "17": "seventeen", "18": "eighteen", "19": "nineteen", "20": "twenty",
    ]

    /// Lowercase letters and digits only, accents folded, small numbers spelled out.
    /// "Don't" becomes "dont", "Café," becomes "cafe", "7" becomes "seven".
    public static func key(_ token: some StringProtocol) -> String {
        let folded = String(token).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        var key = String(String.UnicodeScalarView(folded.unicodeScalars.filter(CharacterSet.alphanumerics.contains)))
            .lowercased()
        if let spelled = numbers[key] {
            key = spelled
        }
        return key
    }

    /// Keys for every word in `text`. Tokens with no letters or digits are dropped.
    public static func keys(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map(key).filter { !$0.isEmpty }
    }

    /// True when two keys are the same word give or take a small slip:
    /// a partial word of four or more letters, or one edit in six or more letters (two in eight or more).
    public static func similar(_ a: String, _ b: String) -> Bool {
        if a.isEmpty || b.isEmpty {
            return false
        }
        if a == b {
            return true
        }
        let (short, long) = a.count <= b.count ? (a, b) : (b, a)
        if short.count >= 4, long.hasPrefix(short) {
            return true
        }
        let allowed = long.count >= 8 ? 2 : (long.count >= 6 ? 1 : 0)
        guard allowed > 0, long.count - short.count <= allowed else {
            return false
        }
        return distance(Array(a), Array(b), limit: allowed) <= allowed
    }

    private static func distance(_ a: [Character], _ b: [Character], limit: Int) -> Int {
        var previous = Array(0...b.count)
        for i in 1...a.count {
            var current = [i] + Array(repeating: 0, count: b.count)
            var best = current[0]
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
                best = min(best, current[j])
            }
            if best > limit {
                return best
            }
            previous = current
        }
        return previous[b.count]
    }
}

/// One change the follower made to the prompt.
public enum FollowMove: Equatable, Sendable {
    /// The reader moved forward. Cursors are word counts.
    case advance(from: Int, to: Int)
    /// Speech stopped, so the prompt holds at this cursor.
    case hold(at: Int)
    /// The reader went back to an earlier line.
    case jumpBack(from: Int, to: Int)
}

/// Moves the prompt cursor from on-device speech.
///
/// Feed it each partial transcript of the current utterance with `hear`, and
/// call `tick` on a timer so it can hold when speech stops. It matches the
/// last few heard words against the script, allowing small wording slips,
/// skipped words, and partial words.
public struct ScriptFollower: Sendable {
    public let script: Script
    public private(set) var cursor: Int
    public private(set) var holding = false
    /// The last few words heard, as recognized, for the sidecar.
    public private(set) var spoken = ""

    /// Seconds without new words before the prompt holds.
    public var holdAfterSec = 1.5
    /// How far ahead, in words, a forward match may land.
    public var lookahead = 20

    /// Heard words compared at once.
    static let tailCount = 6
    /// Words just behind the cursor that count as "still here", not a jump back.
    static let slack = 3
    /// Matched words needed before the prompt jumps back to an earlier line.
    static let jumpBackNeed = 3

    private let keys: [String]
    private var heard: [String] = []
    private var baseline = 0
    private var lastSpeech: Double?

    public init(script: Script, cursor: Int = 0) {
        self.script = script
        keys = script.words.map { Words.key($0.text) }
        self.cursor = script.clamp(cursor)
    }

    /// Takes the latest transcript of the current utterance. Returns a move when the prompt changes.
    public mutating func hear(_ transcript: String, at now: Double) -> FollowMove? {
        let words = Words.keys(transcript)
        guard words != heard else {
            return nil
        }
        let grew = words.count > heard.count || words.last != heard.last
        heard = words
        if baseline > words.count {
            baseline = words.count
        }
        let fresh = words.dropFirst(baseline)
        guard grew, !fresh.isEmpty else {
            return nil
        }
        lastSpeech = now
        holding = false
        spoken = transcript.split(whereSeparator: \.isWhitespace).suffix(Self.tailCount + 2).joined(separator: " ")

        guard let end = locate(Array(fresh.suffix(Self.tailCount))) else {
            return nil
        }
        let from = cursor
        let to = end + 1
        if end >= cursor {
            cursor = to
            return .advance(from: from, to: to)
        }
        if end < cursor - Self.slack {
            cursor = to
            return .jumpBack(from: from, to: to)
        }
        return nil
    }

    /// Call often. Returns `.hold` once when speech has stopped for `holdAfterSec`.
    public mutating func tick(at now: Double) -> FollowMove? {
        guard !holding, let lastSpeech, now - lastSpeech >= holdAfterSec else {
            return nil
        }
        holding = true
        return .hold(at: cursor)
    }

    /// A new recognition task started, so the next transcript starts from nothing.
    public mutating func newUtterance() {
        heard = []
        baseline = 0
    }

    /// The take resumed. Waits for speech before it can hold again.
    public mutating func resume() {
        newUtterance()
        lastSpeech = nil
        holding = false
    }

    /// A manual tap. Words already heard no longer pull the prompt.
    public mutating func jump(to target: Int) -> FollowMove? {
        let to = script.clamp(target)
        baseline = heard.count
        let from = cursor
        guard to != from else {
            return nil
        }
        cursor = to
        return to < from ? .jumpBack(from: from, to: to) : .advance(from: from, to: to)
    }

    /// Finds the script word that the last heard word most likely is, or nil to stay put.
    ///
    /// The nearest qualifying match at or around the cursor wins; the bar rises with
    /// distance. Only when nothing nearby qualifies does the best earlier match jump back.
    private func locate(_ tail: [String]) -> Int? {
        guard let last = tail.last else {
            return nil
        }
        var near: (distance: Int, end: Int)?
        var back: (score: Int, end: Int)?
        for end in keys.indices where Words.similar(keys[end], last) {
            let gap = end - cursor
            if gap >= 0 {
                guard gap < lookahead else {
                    continue
                }
                let need = gap <= 1 ? 1 : (gap <= 4 ? 2 : 3)
                // A forward move only counts words at or past the cursor as evidence.
                guard align(tail, from: cursor, endingAt: end) >= need else {
                    continue
                }
                if near == nil || gap < near!.distance {
                    near = (gap, end)
                }
            } else if gap >= -Self.slack {
                if near == nil || -gap < near!.distance {
                    near = (-gap, end)
                }
            } else {
                let score = align(tail, from: 0, endingAt: end)
                guard score >= Self.jumpBackNeed else {
                    continue
                }
                if back == nil || score >= back!.score {
                    back = (score, end)
                }
            }
        }
        return near?.end ?? back?.end
    }

    /// How many tail words line up, in order, with the script ending at `end`.
    private func align(_ tail: [String], from lowest: Int, endingAt end: Int) -> Int {
        let start = max(lowest, end - (tail.count + 3))
        let script = Array(keys[start...end])
        let heard = tail
        var table = Array(repeating: Array(repeating: 0, count: script.count + 1), count: heard.count + 1)
        for i in 1...heard.count {
            for j in 1...script.count {
                table[i][j] = Words.similar(heard[i - 1], script[j - 1])
                    ? table[i - 1][j - 1] + 1
                    : max(table[i - 1][j], table[i][j - 1])
            }
        }
        return table[heard.count][script.count]
    }
}
