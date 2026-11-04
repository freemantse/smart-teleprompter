import XCTest
@testable import TeleprompterCore

final class SessionTests: XCTestCase {
    func testEveryCommandMapsToTheAgreedPhase() {
        let spec: [(SessionPhase, SessionCommand, SessionPhase)] = [
            (.idle, .start, .recording),
            (.idle, .pause, .idle),
            (.idle, .resume, .idle),
            (.idle, .stop, .idle),
            (.recording, .start, .recording),
            (.recording, .pause, .paused),
            (.recording, .resume, .recording),
            (.recording, .stop, .idle),
            (.paused, .start, .paused),
            (.paused, .pause, .paused),
            (.paused, .resume, .recording),
            (.paused, .stop, .idle),
        ]
        XCTAssertEqual(spec.count, SessionPhase.allCases.count * SessionCommand.allCases.count)
        for (phase, command, next) in spec {
            XCTAssertEqual(phase.apply(command), next)
        }
    }

    func testPauseFreezesThePromptAndResumeContinuesIt() {
        var phase = SessionPhase.idle
        XCTAssertFalse(phase.promptRuns)
        XCTAssertEqual(phase.label, "Idle")

        phase = phase.apply(.start)
        XCTAssertEqual(phase, .recording)
        XCTAssertTrue(phase.promptRuns)
        XCTAssertEqual(phase.label, "Recording")

        phase = phase.apply(.pause)
        XCTAssertEqual(phase, .paused)
        XCTAssertFalse(phase.promptRuns)
        XCTAssertEqual(phase.label, "Paused")

        phase = phase.apply(.resume)
        XCTAssertEqual(phase, .recording)
        XCTAssertTrue(phase.promptRuns)

        phase = phase.apply(.stop)
        XCTAssertEqual(phase, .idle)
        XCTAssertFalse(phase.promptRuns)
    }

    func testStopFromPauseEndsIdle() {
        let phase = SessionPhase.idle.apply(.start).apply(.pause).apply(.stop)
        XCTAssertEqual(phase, .idle)
        XCTAssertFalse(phase.promptRuns)
    }

    func testStartWhilePausedDoesNotResume() {
        let paused = SessionPhase.idle.apply(.start).apply(.pause)
        XCTAssertEqual(paused.apply(.start), .paused)
        XCTAssertFalse(paused.promptRuns)
    }

    func testCommandTitles() {
        XCTAssertEqual(SessionCommand.allCases, [.start, .pause, .resume, .stop])
        XCTAssertEqual(SessionCommand.allCases.map(\.title), ["Start", "Pause", "Resume", "Stop"])
    }
}
