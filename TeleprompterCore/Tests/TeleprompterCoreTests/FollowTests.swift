import XCTest
@testable import TeleprompterCore

final class FollowTests: XCTestCase {
    private let script = Script("""
    Good morning and welcome to the show. Today we talk about cameras.
    First we look at lenses and light. Then we test the microphone.
    """)

    /// Speaks words one partial result at a time, like the recognizer does.
    private func say(_ follower: inout ScriptFollower, _ text: String, from start: String = "", at t: Double = 0) -> [FollowMove] {
        var said = start
        var moves: [FollowMove] = []
        for word in text.split(separator: " ") {
            said += (said.isEmpty ? "" : " ") + word
            if let move = follower.hear(said, at: t) {
                moves.append(move)
            }
        }
        return moves
    }

    func testKeysFoldCaseAccentsPunctuationAndSmallNumbers() {
        XCTAssertEqual(Words.key("Don't"), "dont")
        XCTAssertEqual(Words.key("Café,"), "cafe")
        XCTAssertEqual(Words.key("“Hello!”"), "hello")
        XCTAssertEqual(Words.key("7"), "seven")
        XCTAssertEqual(Words.keys("Hi — there, 2 you"), ["hi", "there", "two", "you"])
    }

    func testSimilarAllowsSmallSlipsOnly() {
        XCTAssertTrue(Words.similar("microphone", "microphones"))
        XCTAssertTrue(Words.similar("telepro", "teleprompter"))
        XCTAssertTrue(Words.similar("color", "colour"))
        XCTAssertTrue(Words.similar("lenses", "lense"))
        XCTAssertFalse(Words.similar("the", "she"))
        XCTAssertFalse(Words.similar("cat", "cut"))
        XCTAssertFalse(Words.similar("light", "night"))
        XCTAssertFalse(Words.similar("", ""))
    }

    func testFollowsSpeechWordByWord() {
        var follower = ScriptFollower(script: script)
        let moves = say(&follower, "Good morning and welcome")
        XCTAssertEqual(moves, [
            .advance(from: 0, to: 1),
            .advance(from: 1, to: 2),
            .advance(from: 2, to: 3),
            .advance(from: 3, to: 4),
        ])
        XCTAssertEqual(follower.cursor, 4)
        XCTAssertEqual(follower.spoken, "Good morning and welcome")
    }

    func testMinorWordingDifferencesStillMatch() {
        var follower = ScriptFollower(script: script)
        // "the" dropped, "cameras" heard as "camera", "Today" as "to day".
        _ = say(&follower, "good morning and welcome to show to day we talk about camera")
        XCTAssertEqual(follower.cursor, script.lines[1].end)
    }

    func testRepeatingTheLastWordsDoesNotMove() {
        var follower = ScriptFollower(script: script)
        let first = say(&follower, "good morning and welcome to the show")
        XCTAssertEqual(first.last, .advance(from: 6, to: 7))
        follower.newUtterance()
        XCTAssertEqual(say(&follower, "the show"), [])
        XCTAssertEqual(follower.cursor, 7)
    }

    func testOffScriptChatterHolds() {
        var follower = ScriptFollower(script: script)
        _ = say(&follower, "good morning")
        let moves = say(&follower, "um sorry give me a second", from: "good morning")
        XCTAssertEqual(moves, [])
        XCTAssertEqual(follower.cursor, 2)
    }

    func testCommonWordFarAheadDoesNotJump() {
        var follower = ScriptFollower(script: script)
        _ = say(&follower, "good morning")
        // "the" sits a few words ahead, but one weak word is not enough to skip there.
        XCTAssertEqual(say(&follower, "the", from: "good morning"), [])
        XCTAssertEqual(follower.cursor, 2)
    }

    func testHoldsWhenSpeechStopsAndFollowsWhenItResumes() {
        var follower = ScriptFollower(script: script)
        XCTAssertNil(follower.tick(at: 10), "no hold before anyone speaks")
        _ = say(&follower, "good morning", at: 10)
        XCTAssertNil(follower.tick(at: 11))
        XCTAssertEqual(follower.tick(at: 11.6), .hold(at: 2))
        XCTAssertTrue(follower.holding)
        XCTAssertNil(follower.tick(at: 20), "hold fires once")

        let moves = say(&follower, "and welcome", from: "good morning", at: 21)
        XCTAssertEqual(moves, [.advance(from: 2, to: 3), .advance(from: 3, to: 4)])
        XCTAssertFalse(follower.holding)
        XCTAssertNil(follower.tick(at: 22))
        XCTAssertEqual(follower.tick(at: 22.5), .hold(at: 4))
    }

    func testSpeakingAnEarlierLineAgainJumpsBack() {
        var follower = ScriptFollower(script: script)
        let firstTwo = "good morning and welcome to the show today we talk about cameras first we look at lenses"
        _ = say(&follower, firstTwo)
        XCTAssertEqual(follower.cursor, 17)
        let moves = say(&follower, "today we talk", from: firstTwo)
        // Two words are not enough; the third confirms the earlier line.
        XCTAssertEqual(moves, [.jumpBack(from: 17, to: 10)])
        XCTAssertEqual(follower.cursor, 10)
        let next = say(&follower, "about cameras", from: firstTwo + " today we talk")
        XCTAssertEqual(next, [.advance(from: 10, to: 11), .advance(from: 11, to: 12)])
    }

