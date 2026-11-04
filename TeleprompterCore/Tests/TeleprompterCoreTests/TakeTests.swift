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
        let sidecar = TakeSidecar(id: "ABC", script: Script("Hi there."), events: log.events)
        let data = try sidecar.encoded()

        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["version", "id", "movie", "script", "scriptWords", "events", "audioInputs"])
        XCTAssertEqual(object["version"] as? Int, 2)
        XCTAssertEqual(object["id"] as? String, "ABC")
        XCTAssertEqual(object["movie"] as? String, "ABC.mov")
        XCTAssertEqual(object["script"] as? String, "Hi there.")
        XCTAssertEqual(object["scriptWords"] as? [String], ["Hi", "there."])
        let events = try XCTUnwrap(object["events"] as? [[String: Any]])
        XCTAssertEqual(events.map { $0["kind"] as? String }, ["start", "pause", "resume", "stop"])
        XCTAssertEqual(events.map { $0["tMediaSec"] as? Double }, [0, 1.25, 1.25, 3.5])
        // Fields with no value are left out.
        XCTAssertEqual(Set(events.flatMap(\.keys)), ["kind", "tMediaSec"])

        XCTAssertEqual(try TakeSidecar.decode(data), sidecar)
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
        XCTAssertEqual(decoded.scriptWords[decoded.events[3].position!], "welcome")
        XCTAssertEqual(decoded.events[3].spoken, "good morning and")
    }

    func testWriteLandsNextToTheMovie() throws {
        let documents = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: documents) }
        let folder = TakeFiles.folder(in: documents)
        XCTAssertEqual(folder.lastPathComponent, "Takes")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let id = UUID().uuidString
        let sidecar = TakeSidecar(id: id, script: Script("Go."), events: [
            TakeEvent(kind: .start, tMediaSec: 0),
            TakeEvent(kind: .stop, tMediaSec: 2),
        ])
        let url = try TakeFiles.write(sidecar, in: folder)

        XCTAssertEqual(url, folder.appendingPathComponent("\(id).json"))
        XCTAssertEqual(sidecar.movie, "\(id).mov")
        XCTAssertEqual(try TakeSidecar.decode(Data(contentsOf: url)), sidecar)
    }
}
