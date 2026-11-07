import Foundation

/// One word of the script as the overlay shows it.
public struct ScriptWord: Equatable, Sendable {
    /// The word as typed, punctuation included.
    public let text: String
    /// Index of the overlay line that holds this word.
    public let line: Int
    /// Whether a space follows this word on screen. False between CJK characters.
    public let spaceAfter: Bool

    public init(text: String, line: Int, spaceAfter: Bool = true) {
        self.text = text
        self.line = line
        self.spaceAfter = spaceAfter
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

    While you read, the prompt follows your voice. If you skip a line or stop to think, it waits for you instead of running ahead. When you pick the thread up again, it finds your place and carries on.

    Try reading this out loud at your normal pace. Speak clearly, look toward the lens, and let the words move with you. If you stumble, simply say the line again and the prompt will catch up.

    A good take is not a perfect take. It is one that sounds like you, so relax your shoulders, take a breath, and enjoy the moment. When you are ready, tap Stop and review what you recorded.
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
            for token in Words.tokens(paragraph) {
                words.append(ScriptWord(text: token.text, line: lines.count, spaceAfter: token.spaceAfter))
                if Self.endsSentence(token.text) {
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

    /// True for a mostly Chinese, Japanese, or Korean script, where each word is one character.
    public var isMostlyCJK: Bool {
        Words.isMostlyCJK(words.map(\.text))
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

    /// The words of one line as shown on screen: each word's index and its text, with a
    /// trailing space when one follows it on the line. Empty for an index out of range.
    public func lineWords(_ index: Int) -> [(index: Int, text: String)] {
        guard lines.indices.contains(index) else {
            return []
        }
        let line = lines[index]
        return (line.start..<line.end).map { i in
            (i, words[i].text + (i + 1 < line.end && words[i].spaceAfter ? " " : ""))
        }
    }

    public func lineText(_ index: Int) -> String {
        lineWords(index).map(\.text).joined()
    }

    private static func endsSentence(_ token: String) -> Bool {
        let trimmed = token.reversed().drop(while: { "\"'”’)]」』）》〉】".contains($0) })
        guard let last = trimmed.first else {
            return false
        }
        return ".!?…。！？；".contains(last)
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
