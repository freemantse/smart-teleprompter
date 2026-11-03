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

    func testCommandTitlesAndWireBytes() {
        let rows: [(SessionCommand, String, String)] = [
            (.start, "Start", "{\"command\":\"start\"}"),
            (.pause, "Pause", "{\"command\":\"pause\"}"),
            (.resume, "Resume", "{\"command\":\"resume\"}"),
            (.stop, "Stop", "{\"command\":\"stop\"}"),
        ]
        XCTAssertEqual(SessionCommand.allCases, rows.map(\.0))
        for (command, title, json) in rows {
            XCTAssertEqual(command.title, title)
            XCTAssertEqual(Wire.encode(command), Data(json.utf8))
            XCTAssertEqual(Wire.decode(Data(json.utf8)), command)
        }
        XCTAssertEqual(Wire.decode(Data("{\"command\" : \"pause\", \"extra\": true}".utf8)), .pause)
    }

    func testMalformedCommandsDecodeToNil() {
        let payloads = ["", "nope", "{}", "{\"command\":1}", "{\"command\":\"jump\"}", "[]", "null"]
        for payload in payloads {
            XCTAssertNil(Wire.decode(Data(payload.utf8)))
        }
    }

    func testUnpairedSendDoesNotAdvancePhase() {
        XCTAssertFalse(PeerDelivery.allowed(peerCount: 0))
        XCTAssertTrue(PeerDelivery.allowed(peerCount: 1))
        for phase in SessionPhase.allCases {
            for command in SessionCommand.allCases {
                let unpaired = PeerDelivery.phase(
                    phase,
                    applying: command,
                    delivered: PeerDelivery.allowed(peerCount: 0)
                )
                XCTAssertEqual(unpaired, phase)
                XCTAssertEqual(unpaired.promptRuns, phase.promptRuns)
            }
        }
        XCTAssertEqual(
            PeerDelivery.phase(.idle, applying: .start, delivered: PeerDelivery.allowed(peerCount: 1)),
            .recording
        )
        XCTAssertFalse(PeerDelivery.phase(.idle, applying: .start, delivered: false).promptRuns)
    }

    func testServiceTypeFitsMultipeer() {
        let type = SmartPrompt.serviceType
        XCTAssertEqual(type, "smartprompt")
        XCTAssertLessThanOrEqual(type.count, 15)
        XCTAssertNotNil(type.range(of: "^[a-z0-9-]+$", options: .regularExpression))
    }
}
