import Foundation

/// One word as the on-device recognizer heard it, placed on the movie timeline.
///
/// `start` and `end` are seconds in the saved movie. `scriptIndex` is the script word it
/// matched, or nil when it was not in the script, for example an ad-lib or a stumble.
public struct SpokenWord: Codable, Equatable, Sendable {
    public let text: String
    public let start: Double
    public let end: Double
    /// Recognizer confidence, 0...1.
    public let conf: Double
    /// The recognition utterance it came from. A new one starts after silence and after Resume.
    public let utterance: Int
    public var scriptIndex: Int?

    public init(text: String, start: Double, end: Double, conf: Double, utterance: Int, scriptIndex: Int? = nil) {
        self.text = text
        self.start = Millis.round(start)
        self.end = Millis.round(max(start, end))
        self.conf = (conf * 100).rounded() / 100
        self.utterance = utterance
        self.scriptIndex = scriptIndex
    }

    private enum CodingKeys: String, CodingKey {
        case text, start, end, conf, utterance, scriptIndex
    }

    /// Writes `scriptIndex` as `null` when the word was off script, so the key is always there.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(text, forKey: .text)
        try c.encode(start, forKey: .start)
        try c.encode(end, forKey: .end)
        try c.encode(conf, forKey: .conf)
        try c.encode(utterance, forKey: .utterance)
        try c.encode(scriptIndex, forKey: .scriptIndex)
    }
}

enum Millis {
    static func round(_ seconds: Double) -> Double {
        seconds.isFinite ? (seconds * 1000).rounded() / 1000 : 0
    }
}

/// The short, editor-facing view of a take: what to keep, what to cut, where the silences are.
/// Everything here is derived from `words` and `events`, and is a suggestion.
public struct TakeSummary: Codable, Equatable, Sendable {
    public struct Attempt: Codable, Equatable, Sendable {
        public let start: Double
        public let end: Double
        /// True when the attempt reached the line's last word.
        public let complete: Bool
        /// "keep" for the last complete attempt of a line, "cut" for the others.
        public let suggest: String
        /// "speech" when timed from recognized words, "prompt" when only prompt moves were available.
        public let source: String
    }

    public struct Line: Codable, Equatable, Sendable {
        public let line: Int
        public let text: String
        public let attempts: [Attempt]
    }

    public struct Span: Codable, Equatable, Sendable {
        public let start: Double
        public let end: Double
    }

    public struct OffScript: Codable, Equatable, Sendable {
        public let start: Double
        public let end: Double
        public let text: String
    }

    public let lines: [Line]
    /// Silences longer than `gapSec` between spoken words, and before the first and after the last.
    public let gaps: [Span]
    /// Runs of speech that matched no script word.
    public let offScript: [OffScript]
    /// Movie times where a Pause and Resume joined two stretches, so the picture jumps.
    public let joins: [Double]

    public static let gapSec = 0.8

    public init(lines: [Line], gaps: [Span], offScript: [OffScript], joins: [Double]) {
        self.lines = lines
        self.gaps = gaps
        self.offScript = offScript
        self.joins = joins
    }

    // MARK: - Alignment

    /// Which script word each spoken word is, or nil when it is off script.
    ///
    /// Replays the words, one utterance at a time, through the same follower the prompt uses,
    /// so a re-read maps to the earlier words and an ad-lib maps to nothing. Taps on a line in
    /// `events` move the replay's cursor at the same movie time they moved the prompt.
    public static func align(
        script: Script,
        words: [SpokenWord],
        events: [TakeEvent] = [],
        from cursor: Int = 0
    ) -> [Int?] {
        guard !script.isEmpty else {
            return words.map { _ in nil }
        }
        let keys = script.words.map { Words.key($0.text) }
        let taps = events.filter {
            $0.source == .tap && ($0.kind == .advance || $0.kind == .jumpBack) && $0.position != nil
        }
        var nextTap = taps.startIndex
        var follower = ScriptFollower(script: script, cursor: cursor)
        var result: [Int?] = []
        var utterance: Int?
        // The utterance's keys so far, grown one word at a time, the same keys the live
        // follower gets from keying the whole transcript.
        var heard: [String] = []
        for word in words {
            while nextTap < taps.endIndex, taps[nextTap].tMediaSec <= word.start {
                _ = follower.jump(to: taps[nextTap].position ?? follower.cursor)
                nextTap += 1
            }
            if word.utterance != utterance {
                utterance = word.utterance
                heard = []
                follower.newUtterance()
            }
            let wordKeys = Words.keys(word.text)
            heard.append(contentsOf: wordKeys)
            let size = max(wordKeys.count, 1)
            let before = follower.cursor
            switch follower.hear(keys: heard, at: word.start) {
            case let .advance(_, to)?, let .jumpBack(_, to)?:
                result.append(max(0, to - size))
            default:
                result.append(nearby(word.text, cursor: before, keys: keys, slack: follower.slack + size))
            }
        }
        return result
    }

    /// A word that did not move the cursor but is one of the words just behind or at it.
    private static func nearby(_ text: String, cursor: Int, keys: [String], slack: Int) -> Int? {
        let heard = Words.keys(text)
        guard let first = heard.first, !keys.isEmpty else {
            return nil
        }
        let low = max(0, cursor - slack)
        let high = min(keys.count - 1, cursor)
        guard low <= high else {
            return nil
        }
        for index in (low...high).reversed() where Words.similar(keys[index], first) {
            return index
        }
        return nil
    }

