import Foundation
import XCTest
@testable import TeleprompterCore

final class TakeTests: XCTestCase {
    func testLogPlacesControlsOnTheMovieTimeline() {
        var log = TakeLog()
        XCTAssertTrue(log.record(.start, mediaSec: 5))
        XCTAssertTrue(log.record(.pause, mediaSec: 3.2004))
        XCTAssertEqual(log.phase, .paused)
        // The paused stretch is not in the file, so Resume lands on the Pause time.
        XCTAssertTrue(log.record(.resume, mediaSec: 99))
        XCTAssertTrue(log.record(.stop, mediaSec: 7.5))
        XCTAssertEqual(log.phase, .idle)
        XCTAssertEqual(log.events, [
            TakeEvent(kind: .start, tMediaSec: 0),
            TakeEvent(kind: .pause, tMediaSec: 3.2),
            TakeEvent(kind: .resume, tMediaSec: 3.2),
            TakeEvent(kind: .stop, tMediaSec: 7.5),
        ])
    }

    func testStopWhilePausedLandsOnThePauseTime() {
        var log = TakeLog()
        log.record(.start, mediaSec: 0)
        log.record(.pause, mediaSec: 2)
        log.record(.stop, mediaSec: 40)
        XCTAssertEqual(log.events.map(\.kind), [.start, .pause, .stop])
        XCTAssertEqual(log.events.last?.tMediaSec, 2)
    }

    func testLogIgnoresControlsThatDoNotChangeThePhase() {
        var log = TakeLog()
        XCTAssertFalse(log.record(.pause, mediaSec: 1))
        XCTAssertFalse(log.record(.resume, mediaSec: 1))
        XCTAssertFalse(log.record(.stop, mediaSec: 1))
        XCTAssertTrue(log.events.isEmpty)

        XCTAssertTrue(log.record(.start, mediaSec: 0))
        XCTAssertFalse(log.record(.start, mediaSec: 1))
        XCTAssertFalse(log.record(.resume, mediaSec: 1))
        XCTAssertTrue(log.record(.pause, mediaSec: 1))
        XCTAssertFalse(log.record(.pause, mediaSec: 2))
        XCTAssertFalse(log.record(.start, mediaSec: 2))
        XCTAssertEqual(log.events.map(\.kind), [.start, .pause])
    }

    func testLogRecordsNothingAfterStop() {
        var log = TakeLog()
        log.record(.start, mediaSec: 0)
        log.record(.stop, mediaSec: 4)
        for command in SessionCommand.allCases {
            XCTAssertFalse(log.record(command, mediaSec: 9))
        }
        XCTAssertEqual(log.events.map(\.kind), [.start, .stop])
        XCTAssertEqual(log.events.last?.tMediaSec, 4)
    }

    func testMovieThatEndsWithoutStopGetsStopAtItsFinalDuration() {
        // The app adds Stop at the movie's final duration when the file ends on its own.
        var log = TakeLog()
        log.record(.start, mediaSec: 0)
        log.record(.pause, mediaSec: 1.5)
        log.record(.resume, mediaSec: 1.5)
        XCTAssertTrue(log.record(.stop, mediaSec: 8.1234))
        XCTAssertEqual(log.events.last, TakeEvent(kind: .stop, tMediaSec: 8.123))
    }

    func testLogTimesNeverGoBackwardOrBecomeNonFinite() {
        var log = TakeLog()
        log.record(.start, mediaSec: 0)
        log.record(.pause, mediaSec: 6)
        log.record(.resume, mediaSec: 6)
        log.record(.pause, mediaSec: .nan)
        log.record(.resume, mediaSec: 6)
        log.record(.stop, mediaSec: 1)
        XCTAssertEqual(log.events.map(\.tMediaSec), [0, 6, 6, 6, 6, 6])
        for (earlier, later) in zip(log.events, log.events.dropFirst()) {
            XCTAssertLessThanOrEqual(earlier.tMediaSec, later.tMediaSec)
        }
    }

