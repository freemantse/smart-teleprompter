import XCTest
@testable import TeleprompterCore

final class WireMessageTests: XCTestCase {
    func testEveryMessageRoundTrips() throws {
        let id = TakeID(UUID(uuidString: "ABCDEFAB-CDEF-4ABC-8DEF-ABCDEFABCDEF")!)
        let messages: [WireMessage] = [
            .record(id),
            .pause,
            .resume,
            .stop,
            .writeSidecar(takeID: id, bytes: Data([0xFF, 0x00, 0xFE])),
            .ready,
            .media(try MediaTime(seconds: 1.5)),
            .failed("No front camera"),
            .sidecarWritten(id),
        ]
        for message in messages {
            let bytes = message.jsonUTF8()
            XCTAssertEqual(bytes, message.jsonUTF8())
            let decoded = try WireMessage(jsonUTF8: bytes)
            XCTAssertEqual(decoded, message)
        }
    }

    func testMalformedPayloadsThrow() {
        XCTAssertThrowsError(try WireMessage(jsonUTF8: Data()))
        XCTAssertThrowsError(try WireMessage(jsonUTF8: Data("{\"op\":\"nope\"}".utf8)))
    }
}