    // MARK: - Summary

    /// Builds the summary from aligned words. Without words, line attempts come from prompt events.
    public static func make(script: Script, words: [SpokenWord], events: [TakeEvent], durationSec: Double) -> TakeSummary {
        let attempts = words.contains(where: { $0.scriptIndex != nil })
            ? speechAttempts(script: script, words: words)
            : promptAttempts(script: script, events: events)
        let lines = script.lines.indices.map { index in
            Line(line: index, text: script.lineText(index), attempts: suggest(attempts[index] ?? []))
        }
        return TakeSummary(
            lines: lines,
            gaps: gaps(words, durationSec: durationSec),
            offScript: offScript(words),
            joins: events.filter { $0.kind == .resume }.map(\.tMediaSec)
        )
    }

    private struct Draft {
        var start: Double
        var end: Double
        var last: Int
        var complete: Bool
        var source: String
    }

    private static func speechAttempts(script: Script, words: [SpokenWord]) -> [Int: [Draft]] {
        var out: [Int: [Draft]] = [:]
        var open: (line: Int, draft: Draft)?
        func close() {
            if let open {
                out[open.line, default: []].append(open.draft)
            }
            open = nil
        }
        for word in words {
            guard let index = word.scriptIndex, script.words.indices.contains(index) else {
                continue
            }
            let line = script.words[index].line
            let span = script.lines[line]
            // A recognized word can cover several script words, such as 收看 for 收 and 看.
            let covered = min(index + max(Words.keys(word.text).count, 1) - 1, span.end - 1)
            let reaches = covered >= span.end - 1 - (span.end - span.start >= 6 ? 1 : 0)
            // Same line and not going back counts as the same attempt. Going back two or more
            // words, or starting over at the line's first word, is a new attempt (a retake).
            let restarted = index < (open?.draft.last ?? 0) && (index == span.start || index + 1 < open!.draft.last)
            if var current = open?.draft, open?.line == line, !restarted {
                current.end = word.end
                current.last = max(current.last, covered)
                current.complete = current.complete || reaches
                open?.draft = current
            } else {
                close()
                open = (line, Draft(start: word.start, end: word.end, last: covered, complete: reaches, source: "speech"))
            }
        }
        close()
        return out
    }

    /// Line attempts from where the prompt was. Used when the recognizer gave no words.
    private static func promptAttempts(script: Script, events: [TakeEvent]) -> [Int: [Draft]] {
        var out: [Int: [Draft]] = [:]
        var open: (line: Int, draft: Draft)?
        for event in events {
            guard let line = event.line, script.lines.indices.contains(line) else {
                continue
            }
            let t = event.tMediaSec
            if var current = open, current.line == line, event.kind != .jumpBack {
                current.draft.end = t
                current.draft.last = max(current.draft.last, event.position ?? 0)
                open = current
                continue
            }
            if var current = open {
                current.draft.end = t
                // Moving forward to a later line means this one was read to its end. On the last
                // line the cursor reaches the end without changing line, so check it too.
                current.draft.complete = (event.kind != .jumpBack && line > current.line)
                    || current.draft.last >= script.lines[current.line].end
                out[current.line, default: []].append(current.draft)
            }
            open = (line, Draft(start: t, end: t, last: event.position ?? 0, complete: false, source: "prompt"))
        }
        if var current = open {
            let span = script.lines[current.line]
            current.draft.complete = current.draft.last >= span.end
            out[current.line, default: []].append(current.draft)
        }
        return out
    }

    private static func suggest(_ drafts: [Draft]) -> [Attempt] {
        let keep = drafts.lastIndex(where: \.complete) ?? (drafts.isEmpty ? nil : drafts.count - 1)
        return drafts.enumerated().map { index, draft in
            Attempt(
                start: Millis.round(draft.start),
                end: Millis.round(draft.end),
                complete: draft.complete,
                suggest: index == keep ? "keep" : "cut",
                source: draft.source
            )
        }
    }

    private static func gaps(_ words: [SpokenWord], durationSec: Double) -> [Span] {
        guard let first = words.first else {
            return []
        }
        var spans: [Span] = []
        if first.start >= gapSec {
            spans.append(Span(start: 0, end: first.start))
        }
        var lastEnd = first.end
        for word in words.dropFirst() {
            if word.start - lastEnd >= gapSec {
                spans.append(Span(start: lastEnd, end: word.start))
            }
            lastEnd = max(lastEnd, word.end)
        }
        if durationSec - lastEnd >= gapSec {
            spans.append(Span(start: lastEnd, end: Millis.round(durationSec)))
        }
        return spans
    }

    private static func offScript(_ words: [SpokenWord]) -> [OffScript] {
        var out: [OffScript] = []
        var run: [SpokenWord] = []
        func close() {
            if let first = run.first, let last = run.last {
                out.append(OffScript(start: first.start, end: last.end, text: Words.join(run.map(\.text))))
            }
            run = []
        }
        for word in words {
            if word.scriptIndex == nil {
                if let previous = run.last, previous.utterance != word.utterance {
                    close()
                }
                run.append(word)
            } else {
                close()
            }
        }
        close()
        return out
    }
}
