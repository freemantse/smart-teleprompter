import XCTest
@testable import TeleprompterCore

final class ScriptTests: XCTestCase {
    func testSplitsIntoWordsAndSentenceLines() {
        let script = Script("Hello there. How are you?\n\nFine, thanks \"friend.\" Bye")
        XCTAssertEqual(script.words.map(\.text), ["Hello", "there.", "How", "are", "you?", "Fine,", "thanks", "\"friend.\"", "Bye"])
        XCTAssertEqual(script.lines, [
            ScriptLine(start: 0, end: 2),
            ScriptLine(start: 2, end: 5),
            ScriptLine(start: 5, end: 8),
            ScriptLine(start: 8, end: 9),
        ])
        XCTAssertEqual(script.words.map(\.line), [0, 0, 1, 1, 1, 2, 2, 2, 3])
        XCTAssertEqual(script.lineText(1), "How are you?")
        XCTAssertEqual(script.lineText(9), "")
    }

    func testParagraphWithoutSentenceEndIsOneLine() {
        let script = Script("  a b\tc  \n d e ")
        XCTAssertEqual(script.lines, [ScriptLine(start: 0, end: 3), ScriptLine(start: 3, end: 5)])
    }

    func testEmptyScriptBlocksStart() {
        for text in ["", "   ", "\n\n\t"] {
            let script = Script(text)
            XCTAssertTrue(script.isEmpty)
            XCTAssertFalse(script.canStart)
            XCTAssertEqual(script.line(at: 0), 0)
            XCTAssertEqual(script.clamp(5), 0)
        }
        XCTAssertTrue(Script("Go").canStart)
        XCTAssertTrue(Script(Script.placeholder).canStart)
    }

    func testLineAtCursorClampsToTheLastLine() {
        let script = Script("One two. Three four.")
        XCTAssertEqual(script.line(at: -3), 0)
        XCTAssertEqual(script.line(at: 1), 0)
        XCTAssertEqual(script.line(at: 2), 1)
        XCTAssertEqual(script.line(at: 4), 1)
        XCTAssertEqual(script.line(at: 99), 1)
        XCTAssertEqual(script.clamp(99), 4)
    }

    func testPaceMovesOnlyWithRunningTime() {
        let script = Script(Array(repeating: "word", count: 10).joined(separator: " "))
        var pace = PaceScroller(wordsPerMinute: 120)
        var cursor = 0
        cursor = pace.advance(cursor, by: 0.25, in: script)
        XCTAssertEqual(cursor, 0)
        cursor = pace.advance(cursor, by: 0.25, in: script)
        XCTAssertEqual(cursor, 1)
        // A paused prompt is fed no time, or zero or bad time, and stays put.
        for bad in [0, -1, .nan, .infinity] {
            XCTAssertEqual(pace.advance(cursor, by: bad, in: script), 1)
        }
        cursor = pace.advance(cursor, by: 2, in: script)
        XCTAssertEqual(cursor, 5)
        cursor = pace.advance(cursor, by: 60, in: script)
        XCTAssertEqual(cursor, 10)
    }
}
