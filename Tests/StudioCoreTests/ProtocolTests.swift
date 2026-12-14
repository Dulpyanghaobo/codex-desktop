import XCTest
@testable import StudioCore

final class ProtocolTests: XCTestCase {
    func testEverySplit() throws {
        let data = Data("{\"id\":32,\"text\":\"你好🌘\"}\r\n\n{\"id\":\"32\"}\n".utf8)
        for cut in 0...data.count {
            var framer = JSONLines()
            var frames: [JSON] = []
            try framer.append(data.prefix(cut)) { frames.append($0) }
            try framer.append(data.dropFirst(cut)) { frames.append($0) }
            XCTAssertEqual(frames, [["id": 32, "text": "你好🌘"], ["id": "32"]])
            XCTAssertTrue(framer.isEmpty)
        }
    }

    func testRejectCorruptAndLargeFrames() {
        var framer = JSONLines(maxBytes: 5)
        XCTAssertThrowsError(try framer.append(Data("123456".utf8)) { _ in })
        XCTAssertThrowsError(try framer.append(Data("oops\n".utf8)) { _ in })
    }
}
