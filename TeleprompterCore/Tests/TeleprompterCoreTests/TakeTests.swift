import XCTest
@testable import TeleprompterCore

final class TakeTests: XCTestCase {
    private let takeID = TakeID(UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!)

    func testPromptStaysPutWhenRecordingPauses() throws {
        let script = ScriptText("say \"hi\" \\ next\nline")
        XCTAssertEqual(ScriptText("a\r\nb").text, "a\nb")
        var take = LiveTake.begin(id: takeID, script: script)
        XCTAssertEqual(take.phase, .rolling)
        XCTAssertEqual(take.promptFraction, .start)
        XCTAssertEqual(take.mediaTime, .zero)
        XCTAssertEqual(kinds(take.events), [.sessionStart])
        XCTAssertEqual(take.events.map(\.tMediaSec), [.zero])

        let nudged = try take.nudge(to: PromptFraction(0.25)).get()
        XCTAssertEqual(nudged.promptFraction.value, 0.25)
        XCTAssertEqual(nudged.mediaTime, .zero)
        XCTAssertEqual(kinds(nudged.events), [.sessionStart])
        take = nudged

        let held = try take.pause(at: try MediaTime(seconds: 1)).get()
        XCTAssertEqual(held.phase, .held)
        XCTAssertEqual(held.promptFraction.value, 0.25)
        XCTAssertEqual(kinds(held.events), [.sessionStart, .pause])
        XCTAssertEqual(held.events.map(\.tMediaSec.milliseconds), [0, 1000])
        XCTAssertEqual(try held.pause(at: try MediaTime(seconds: 1)).get(), held)
        XCTAssertEqual(
            try held.nudge(to: PromptFraction(0.1)),
            .failure(.nudgeWhileHeld)
        )
        XCTAssertEqual(held.promptFraction.value, 0.25)
        XCTAssertEqual(
            held.pause(at: try MediaTime(seconds: 1.25)),
            .failure(.mediaMovedWhileHeld(
                frozen: try MediaTime(seconds: 1),
                reported: try MediaTime(seconds: 1.25)
            ))
        )

        let resumed = try held.resume(at: try MediaTime(seconds: 1)).get()
        XCTAssertEqual(resumed.phase, .rolling)
        XCTAssertEqual(kinds(resumed.events), [.sessionStart, .pause, .resume])
        XCTAssertEqual(resumed.events.map(\.tMediaSec.milliseconds), [0, 1000, 1000])
        XCTAssertEqual(try resumed.resume(at: try MediaTime(seconds: 1)).get(), resumed)
        XCTAssertEqual(
            resumed.resume(at: try MediaTime(seconds: 1.25)),
            .failure(.resumeWhileRolling(
                current: try MediaTime(seconds: 1),
                reported: try MediaTime(seconds: 1.25)
            ))
        )

        let sealed = try resumed.stop(at: try MediaTime(seconds: 1.5)).get()
        XCTAssertEqual(kinds(sealed.events), [.sessionStart, .pause, .resume, .sessionEnd])
        XCTAssertEqual(sealed.events.map(\.tMediaSec.milliseconds), [0, 1000, 1000, 1500])
        XCTAssertEqual(sealed.sidecarData(), sealed.sidecarData())

        let parsed = try JSONSerialization.jsonObject(with: sealed.sidecarData()) as? [String: Any]
        XCTAssertEqual(parsed?["takeId"] as? String, takeID.uuid.uuidString)
        XCTAssertEqual(parsed?["mediaPath"] as? String, "Takes/\(takeID.uuid.uuidString).mov")
        XCTAssertEqual(parsed?["script"] as? String, "say \"hi\" \\ next\nline")
        let rows = parsed?["events"] as? [[String: Any]]
        XCTAssertEqual(rows?.compactMap { $0["kind"] as? String }, [
            "session_start", "pause", "resume", "session_end",
        ])
        XCTAssertEqual(rows?.compactMap { $0["tMediaSec"] as? Double }, [0, 1, 1, 1.5])
    }

    func testStopWhileHeldOmitsTrailingResume() throws {
        let take = LiveTake.begin(id: takeID, script: ScriptText(""))
        XCTAssertEqual(take.script.text, "")
        let held = try take.pause(at: try MediaTime(seconds: 4)).get()
        XCTAssertEqual(
            held.stop(at: try MediaTime(seconds: 4.5)),
            .failure(.mediaMovedWhileHeld(
                frozen: try MediaTime(seconds: 4),
                reported: try MediaTime(seconds: 4.5)
            ))
        )
        let sealed = try held.stop(at: try MediaTime(seconds: 4)).get()
        XCTAssertEqual(kinds(sealed.events), [.sessionStart, .pause, .sessionEnd])
        XCTAssertEqual(sealed.events.map(\.tMediaSec.milliseconds), [0, 4000, 4000])
        XCTAssertEqual(
            try held.resume(at: try MediaTime(seconds: 4)).get()
                .pause(at: try MediaTime(seconds: 0.5)),
            .failure(.timeWentBackwards(
                current: try MediaTime(seconds: 4),
                reported: try MediaTime(seconds: 0.5)
            ))
        )
    }

    func testPromptLayoutMapsFractionAndDrag() throws {
        XCTAssertEqual(
            PromptLayout.offsetY(
                fraction: try PromptFraction(0.5),
                contentHeight: 1000,
                viewportHeight: 200
            ),
            350
        )
        XCTAssertEqual(
            PromptLayout.fraction(
                afterDragFrom: try PromptFraction(0.5),
                contentOffsetDelta: 80,
                contentHeight: 1000,
                viewportHeight: 200
            ),
            try PromptFraction(0.6)
        )
        XCTAssertEqual(
            PromptLayout.fraction(
                afterDragFrom: try PromptFraction(0),
                contentOffsetDelta: 0,
                contentHeight: 1000,
                viewportHeight: 200
            ),
            try PromptFraction(0)
        )
    }

    private func kinds(_ marks: [TakeMark]) -> [TakeMark.Kind] {
        marks.map(\.kind)
    }
}
