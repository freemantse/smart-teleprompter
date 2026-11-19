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
}
