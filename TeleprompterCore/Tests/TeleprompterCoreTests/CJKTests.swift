import XCTest
@testable import TeleprompterCore

final class CJKTests: XCTestCase {
    func testTokensSplitChineseByCharacterAndKeepLatinWords() {
        let tokens = Words.tokens("今日講下 iPhone 嘅 camera。")
        XCTAssertEqual(tokens.map(\.text), ["今", "日", "講", "下", "iPhone", "嘅", "camera。"])
        XCTAssertEqual(tokens.map(\.spaceAfter), [false, false, false, true, true, true, true])
    }

    func testPunctuationStaysWithTheCharacterItTouches() {
        XCTAssertEqual(Words.tokens("他說：「你好。」").map(\.text), ["他", "說：", "「你", "好。」"])
        XCTAssertEqual(Words.tokens("iPhone嘅camera").map(\.text), ["iPhone", "嘅", "camera"])
        XCTAssertEqual(Words.tokens("iPhone嘅camera").map(\.spaceAfter), [false, false, true])
    }

    func testStraightQuotesAfterChineseKeepTheSentenceEnd() {
        XCTAssertEqual(Words.tokens("他說\"你好\"。我們開始。").map(\.text), ["他", "說", "\"你", "好\"。", "我", "們", "開", "始。"])
        let script = Script("他說\"你好\"。我們開始。")
        XCTAssertEqual(script.lines.count, 2)
        XCTAssertEqual(script.lineText(0), "他說\"你好\"。")
        XCTAssertEqual(Words.tokens("佢話'得'。好").map(\.text), ["佢", "話'", "得'。", "好"])
        XCTAssertEqual(Words.tokens("He said \"hi.\" Then don't 'go'.").map(\.text), ["He", "said", "\"hi.\"", "Then", "don't", "'go'."])
    }

    func testEnglishTokensAreUnchanged() {
        XCTAssertEqual(Words.tokens("Hi — there, 2 you").map(\.text), ["Hi", "—", "there,", "2", "you"])
        XCTAssertEqual(Words.keys("Hi — there, 2 you"), ["hi", "there", "two", "you"])
    }

    func testKeysDropChinesePunctuationAndFoldTraditionalToSimplified() {
        XCTAssertEqual(Words.keys("你好，世界！"), ["你", "好", "世", "界"])
        XCTAssertEqual(Words.key("說"), Words.key("说"))
        XCTAssertEqual(Words.key("歡迎"), Words.key("欢迎"))
        XCTAssertEqual(Words.key("頻道。"), "频道")
    }

    func testChineseSentencesBecomeLinesShownWithoutSpaces() {
        let script = Script("大家好。歡迎收看！\n今日講下 iPhone 嘅 camera")
        XCTAssertEqual(script.lines.count, 3)
        XCTAssertEqual(script.lineText(0), "大家好。")
        XCTAssertEqual(script.lineText(1), "歡迎收看！")
        XCTAssertEqual(script.lineText(2), "今日講下 iPhone 嘅 camera")
        XCTAssertTrue(script.isMostlyCJK)
        XCTAssertFalse(Script("Good morning. Welcome to the show.").isMostlyCJK)
    }

    func testJoinPutsSpacesOnlyBetweenLatinWords() {
        XCTAssertEqual(Words.join(["sorry", "let", "me"]), "sorry let me")
        XCTAssertEqual(Words.join(["大家", "好"]), "大家好")
        XCTAssertEqual(Words.join(["講下", "iPhone", "嘅"]), "講下iPhone嘅")
    }

    func testFollowerFollowsATraditionalScriptFromSimplifiedSpeech() {
        let script = Script("大家好。歡迎收看我的頻道。")
        var follower = ScriptFollower(script: script)
        var t = 0.0
        for heard in ["大家", "大家好", "大家好欢迎", "大家好欢迎收看", "大家好欢迎收看我的频道"] {
            t += 0.5
            _ = follower.hear(heard, at: t)
        }
        XCTAssertEqual(follower.cursor, script.words.count)
        XCTAssertEqual(script.line(at: 3), 1)
    }

    func testFollowerFollowsAScriptThatMixesCantoneseAndEnglish() {
        let script = Script("今日講下 iPhone 嘅 camera。")
        var follower = ScriptFollower(script: script)
        var t = 0.0
        for heard in ["今日", "今日讲下", "今日讲下iPhone", "今日讲下iPhone嘅", "今日讲下iPhone嘅camera"] {
            t += 0.5
            _ = follower.hear(heard, at: t)
        }
        XCTAssertEqual(follower.cursor, script.words.count)
    }

    func testFollowerJumpsBackWhenAnEarlierChineseLineIsReadAgain() {
        let script = Script("大家好。歡迎收看我的頻道。")
        var follower = ScriptFollower(script: script)
        _ = follower.hear("大家好欢迎收看我的频道", at: 1)
        XCTAssertEqual(follower.cursor, 11)
        follower.newUtterance()
        let move = follower.hear("大家好歡迎", at: 3)
        XCTAssertEqual(move, .jumpBack(from: 11, to: 5))
    }

    func testFollowerJumpsTwoChineseLinesAhead() {
        let script = Script("大家好。今日我哋講下點樣用手機拍一條好睇嘅短片。首先要搵一個光線充足嘅地方。跟住試下唔同嘅角度。")
        var follower = ScriptFollower(script: script)
        _ = follower.hear("大家", at: 0)
        XCTAssertEqual(follower.cursor, 2)
        follower.newUtterance()
        // Skips the rest of line 0 and all of line 1, more than 20 characters ahead.
        XCTAssertEqual(follower.hear("首先要搵一個光線", at: 1), .advance(from: 2, to: 30))
    }

    func testFollowerStillUsesEnglishSettingsForEnglish() {
        let english = ScriptFollower(script: Script("Good morning everyone."))
        XCTAssertEqual(english.tailCount, 6)
        XCTAssertEqual(english.jumpBackNeed, 3)
        let chinese = ScriptFollower(script: Script("大家好。"))
        XCTAssertEqual(chinese.tailCount, 10)
        XCTAssertEqual(chinese.jumpBackNeed, 5)
    }
}
