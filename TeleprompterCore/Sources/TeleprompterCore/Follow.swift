import Foundation

/// Word keys for matching speech to the script.
public enum Words {
    private static let numbers: [String: String] = [
        "0": "zero", "1": "one", "2": "two", "3": "three", "4": "four", "5": "five",
        "6": "six", "7": "seven", "8": "eight", "9": "nine", "10": "ten",
        "11": "eleven", "12": "twelve", "13": "thirteen", "14": "fourteen", "15": "fifteen",
        "16": "sixteen", "17": "seventeen", "18": "eighteen", "19": "nineteen", "20": "twenty",
    ]

    /// One token of text: a whitespace-separated word, or a single CJK character.
    /// Punctuation stays attached to the token it touches.
    public struct Token: Equatable, Sendable {
        public var text: String
        /// Whether a space follows when this token is joined to the next one.
        /// False between CJK characters, which are written without spaces.
        public var spaceAfter: Bool

        public init(_ text: String, spaceAfter: Bool) {
            self.text = text
            self.spaceAfter = spaceAfter
        }
    }

    /// Splits text into tokens. Latin words split on whitespace as before; each Han
    /// character, kana, or Hangul syllable is its own token, because those scripts
    /// are written without spaces. `今日講下 iPhone` becomes `今 日 講 下 iPhone`.
    public static func tokens(_ text: some StringProtocol) -> [Token] {
        var tokens: [Token] = []
        var buffer = ""
        var spaced = true
        var straightDoubleQuotes = 0

        func flush(spaceAfter: Bool) {
            if !buffer.isEmpty {
                tokens.append(Token(buffer, spaceAfter: spaceAfter))
                buffer = ""
            }
        }

        for character in text {
            if character.isWhitespace {
                flush(spaceAfter: true)
                if let last = tokens.indices.last {
                    tokens[last].spaceAfter = true
                }
                spaced = true
                continue
            }
            // Straight quotes look the same open and closed: " alternates, and ' opens only
            // after a space or at the start, so 他說"你好"。 keeps 。 on 好.
            let opens: Bool
            switch character {
            case "\"":
                straightDoubleQuotes += 1
                opens = straightDoubleQuotes % 2 == 1
            case "'":
                opens = spaced
            default:
                opens = openers.contains(character)
            }
            if isCJK(character) {
                // Opening punctuation such as 「 belongs to the character after it.
                var prefix = ""
                if !buffer.isEmpty, !hasLetters(buffer) {
                    prefix = buffer
                    buffer = ""
                } else {
                    flush(spaceAfter: false)
                }
                tokens.append(Token(prefix + String(character), spaceAfter: false))
                spaced = false
                continue
            }
            if buffer.isEmpty, !spaced, !tokens.isEmpty, !hasLetters(character), !opens {
                // Closing punctuation right after a token, such as 。 after a Chinese character.
                tokens[tokens.count - 1].text.append(character)
                continue
            }
            buffer.append(character)
            spaced = false
        }
        flush(spaceAfter: true)
        return tokens
    }

    /// Joins pieces of text the way they are written: a space between Latin words,
    /// none next to a CJK character. This is for recognizer output, which has no source
    /// whitespace to go by; script text uses each word's `spaceAfter` (`Script.lineWords`).
    public static func join(_ pieces: [String]) -> String {
        var out = ""
        for piece in pieces where !piece.isEmpty {
            if let last = out.last, let first = piece.first, !isCJK(last), !isCJK(first) {
                out.append(" ")
            }
            out += piece
        }
        return out
    }

    /// True for Han characters, kana, and Hangul syllables.
    public static func isCJK(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else {
            return false
        }
        switch scalar.value {
        case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x2EBEF, 0x30000...0x3134F,
             0x3040...0x30FF, 0x31F0...0x31FF, 0xAC00...0xD7AF:
            return true
        default:
            return false
        }
    }

    /// True when most of the script's tokens are CJK characters.
    public static func isMostlyCJK(_ texts: [String]) -> Bool {
        guard !texts.isEmpty else {
            return false
        }
        let cjk = texts.filter { $0.contains(where: isCJK) }.count
        return cjk * 2 > texts.count
    }

    private static let openers: Set<Character> = ["「", "『", "（", "《", "〈", "【", "〔", "“", "‘", "(", "["]

    /// Traditional-to-simplified results by token. ICU transforms are slow, and scripts and
    /// transcripts reuse a small set of characters, so almost every lookup hits.
    private static let hansLock = NSLock()
    nonisolated(unsafe) private static var hansCache: [String: String] = [:]

    private static func simplified(_ text: String) -> String {
        hansLock.lock()
        let cached = hansCache[text]
        hansLock.unlock()
        if let cached {
            return cached
        }
        let result = text.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? text
        hansLock.lock()
        if hansCache.count >= 20_000 {
            hansCache.removeAll(keepingCapacity: true)
        }
        hansCache[text] = result
        hansLock.unlock()
        return result
    }

