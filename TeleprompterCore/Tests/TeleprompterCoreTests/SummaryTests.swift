import XCTest
@testable import TeleprompterCore

final class SummaryTests: XCTestCase {
    private let script = Script("Good morning everyone. Welcome to the show.")

    /// Words spoken back to back from `start`, each `step` long, in one utterance.
    private func say(_ text: String, from start: Double, step: Double = 0.3, utterance: Int) -> [SpokenWord] {
        text.split(separator: " ").enumerated().map { i, word in
            let t = start + Double(i) * step
            return SpokenWord(text: String(word), start: t, end: t + step - 0.05, conf: 0.9, utterance: utterance)
        }
    }

    private func started(_ log: inout TakeLog) {
        log.record(.start, mediaSec: 0, position: 0, line: 0)
    }

    func testHearIgnoresWordsBeforeStartAndKeepsTimeOrder() {
        var log = TakeLog()
        log.hear(say("early", from: 0, utterance: 1))
        XCTAssertTrue(log.words.isEmpty)
        started(&log)
        log.hear(say("to the", from: 2, utterance: 2))
        log.hear([SpokenWord(text: "Welcome", start: 1.23456, end: 1.5, conf: 0.912, utterance: 1)])
        XCTAssertEqual(log.words.map(\.text), ["Welcome", "to", "the"])
        XCTAssertEqual(log.words[0].start, 1.235)
        XCTAssertEqual(log.words[0].conf, 0.91)
        log.record(.stop, mediaSec: 3)
        log.hear(say("show", from: 2.9, utterance: 2))
        XCTAssertEqual(log.words.last?.text, "show", "the last words arrive just after Stop")
    }

    func testHearClampsAWordThatStraddlesTheStartAndDropsOneBeforeIt() {
        var log = TakeLog()
        started(&log)
        log.hear([
            SpokenWord(text: "um", start: -0.6, end: -0.1, conf: 0.9, utterance: 1),
            SpokenWord(text: "Good", start: -0.2, end: 0.3, conf: 0.9, utterance: 1),
            SpokenWord(text: "morning", start: 0.3, end: 0.7, conf: 0.9, utterance: 1),
        ])
        XCTAssertEqual(log.words.map(\.text), ["Good", "morning"])
        XCTAssertEqual(log.words.map(\.start), [0, 0.3])
        XCTAssertEqual(log.words[0].end, 0.3)
    }

    func testHearKeepsAZeroLengthWordAtTheStart() {
        var log = TakeLog()
        started(&log)
        log.hear([
            SpokenWord(text: "um", start: -0.2, end: 0, conf: 0.9, utterance: 1),
            SpokenWord(text: "Hi", start: 0, end: 0, conf: 0.9, utterance: 1),
        ])
        XCTAssertEqual(log.words.map(\.text), ["Hi"])
    }

    func testTapOnALineFarAheadMovesTheAlignment() {
        // 40 distinct two-letter words, so no two are "similar", in lines of five so word 30
        // is more lines ahead than a spoken jump ahead may go.
        let vocabulary = Array("bcdfghjkl").flatMap { c in Array("aeiou").map { "\(c)\($0)" } }.prefix(40)
        let sentences = stride(from: 0, to: vocabulary.count, by: 5).map {
            vocabulary[$0..<min($0 + 5, vocabulary.count)].joined(separator: " ") + "."
        }
        let long = Script(sentences.joined(separator: " "))
        let read = vocabulary[30...35].joined(separator: " ")
        let words = say("\(vocabulary[0]) \(vocabulary[1])", from: 0.5, utterance: 1) + say(read, from: 6, utterance: 2)
        let events = [
            TakeEvent(kind: .start, tMediaSec: 0, position: 0, line: 0),
            TakeEvent(kind: .advance, tMediaSec: 5, position: 30, line: 0, from: 2, source: .tap),
        ]
        let aligned = TakeSummary.align(script: long, words: words, events: events)
        XCTAssertEqual(aligned, [0, 1, 30, 31, 32, 33, 34, 35].map { Optional($0) })
        XCTAssertEqual(TakeSummary.align(script: long, words: words).suffix(6).compactMap { $0 }, [], "without the tap, word31 is too far ahead")
    }

