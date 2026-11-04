import XCTest
@testable import TeleprompterCore

final class AudioRouteTests: XCTestCase {
    private let builtIn = AudioInput(name: "iPhone Microphone", port: "MicrophoneBuiltIn", kind: .builtIn)
    private let dji = AudioInput(name: "DJI Mic 2", port: "USBAudio", kind: .usb)
    private let headset = AudioInput(name: "Headset Microphone", port: "MicrophoneWired", kind: .wired)
    private let djiBluetooth = AudioInput(name: "DJI MIC MINI", port: "BluetoothHFP", kind: .bluetooth)
    private let earbuds = AudioInput(name: "Earbuds", port: "BluetoothHFP", kind: .bluetooth)

    func testPrefersAConnectedExternalMicOverTheBuiltInOne() {
        XCTAssertEqual(AudioInput.preferred([builtIn, dji]), dji)
        XCTAssertEqual(AudioInput.preferred([dji, builtIn]), dji)
        XCTAssertEqual(AudioInput.preferred([builtIn, headset, dji]), dji)
        XCTAssertEqual(AudioInput.preferred([builtIn, djiBluetooth]), djiBluetooth)
        XCTAssertEqual(AudioInput.preferred([builtIn]), builtIn)
        XCTAssertNil(AudioInput.preferred([]))
    }

    func testPrefersDJIAmongTheSameKind() {
        XCTAssertEqual(AudioInput.preferred([earbuds, djiBluetooth]), djiBluetooth)
        XCTAssertEqual(AudioInput.preferred([builtIn, earbuds]), earbuds)
    }

    func testLabelsAndFlags() {
        XCTAssertEqual(dji.label, "DJI Mic 2 · USB")
        XCTAssertTrue(dji.isExternal)
        XCTAssertTrue(dji.looksLikeDJI)
        XCTAssertTrue(djiBluetooth.looksLikeDJI)
        XCTAssertFalse(builtIn.isExternal)
        XCTAssertFalse(builtIn.looksLikeDJI)
    }

    func testTakeRecordsTheActiveInputAndEachChange() throws {
        var log = TakeLog()
        XCTAssertFalse(log.route(dji, mediaSec: 0), "nothing before Start")
        log.record(.start, mediaSec: 0)
        XCTAssertTrue(log.route(dji, mediaSec: 0))
        XCTAssertFalse(log.route(dji, mediaSec: 2), "same input is not repeated")
        XCTAssertTrue(log.route(builtIn, mediaSec: 4.0004))
        log.record(.pause, mediaSec: 5)
        XCTAssertTrue(log.route(dji, mediaSec: 50), "a change while paused lands on the pause time")
        log.record(.stop, mediaSec: 5)
        XCTAssertFalse(log.route(builtIn, mediaSec: 9), "nothing after Stop")
        XCTAssertEqual(log.audioInputs, [
            AudioInputStamp(tMediaSec: 0, input: dji),
            AudioInputStamp(tMediaSec: 4, input: builtIn),
            AudioInputStamp(tMediaSec: 5, input: dji),
        ])

        let sidecar = TakeSidecar(id: "A", script: Script("Hi."), events: log.events, audioInputs: log.audioInputs)
        let data = try sidecar.encoded()
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let inputs = try XCTUnwrap(object["audioInputs"] as? [[String: Any]])
        let first = try XCTUnwrap(inputs.first?["input"] as? [String: Any])
        XCTAssertEqual(first["name"] as? String, "DJI Mic 2")
        XCTAssertEqual(first["port"] as? String, "USBAudio")
        XCTAssertEqual(first["kind"] as? String, "usb")
        XCTAssertEqual(try TakeSidecar.decode(data), sidecar)
    }
}