    private static func hasLetters(_ text: some StringProtocol) -> Bool {
        text.unicodeScalars.contains(where: CharacterSet.alphanumerics.contains)
    }

    private static func hasLetters(_ character: Character) -> Bool {
        character.unicodeScalars.contains(where: CharacterSet.alphanumerics.contains)
    }

    /// Lowercase letters and digits only, accents folded, small numbers spelled out,
    /// traditional Chinese folded to simplified so either script matches the other.
    /// "Don't" becomes "dont", "Café," becomes "cafe", "7" becomes "seven", "說" becomes "说".
    public static func key(_ token: some StringProtocol) -> String {
        var folded = String(token).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        if folded.contains(where: isCJK) {
            folded = simplified(folded)
        }
        var key = String(String.UnicodeScalarView(folded.unicodeScalars.filter(CharacterSet.alphanumerics.contains)))
            .lowercased()
        if let spelled = numbers[key] {
            key = spelled
        }
        return key
    }

    /// Keys for every token in `text`. Tokens with no letters or digits are dropped.
    public static func keys(_ text: String) -> [String] {
        tokens(text).map { key($0.text) }.filter { !$0.isEmpty }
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
    /// How far ahead, in words, a nearby forward match may land on weak evidence.
    /// Past it, only a jump ahead of at most `jumpAheadLines` lines counts.
    public var lookahead = 20
    /// How many lines past the current one a jump ahead may land.
    public var jumpAheadLines = 2
    /// How many lines before the current one a jump back may land. Further back needs a tap.
    public var jumpBackLines = 2

    /// Heard words compared at once. More for CJK, where a token is one character.
    public let tailCount: Int
    /// Words just behind the cursor that count as "still here", not a jump back.
    public let slack: Int
    /// Matched words needed before the prompt jumps back to an earlier line.
    public let jumpBackNeed: Int
    /// Matched words needed before the prompt jumps past `lookahead`. One more than a jump
    /// back, because a wrong jump ahead hides lines not read yet.
    public let jumpAheadNeed: Int

    private let keys: [String]
    private var heard: [String] = []
    private var baseline = 0
    private var lastSpeech: Double?

    public init(script: Script, cursor: Int = 0) {
        self.script = script
        keys = script.words.map { Words.key($0.text) }
        self.cursor = script.clamp(cursor)
        if script.isMostlyCJK {
            (tailCount, slack, jumpBackNeed, jumpAheadNeed) = (10, 5, 5, 6)
        } else {
            (tailCount, slack, jumpBackNeed, jumpAheadNeed) = (6, 3, 3, 4)
        }
    }

    /// Takes the latest transcript of the current utterance. Returns a move when the prompt changes.
    public mutating func hear(_ transcript: String, at now: Double) -> FollowMove? {
        hear(keys: Words.keys(transcript), transcript: transcript, at: now)
    }

    /// Takes the utterance's word keys so far, already keyed. For replaying finished words,
    /// where keying the whole utterance again for every word would cost n² work.
    /// Leaves `spoken` as it was.
    mutating func hear(keys: [String], at now: Double) -> FollowMove? {
        hear(keys: keys, transcript: nil, at: now)
    }

    private mutating func hear(keys words: [String], transcript: String?, at now: Double) -> FollowMove? {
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
        if let transcript {
            spoken = Words.join(Words.tokens(transcript).suffix(tailCount + 2).map(\.text))
        }

        guard let end = locate(Array(fresh.suffix(tailCount))) else {
            return nil
        }
        let from = cursor
        let to = end + 1
        if end >= cursor {
            cursor = to
            return .advance(from: from, to: to)
        }
        if end < cursor - slack {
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
    /// distance. When nothing nearby qualifies, the best earlier match up to `jumpBackLines`
    /// lines back jumps back, and only
    /// when there is none either does a strong match up to `jumpAheadLines` lines ahead win.
    private func locate(_ tail: [String]) -> Int? {
        guard let last = tail.last else {
            return nil
        }
        var near: (distance: Int, end: Int)?
        var back: (score: Int, end: Int)?
        var ahead: Int?
        let lastAheadLine = script.line(at: cursor) + jumpAheadLines
        let firstBackLine = script.line(at: cursor) - jumpBackLines
        for end in keys.indices where Words.similar(keys[end], last) {
            let gap = end - cursor
            if gap >= 0 {
                guard gap < lookahead else {
                    // Matches come in script order, so the first one that qualifies is the nearest.
                    if ahead == nil, script.words[end].line <= lastAheadLine,
                       align(tail, from: cursor, endingAt: end) >= jumpAheadNeed {
                        ahead = end
                    }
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
            } else if gap >= -slack {
                if near == nil || -gap < near!.distance {
                    near = (-gap, end)
                }
            } else if script.words[end].line >= firstBackLine {
                let score = align(tail, from: 0, endingAt: end)
                guard score >= jumpBackNeed else {
                    continue
                }
                if back == nil || score >= back!.score {
                    back = (score, end)
                }
            }
        }
        return near?.end ?? back?.end ?? ahead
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