    func testStraightReadAlignsOneToOneAndKeepsEachLine() {
        let words = say("Good morning everyone Welcome to the show", from: 0.5, utterance: 1)
        XCTAssertEqual(TakeSummary.align(script: script, words: words), [0, 1, 2, 3, 4, 5, 6].map { Optional($0) })

        let sidecar = TakeSidecar(id: "take(1)", script: script, events: [
            TakeEvent(kind: .start, tMediaSec: 0, position: 0, line: 0),
            TakeEvent(kind: .stop, tMediaSec: 3, position: 7, line: 1),
        ], words: words, durationSec: 3)
        let lines = sidecar.summary.lines
        XCTAssertEqual(lines.map(\.text), ["Good morning everyone.", "Welcome to the show."])
        XCTAssertEqual(lines.map(\.attempts.count), [1, 1])
        XCTAssertEqual(lines[0].attempts[0], TakeSummary.Attempt(start: 0.5, end: 1.35, complete: true, suggest: "keep", source: "speech"))
        XCTAssertEqual(lines[1].attempts[0].start, 1.4)
        XCTAssertEqual(lines[1].attempts[0].end, 2.55)
        XCTAssertEqual(sidecar.words.map(\.scriptIndex), [0, 1, 2, 3, 4, 5, 6])
        XCTAssertTrue(sidecar.summary.offScript.isEmpty)
    }

    func testRetakeCutsTheFirstAttemptAndMarksTheAdLib() {
        let words = say("Good morning", from: 0.5, utterance: 1)
            + say("sorry let me redo that", from: 1.5, utterance: 2)
            + say("Good morning everyone Welcome to the show", from: 4, utterance: 3)
        let aligned = TakeSummary.align(script: script, words: words)
        XCTAssertEqual(aligned, [0, 1, nil, nil, nil, nil, nil, 0, 1, 2, 3, 4, 5, 6])

        let sidecar = TakeSidecar(id: "take(2)", script: script, events: [
            TakeEvent(kind: .start, tMediaSec: 0, position: 0, line: 0),
            TakeEvent(kind: .stop, tMediaSec: 7, position: 7, line: 1),
        ], words: words, durationSec: 7)
        let first = sidecar.summary.lines[0].attempts
        XCTAssertEqual(first.map(\.complete), [false, true])
        XCTAssertEqual(first.map(\.suggest), ["cut", "keep"])
        XCTAssertEqual(first[1].start, 4)
        XCTAssertEqual(sidecar.summary.offScript, [
            TakeSummary.OffScript(start: 1.5, end: 2.95, text: "sorry let me redo that"),
        ])
    }

    func testGapsAndJoins() {
        let words = say("Good morning everyone", from: 1.0, utterance: 1)
            + say("Welcome to the show", from: 4.0, utterance: 2)
        let sidecar = TakeSidecar(id: "take(3)", script: script, events: [
            TakeEvent(kind: .start, tMediaSec: 0, position: 0, line: 0),
            TakeEvent(kind: .pause, tMediaSec: 2.5, position: 3, line: 1),
            TakeEvent(kind: .resume, tMediaSec: 2.5, position: 3, line: 1),
            TakeEvent(kind: .stop, tMediaSec: 6, position: 7, line: 1),
        ], words: words, durationSec: 6)
        XCTAssertEqual(sidecar.summary.gaps, [
            TakeSummary.Span(start: 0, end: 1),
            TakeSummary.Span(start: 1.85, end: 4),
            TakeSummary.Span(start: 5.15, end: 6),
        ])
        XCTAssertEqual(sidecar.summary.joins, [2.5])
    }

    func testFixedPaceTakeTimesLinesFromThePrompt() {
        let sidecar = TakeSidecar(id: "take(4)", script: script, events: [
            TakeEvent(kind: .start, tMediaSec: 0, position: 0, line: 0),
            TakeEvent(kind: .advance, tMediaSec: 2, position: 3, line: 1, from: 0, source: .pace),
            TakeEvent(kind: .advance, tMediaSec: 4, position: 7, line: 1, from: 3, source: .pace),
            TakeEvent(kind: .stop, tMediaSec: 5, position: 7, line: 1),
        ], durationSec: 5)
        XCTAssertTrue(sidecar.words.isEmpty)
        XCTAssertTrue(sidecar.summary.gaps.isEmpty, "no words, so silences are unknown")
        XCTAssertEqual(sidecar.summary.lines.map(\.attempts), [
            [TakeSummary.Attempt(start: 0, end: 2, complete: true, suggest: "keep", source: "prompt")],
            [TakeSummary.Attempt(start: 2, end: 5, complete: true, suggest: "keep", source: "prompt")],
        ])
    }

