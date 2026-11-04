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

    func testSidecarJSONShape() throws {
        var log = TakeLog()
        log.record(.start, mediaSec: 0)
        log.record(.pause, mediaSec: 1.25)
        log.record(.resume, mediaSec: 1.25)
        log.record(.stop, mediaSec: 3.5)
        let sidecar = TakeSidecar(id: "ABC", events: log.events)
        let data = try sidecar.encoded()

        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["version", "id", "movie", "events"])
        XCTAssertEqual(object["version"] as? Int, 1)
        XCTAssertEqual(object["id"] as? String, "ABC")
        XCTAssertEqual(object["movie"] as? String, "ABC.mov")
        let events = try XCTUnwrap(object["events"] as? [[String: Any]])
        XCTAssertEqual(events.map { $0["kind"] as? String }, ["start", "pause", "resume", "stop"])
        XCTAssertEqual(events.map { $0["tMediaSec"] as? Double }, [0, 1.25, 1.25, 3.5])
        XCTAssertEqual(Set(events.flatMap(\.keys)), ["kind", "tMediaSec"])

        XCTAssertEqual(try TakeSidecar.decode(data), sidecar)
    }

    func testWriteLandsNextToTheMovie() throws {
        let documents = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: documents) }
        let folder = TakeFiles.folder(in: documents)
        XCTAssertEqual(folder.lastPathComponent, "Takes")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let id = UUID().uuidString
        let sidecar = TakeSidecar(id: id, events: [
            TakeEvent(kind: .start, tMediaSec: 0),
            TakeEvent(kind: .stop, tMediaSec: 2),
        ])
        let url = try TakeFiles.write(sidecar, in: folder)

        XCTAssertEqual(url, folder.appendingPathComponent("\(id).json"))
        XCTAssertEqual(sidecar.movie, "\(id).mov")
        XCTAssertEqual(try TakeSidecar.decode(Data(contentsOf: url)), sidecar)
    }
}