    func testControlSidecarJSONShape() throws {
        var log = TakeLog()
        log.record(.start, mediaSec: 0)
        log.record(.pause, mediaSec: 1.25)
        log.record(.resume, mediaSec: 1.25)
        log.record(.stop, mediaSec: 3.5)
        let sidecar = TakeSidecar(
            id: "take(2)",
            script: Script("Hi there."),
            events: log.events,
            folder: "07_11_2026",
            recordedAt: "2026-11-07T09:30:00+08:00",
            language: "en-US",
            durationSec: 3.5,
            video: VideoInfo(width: 1080, height: 1920, fps: 30, codec: "h264", mirrored: true)
        )
        let data = try sidecar.encoded()

        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["version", "take", "summary", "words", "script", "events", "audioInputs"])
        XCTAssertEqual(object["version"] as? Int, 4)
        let take = try XCTUnwrap(object["take"] as? [String: Any])
        XCTAssertEqual(take["id"] as? String, "take(2)")
        XCTAssertEqual(take["movie"] as? String, "take(2).mov")
        XCTAssertEqual(take["folder"] as? String, "07_11_2026")
        XCTAssertEqual(take["recordedAt"] as? String, "2026-11-07T09:30:00+08:00")
        XCTAssertEqual(take["language"] as? String, "en-US")
        XCTAssertEqual(take["durationSec"] as? Double, 3.5)
        let video = try XCTUnwrap(take["video"] as? [String: Any])
        XCTAssertEqual(video["codec"] as? String, "h264")
        XCTAssertEqual(video["height"] as? Int, 1920)
        let script = try XCTUnwrap(object["script"] as? [String: Any])
        XCTAssertEqual(script["text"] as? String, "Hi there.")
        XCTAssertEqual(script["words"] as? [String], ["Hi", "there."])
        let summary = try XCTUnwrap(object["summary"] as? [String: Any])
        XCTAssertEqual(Set(summary.keys), ["lines", "gaps", "offScript", "joins"])
        XCTAssertEqual(summary["joins"] as? [Double], [1.25])
        // The field order puts the summary near the top for a quick read.
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        let summaryAt = try XCTUnwrap(text.range(of: "\"summary\"")).lowerBound
        let eventsAt = try XCTUnwrap(text.range(of: "\"events\"")).lowerBound
        XCTAssertLessThan(summaryAt, eventsAt)
        let events = try XCTUnwrap(object["events"] as? [[String: Any]])
        XCTAssertEqual(events.map { $0["kind"] as? String }, ["start", "pause", "resume", "stop"])
        XCTAssertEqual(events.map { $0["tMediaSec"] as? Double }, [0, 1.25, 1.25, 3.5])
        // Fields with no value are left out.
        XCTAssertEqual(Set(events.flatMap(\.keys)), ["kind", "tMediaSec"])