    func testFixedPaceLastLineReadToItsEndThenRetappedIsComplete() {
        // The cursor at the script's end stays on the last line, so only the cursor shows it was read.
        let sidecar = TakeSidecar(id: "take(8)", script: script, events: [
            TakeEvent(kind: .start, tMediaSec: 0, position: 0, line: 0),
            TakeEvent(kind: .advance, tMediaSec: 2, position: 3, line: 1, from: 0, source: .pace),
            TakeEvent(kind: .advance, tMediaSec: 4, position: 7, line: 1, from: 3, source: .pace),
            TakeEvent(kind: .jumpBack, tMediaSec: 4.5, position: 3, line: 1, from: 7, source: .tap),
            TakeEvent(kind: .advance, tMediaSec: 6, position: 7, line: 1, from: 3, source: .pace),
            TakeEvent(kind: .stop, tMediaSec: 7, position: 7, line: 1),
        ], durationSec: 7)
        XCTAssertEqual(sidecar.summary.lines[1].attempts, [
            TakeSummary.Attempt(start: 2, end: 4.5, complete: true, suggest: "cut", source: "prompt"),
            TakeSummary.Attempt(start: 4.5, end: 7, complete: true, suggest: "keep", source: "prompt"),
        ])
    }

    func testLongChineseUtteranceAlignsOneToOne() {
        // 1,500 characters read straight through without a pause: one utterance, two characters a word.
        let count = 1500
        // Distinct simplified characters, so no two fold to the same key.
        let pool = Array("的一是在不了有和人这中大为上个国我以要他时来用们生到作地于出就分对成会可主发年动同工也能下过子说产种面而方后多定行学法所民得经十三之进着等部度家电力里如水化高自二理起小物现实加量都两体制机当使点从业本去把性好应开它合还因由").map(String.init)
        let characters = (0..<count).map { pool[$0 % pool.count] }
        let text = stride(from: 0, to: count, by: 30).map { characters[$0..<$0 + 30].joined() + "。" }.joined()
        let long = Script(text)
        XCTAssertEqual(long.words.count, count)
        let words = stride(from: 0, to: count, by: 2).map { i in
            let t = Double(i) * 0.12
            return SpokenWord(text: characters[i] + characters[i + 1], start: t, end: t + 0.2, conf: 0.9, utterance: 1)
        }
        let started = Date()
        let aligned = TakeSummary.align(script: long, words: words)
        let elapsed = Date().timeIntervalSince(started)
        XCTAssertEqual(aligned, stride(from: 0, to: count, by: 2).map { Optional($0) })
        XCTAssertLessThan(elapsed, 5, "aligning should not grow with the square of the utterance")
    }

    func testLineNeverReachedHasNoAttempts() {
        let words = say("Good morning everyone", from: 0.5, utterance: 1)
        let sidecar = TakeSidecar(id: "take(5)", script: script, events: [
            TakeEvent(kind: .start, tMediaSec: 0, position: 0, line: 0),
            TakeEvent(kind: .stop, tMediaSec: 2, position: 3, line: 1),
        ], words: words, durationSec: 2)
        XCTAssertEqual(sidecar.summary.lines.map(\.attempts.count), [1, 0])
    }

    func testOffScriptWordsEncodeAnExplicitNull() throws {
        let words = say("hello", from: 0.2, utterance: 1)
        let sidecar = TakeSidecar(id: "take(6)", script: script, events: [
            TakeEvent(kind: .start, tMediaSec: 0, position: 0, line: 0),
        ], words: words, durationSec: 1)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: sidecar.encoded()) as? [String: Any])
        let first = try XCTUnwrap((object["words"] as? [[String: Any]])?.first)
        XCTAssertTrue(first["scriptIndex"] is NSNull)
        XCTAssertEqual(try TakeSidecar.decode(sidecar.encoded()), sidecar)
    }

    func testChineseWordsAlignByCharacter() {
        let script = Script("大家好。歡迎收看。")
        let words = [
            SpokenWord(text: "大家", start: 0.5, end: 0.9, conf: 0.9, utterance: 1),
            SpokenWord(text: "好", start: 0.9, end: 1.1, conf: 0.9, utterance: 1),
            SpokenWord(text: "欢迎", start: 1.3, end: 1.7, conf: 0.9, utterance: 1),
            SpokenWord(text: "收看", start: 1.7, end: 2.1, conf: 0.9, utterance: 1),
        ]
        XCTAssertEqual(TakeSummary.align(script: script, words: words), [0, 2, 3, 5])
        let sidecar = TakeSidecar(id: "take(7)", script: script, events: [
            TakeEvent(kind: .start, tMediaSec: 0, position: 0, line: 0),
        ], words: words, language: "zh-HK", durationSec: 2.2)
        XCTAssertEqual(sidecar.summary.lines.map(\.text), ["大家好。", "歡迎收看。"])
        XCTAssertEqual(sidecar.summary.lines.map { $0.attempts.map(\.complete) }, [[true], [true]])
    }
}