    func testManualJumpIgnoresWordsAlreadyHeard() {
        var follower = ScriptFollower(script: script)
        let heard = "good morning and welcome to the show"
        _ = say(&follower, heard)
        XCTAssertEqual(follower.jump(to: script.lines[2].start), .advance(from: 7, to: 12))
        // A revised partial with the same old words must not pull the prompt back.
        XCTAssertNil(follower.hear(heard + " the show", at: 1))
        XCTAssertEqual(follower.cursor, 12)
        XCTAssertEqual(follower.jump(to: 0), .jumpBack(from: 12, to: 0))
        XCTAssertNil(follower.jump(to: 0))
        XCTAssertEqual(follower.jump(to: 999), .advance(from: 0, to: script.words.count))
    }

    func testResumeWaitsForSpeechBeforeHolding() {
        var follower = ScriptFollower(script: script)
        _ = say(&follower, "good morning", at: 0)
        follower.resume()
        XCTAssertNil(follower.tick(at: 100))
        XCTAssertEqual(say(&follower, "and", at: 100), [.advance(from: 2, to: 3)])
    }

    func testSkippingAheadNeedsThreeMatchingWords() {
        var follower = ScriptFollower(script: script)
        _ = say(&follower, "good morning and welcome to the show")
        // Skips "Today we talk about cameras." and reads the next line.
        let moves = say(&follower, "first we look", from: "good morning and welcome to the show")
        // "first" alone is too weak to skip five words. "we" matches one word ahead,
        // then "first we look" confirms the skip.
        XCTAssertEqual(moves.last, .advance(from: 9, to: 15))
        XCTAssertEqual(follower.cursor, 15)
    }

    /// Five sentences, so lines two and three ahead sit past the 20-word lookahead.
    private let longScript = Script("""
    Good morning and welcome to the show about making better videos at home.
    Today we talk about cameras lenses tripods plus the light around you.
    First we look at how window light changes the colour of skin.
    Then we test a cheap microphone against an expensive one outside.
    Finally we share five tips for staying calm on camera.
    """)

    func testReadingTwoLinesAheadJumpsForward() {
        var follower = ScriptFollower(script: longScript)
        _ = say(&follower, "good morning and")
        XCTAssertEqual(follower.cursor, 3)
        // Skips the rest of line 0 and all of line 1; "first" is 22 words ahead.
        let moves = say(&follower, "first we look at", from: "good morning and")
        XCTAssertEqual(moves, [.advance(from: 3, to: 29)])
        XCTAssertEqual(say(&follower, "how", from: "good morning and first we look at"), [.advance(from: 29, to: 30)])
    }

    func testFewWordsFarAheadDoNotJump() {
        var follower = ScriptFollower(script: longScript)
        _ = say(&follower, "good morning and")
        // Three matching words are enough to go back, but not to jump this far ahead.
        XCTAssertEqual(say(&follower, "first we look", from: "good morning and"), [])
        XCTAssertEqual(follower.cursor, 3)
    }

    func testThreeLinesAheadDoesNotJump() {
        var follower = ScriptFollower(script: longScript)
        _ = say(&follower, "good morning and")
        XCTAssertEqual(say(&follower, "then we test a cheap microphone", from: "good morning and"), [])
        XCTAssertEqual(follower.cursor, 3)
    }

    func testRereadingTwoLinesBackJumpsBack() {
        var follower = ScriptFollower(script: longScript)
        _ = follower.jump(to: longScript.lines[3].start)
        XCTAssertEqual(follower.cursor, 37)
        XCTAssertEqual(say(&follower, "about cameras lenses"), [.jumpBack(from: 37, to: 19)])
    }

    func testRereadingThreeLinesBackDoesNotJump() {
        var follower = ScriptFollower(script: longScript)
        _ = follower.jump(to: longScript.lines[4].start)
        XCTAssertEqual(follower.cursor, 48)
        XCTAssertEqual(say(&follower, "about cameras lenses"), [])
        XCTAssertEqual(follower.cursor, 48)
    }

    func testPhraseBehindAndAheadPrefersBehind() {
        let script = Script("""
        Thank you all for coming.
        We begin with a short story about my very first job in the city.
        It was in a small shop by the sea near my old home town where the summers were long and the winters cold.
        Thank you all for coming.
        """)
        var follower = ScriptFollower(script: script)
        _ = follower.jump(to: script.lines[2].start)
        XCTAssertEqual(follower.cursor, 19)
        // The phrase is both line 0 and line 3. Both qualify at once; the earlier line wins.
        XCTAssertEqual(follower.hear("thank you all for", at: 1), .jumpBack(from: 19, to: 4))
    }

    func testRepeatedPhraseFollowsTheCopyAhead() {
        let repeated = Script("Say it again. Say it again. Then stop.")
        var follower = ScriptFollower(script: repeated)
        _ = say(&follower, "say it again")
        XCTAssertEqual(follower.cursor, 3)
        _ = say(&follower, "say it again", from: "say it again")
        XCTAssertEqual(follower.cursor, 6)
    }

    func testEmptyScriptNeverMoves() {
        var follower = ScriptFollower(script: Script(""))
        XCTAssertNil(follower.hear("hello there friend", at: 0))
        XCTAssertEqual(follower.cursor, 0)
    }
}
