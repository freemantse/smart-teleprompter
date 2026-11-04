import Foundation

/// One word of the script as the overlay shows it.
public struct ScriptWord: Equatable, Sendable {
    /// The word as typed, punctuation included.
    public let text: String
    /// Index of the overlay line that holds this word.
    public let line: Int

    public init(text: String, line: Int) {
        self.text = text
        self.line = line
    }
}

/// One overlay line: a sentence, or a paragraph with no sentence end.
public struct ScriptLine: Equatable, Sendable {
    /// Word indices `start..<end` into `Script.words`.
    public let start: Int
    public let end: Int

    public init(start: Int, end: Int) {
        self.start = start
        self.end = end
    }
}

/// The script split into words and overlay lines.
///
/// A cursor is the number of words already read: `0...words.count`.
/// The word at the cursor is the next one to read.
public struct Script: Equatable, Sendable {
    public static let placeholder = """
    Welcome to Smart Teleprompter. This line sits right under the camera, so your eyes stay close to the lens.

    Tap Start to roll. Tap Pause to freeze the prompt and the video together. Tap Resume to continue both.

    Tap Stop to save the take. Tap Script to write your own words.
    """

    public let text: String
    public let words: [ScriptWord]
    public let lines: [ScriptLine]

    public init(_ text: String) {
        self.text = text
        var words: [ScriptWord] = []
        var lines: [ScriptLine] = []
        var lineStart = 0

        func closeLine() {
            if words.count > lineStart {
                lines.append(ScriptLine(start: lineStart, end: words.count))
                lineStart = words.count
            }
        }

        for paragraph in text.split(whereSeparator: \.isNewline) {
            for token in paragraph.split(whereSeparator: \.isWhitespace) {
                words.append(ScriptWord(text: String(token), line: lines.count))
                if Self.endsSentence(token) {
                    closeLine()
                }
            }
            closeLine()
        }
        self.words = words
        self.lines = lines
    }

    public var isEmpty: Bool {
        words.isEmpty
    }

    /// Start stays blocked until the script has at least one word.
    public var canStart: Bool {
        !isEmpty
    }

    /// Clamps any cursor into `0...words.count`.
    public func clamp(_ cursor: Int) -> Int {
        min(max(cursor, 0), words.count)
    }

    /// The line that holds the next word to read. Past the end, the last line.
    public func line(at cursor: Int) -> Int {
        guard !words.isEmpty else {
            return 0
        }
        return words[min(clamp(cursor), words.count - 1)].line
    }

    public func lineText(_ index: Int) -> String {
        guard lines.indices.contains(index) else {
            return ""
        }
        let line = lines[index]
        return words[line.start..<line.end].map(\.text).joined(separator: " ")
    }

    private static func endsSentence(_ token: Substring) -> Bool {
        let trimmed = token.reversed().drop(while: { "\"'”’)]".contains($0) })
        guard let last = trimmed.first else {
            return false
        }
        return ".!?…".contains(last)
    }
}

/// Fixed-pace scrolling for when voice follow is not available.
/// Moves the cursor only while it is fed running time, so Pause freezes it.
public struct PaceScroller: Equatable, Sendable {
    public var wordsPerMinute: Double
    private var carry = 0.0

    public init(wordsPerMinute: Double = 140) {
        self.wordsPerMinute = wordsPerMinute
    }

    /// Returns the cursor after `seconds` of running time.
    public mutating func advance(_ cursor: Int, by seconds: Double, in script: Script) -> Int {
        guard seconds.isFinite, seconds > 0, wordsPerMinute > 0 else {
            return script.clamp(cursor)
        }
        carry += seconds * wordsPerMinute / 60
        let whole = Int(carry)
        carry -= Double(whole)
        return script.clamp(cursor + whole)
    }

    public mutating func reset() {
        carry = 0
    }
}