        XCTAssertEqual(try TakeSidecar.decode(data), sidecar)
    }

    private func sampleSidecar(words extra: [SpokenWord] = []) -> TakeSidecar {
        var log = TakeLog()
        log.record(.start, mediaSec: 0, position: 0, line: 0)
        log.note(.advance(from: 0, to: 2), source: .speech, spoken: "Good morning", line: 0, mediaSec: 0.9)
        log.record(.stop, mediaSec: 3.5, position: 2, line: 0)
        let words = [
            SpokenWord(text: "Good", start: 0.5, end: 0.75, conf: 0.94, utterance: 1),
            SpokenWord(text: "morning", start: 0.8, end: 1.2, conf: 0.9, utterance: 1),
        ] + extra
        return TakeSidecar(
            id: "take(1)",
            script: Script("Good morning everyone. Welcome to the show."),
            events: log.events,
            words: words,
            folder: "07_11_2026",
            language: "en-US",
            durationSec: 3.5,
            video: VideoInfo(width: 1080, height: 1920, fps: 30, codec: "h264", mirrored: true)
        )
    }

    func testSidecarJSONHasAFixedOrderWithSummaryFirstAndOneRecordPerLine() throws {
        let sidecar = sampleSidecar()
        let data = try sidecar.encoded()
        XCTAssertEqual(data, try sidecar.encoded(), "the same take always writes the same bytes")
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        let lines = text.split(separator: "\n").map(String.init)
        let topKeys = lines.filter { $0.hasPrefix("  \"") }.map { $0.dropFirst(3).prefix(while: { $0 != "\"" }) }
        XCTAssertEqual(topKeys, ["version", "take", "summary", "words", "script", "events", "audioInputs"])
        let summaryLine = try XCTUnwrap(lines.firstIndex { $0.hasPrefix("  \"summary\"") })
        XCTAssertLessThan(summaryLine, 15)
        XCTAssertTrue(lines.contains(
            "    { \"text\": \"Good\", \"start\": 0.5, \"end\": 0.75, \"conf\": 0.94, \"utterance\": 1, \"scriptIndex\": 0 },"
        ), text)
        XCTAssertTrue(lines.contains { $0.hasPrefix("    { \"kind\": \"advance\", \"tMediaSec\": 0.9,") }, text)
        XCTAssertTrue(lines.contains("    \"video\": { \"width\": 1080, \"height\": 1920, \"fps\": 30, \"codec\": \"h264\", \"mirrored\": true }"), text)
        XCTAssertEqual(try TakeSidecar.decode(data), sidecar)
    }

    func testSidecarJSONEscapesQuotesAndKeepsChineseReadable() throws {
        let odd = SpokenWord(text: "他說\"好\"\\\n", start: 1.5, end: 1.8, conf: 0.5, utterance: 2)
        let sidecar = sampleSidecar(words: [odd])
        let data = try sidecar.encoded()
        let text = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertTrue(text.contains("\"他說\\\"好\\\"\\\\\\n\""), text)
        XCTAssertEqual(try TakeSidecar.decode(data), sidecar)
        XCTAssertNotNil(try JSONSerialization.jsonObject(with: data))
    }

    func testLongPlainArraysWrap() throws {
        let long = String(repeating: "大家好歡迎收看我的頻道。", count: 30)
        let sidecar = TakeSidecar(id: "take(9)", script: Script(long), events: [])
        let text = try XCTUnwrap(String(data: sidecar.encoded(), encoding: .utf8))
        XCTAssertLessThanOrEqual(text.split(separator: "\n").map(\.count).max() ?? 0, 400)
        XCTAssertEqual(try TakeSidecar.decode(sidecar.encoded()), sidecar)
    }

    func testTimelineRecordsPromptMovesWithSpokenTextAndPosition() throws {
        let script = Script("Good morning. Welcome to the show.")
        var log = TakeLog()
        XCTAssertFalse(log.note(.advance(from: 0, to: 1), source: .speech, spoken: "good", line: 0, mediaSec: 0),
                       "no moves before Start")
        log.record(.start, mediaSec: 0, position: 0, line: 0)
        XCTAssertTrue(log.note(.advance(from: 0, to: 2), source: .speech, spoken: "good morning", line: 1, mediaSec: 1.0004))
        XCTAssertTrue(log.note(.hold(at: 2), source: .speech, spoken: "good morning", line: 1, mediaSec: 2.6))
        log.record(.pause, mediaSec: 3, position: 2, line: 1)
        XCTAssertFalse(log.note(.advance(from: 2, to: 3), source: .speech, spoken: "welcome", line: 1, mediaSec: 3),
                       "a paused prompt does not move")
        log.record(.resume, mediaSec: 3, position: 2, line: 1)
        XCTAssertTrue(log.note(.jumpBack(from: 2, to: 0), source: .tap, spoken: nil, line: 0, mediaSec: 2))
        log.record(.stop, mediaSec: 5, position: 0, line: 0)
        XCTAssertFalse(log.note(.hold(at: 0), source: .speech, spoken: nil, line: 0, mediaSec: 6), "no moves after Stop")

        XCTAssertEqual(log.events, [
            TakeEvent(kind: .start, tMediaSec: 0, position: 0, line: 0),
            TakeEvent(kind: .advance, tMediaSec: 1, position: 2, line: 1, from: 0, source: .speech, spoken: "good morning"),
            TakeEvent(kind: .hold, tMediaSec: 2.6, position: 2, line: 1, source: .speech, spoken: "good morning"),
            TakeEvent(kind: .pause, tMediaSec: 3, position: 2, line: 1),
            TakeEvent(kind: .resume, tMediaSec: 3, position: 2, line: 1),
            // Movie time never goes backward, even when a move is stamped late.
            TakeEvent(kind: .jumpBack, tMediaSec: 3, position: 0, line: 0, from: 2, source: .tap),
            TakeEvent(kind: .stop, tMediaSec: 5, position: 0, line: 0),
        ])

        let data = try TakeSidecar(id: "T", script: script, events: log.events).encoded()
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let events = try XCTUnwrap(object["events"] as? [[String: Any]])
        XCTAssertEqual(events.map { $0["kind"] as? String },
                       ["start", "advance", "hold", "pause", "resume", "jumpBack", "stop"])
        XCTAssertEqual(Set(events[1].keys), ["kind", "tMediaSec", "position", "line", "from", "source", "spoken"])
        XCTAssertEqual(events[1]["spoken"] as? String, "good morning")
        XCTAssertEqual(events[5]["source"] as? String, "tap")
        XCTAssertEqual(Set(TimelineKind.allCases.map(\.rawValue)),
                       ["start", "stop", "pause", "resume", "advance", "hold", "jumpBack"])
    }

    func testFollowerMovesRoundTripThroughTheSidecar() throws {
        let script = Script("Good morning and welcome to the show.")
        var follower = ScriptFollower(script: script)
        var log = TakeLog()
        log.record(.start, mediaSec: 0, position: 0, line: 0)
        var t = 0.0
        var said = ""
        for word in ["good", "morning", "and"] {
            said += (said.isEmpty ? "" : " ") + word
            t += 0.4
            if let move = follower.hear(said, at: t) {
                log.note(move, source: .speech, spoken: follower.spoken, line: script.line(at: follower.cursor), mediaSec: t)
            }
        }
        if let move = follower.tick(at: t + 2) {
            log.note(move, source: .speech, spoken: follower.spoken, line: 0, mediaSec: t + 2)
        }
        log.record(.stop, mediaSec: 5, position: follower.cursor, line: 0)
        let sidecar = TakeSidecar(id: "R", script: script, events: log.events)
        let decoded = try TakeSidecar.decode(sidecar.encoded())
        XCTAssertEqual(decoded, sidecar)
        XCTAssertEqual(decoded.events.map(\.kind), [.start, .advance, .advance, .advance, .hold, .stop])
        XCTAssertEqual(decoded.events.compactMap(\.position), [0, 1, 2, 3, 3, 3])
        XCTAssertEqual(decoded.script.words[decoded.events[3].position!], "welcome")
        XCTAssertEqual(decoded.events[3].spoken, "good morning and")
    }

    func testWriteLandsNextToTheMovie() throws {
        let documents = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: documents) }
        let hk = try XCTUnwrap(TimeZone(identifier: "Asia/Hong_Kong"))
        let start = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-11-07T01:30:00Z"))
        let folder = TakeFiles.dayFolder(in: documents, for: start, timeZone: hk)
        XCTAssertEqual(folder.lastPathComponent, "07_11_2026")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let id = TakeFiles.takeID(1)
        let sidecar = TakeSidecar(id: id, script: Script("Go."), events: [
            TakeEvent(kind: .start, tMediaSec: 0),
            TakeEvent(kind: .stop, tMediaSec: 2),
        ], folder: folder.lastPathComponent, recordedAt: TakeFiles.timestamp(start, timeZone: hk))
        let url = try TakeFiles.write(sidecar, in: folder)

        XCTAssertEqual(url, folder.appendingPathComponent("take(1).json"))
        XCTAssertEqual(sidecar.take.movie, "take(1).mov")
        XCTAssertEqual(sidecar.take.recordedAt, "2026-11-07T09:30:00+08:00")
        XCTAssertEqual(try TakeSidecar.decode(Data(contentsOf: url)), sidecar)
    }

    func testDayFolderIsTheLocalStartDate() throws {
        let hk = try XCTUnwrap(TimeZone(identifier: "Asia/Hong_Kong"))
        let iso = ISO8601DateFormatter()
        // 23:59 local on 7 Nov. A take started then stays in 07_11_2026 even if it runs past midnight.
        let late = try XCTUnwrap(iso.date(from: "2026-11-07T15:59:00Z"))
        XCTAssertEqual(TakeFiles.dayFolderName(for: late, timeZone: hk), "07_11_2026")
        let nextDay = try XCTUnwrap(iso.date(from: "2026-11-07T16:00:00Z"))
        XCTAssertEqual(TakeFiles.dayFolderName(for: nextDay, timeZone: hk), "08_11_2026")
        let utc = try XCTUnwrap(TimeZone(identifier: "UTC"))
        XCTAssertEqual(TakeFiles.dayFolderName(for: late, timeZone: utc), "07_11_2026")
        let january = try XCTUnwrap(iso.date(from: "2027-01-03T12:00:00Z"))
        XCTAssertEqual(TakeFiles.dayFolderName(for: january, timeZone: utc), "03_01_2027")
    }

    func testNextTakeNumberIsOnePastTheHighest() {
        XCTAssertEqual(TakeFiles.nextTakeNumber(existing: []), 1)
        XCTAssertEqual(TakeFiles.nextTakeNumber(existing: ["take(1).mov", "take(1).json"]), 2)
        // A deleted take(2) is not reused.
        XCTAssertEqual(TakeFiles.nextTakeNumber(existing: ["take(1).mov", "take(3).json"]), 4)
        // A binned take(3) leaves take(1) and take(2), so the next take is take(3) again.
        XCTAssertEqual(TakeFiles.nextTakeNumber(existing: ["take(1).mov", "take(2).mov"]), 3)
        XCTAssertEqual(TakeFiles.nextTakeNumber(existing: [
            ".DS_Store", "notes.txt", "take().mov", "take(x).mov", "take(-2).mov", "take(0).mov", "Take(9).mov", "take(12)",
        ]), 13)
    }

    func testTakeNames() {
        XCTAssertEqual(TakeFiles.takeID(7), "take(7)")
        XCTAssertEqual(TakeFiles.movieName("take(7)"), "take(7).mov")
        XCTAssertEqual(TakeFiles.sidecarName("take(7)"), "take(7).json")
        XCTAssertEqual(TakeFiles.takeNumber(in: "take(42).mov"), 42)
        XCTAssertNil(TakeFiles.takeNumber(in: "take(4)2.mov"))
    }
}
