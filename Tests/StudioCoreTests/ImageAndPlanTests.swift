import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import StudioCore

final class ImageAndPlanTests: XCTestCase {
    private static func pixelData(_ type: UTType = .png) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: 7, height: 5, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    @MainActor func testRealImageCodecStreamingAndHistoryRoundTrip() async throws {
        var transcript = Transcript()
        let start: JSON = ["type": "imageGeneration", "id": "i", "status": "in_progress", "result": ""]
        transcript.receive(.init("item/started", params: ["turnId": "t", "item": start]))
        XCTAssertTrue(try XCTUnwrap(transcript.items.first).running)
        let data = try Self.pixelData()
        let final: JSON = ["type": "imageGeneration", "id": "i", "status": "completed",
                           "result": .string(data.base64EncodedString()), "revisedPrompt": "月光"]
        transcript.receive(.init("item/completed", params: ["turnId": "t", "item": final]))
        var history = Transcript()
        history.prepend([["id": "t", "items": .array([final])]])
        XCTAssertEqual(history.items, transcript.items)
        XCTAssertEqual(history.items.count, 1)
        let item = try XCTUnwrap(history.items.first)
        XCTAssertEqual(item.kind, .image)
        XCTAssertFalse(item.running)
        let source = try XCTUnwrap(item.image)
        let preview = try await source.preview(in: FileManager.default.temporaryDirectory, thread: "thread")
        XCTAssertEqual(preview.type, .png)
        XCTAssertEqual(preview.width, 7)
        XCTAssertEqual(preview.height, 5)
        XCTAssertEqual(preview.data, data)
        let reference = try await preview.referenceInput()
        XCTAssertEqual(reference["type"], "image")
        XCTAssertEqual(reference["url"].string, "data:image/png;base64," + data.base64EncodedString())
        XCTAssertEqual(source.revisedPrompt, "月光")
    }

    @MainActor func testPasteConvertsTIFFWithoutTouchingGeneralPasteboard() async throws {
        let tiff = try Self.pixelData(.tiff)
        let converted = try await GeneratedImage.pastedPreview(tiff)
        XCTAssertEqual(converted.type, .png)
        XCTAssertEqual(converted.width, 7)
        XCTAssertEqual(converted.height, 5)
        let data = try Self.pixelData()
        let unchanged = try await GeneratedImage.pastedPreview(data)
        XCTAssertEqual(unchanged.data, data)
        do {
            _ = try await GeneratedImage.pastedPreview(Data("invalid".utf8))
            XCTFail("Should reject non-image data")
        } catch { XCTAssertTrue(error is StudioError) }
    }

    func testNeverReadAnotherThreadsFilesOrFollowPrivateLinks() throws {
        let root = try ProjectScope.canonical(FileManager.default.temporaryDirectory)
            .appendingPathComponent("Somnis-Image-\(UUID().uuidString)")
        let images = root.appendingPathComponent("generated_images")
        let project = root.appendingPathComponent("project")
        let saved = images.appendingPathComponent("thread-a")
        for dir in [project, saved] { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        defer { try? FileManager.default.removeItem(at: root) }
        let file = saved.appendingPathComponent("output.png")
        let normal = project.appendingPathComponent("output.png")
        let outside = root.appendingPathComponent("unrelated.png")
        let privateFile = project.appendingPathComponent(".env.png")
        let link = saved.appendingPathComponent("alias.png")
        for f in [file, normal, privateFile, outside] { try Data().write(to: f) }
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        func validate(_ url: URL, thread: String = "thread-a") throws -> URL {
            try GeneratedImage.checkedURL(url, in: project, imageDirectory: images, thread: thread)
        }
        XCTAssertEqual(try validate(file), file)
        XCTAssertEqual(try validate(normal), normal)
        XCTAssertThrowsError(try validate(file, thread: "thread-b"))
        XCTAssertThrowsError(try validate(file, thread: "../thread-a"))
        XCTAssertThrowsError(try validate(link))
        XCTAssertThrowsError(try validate(privateFile))
        XCTAssertThrowsError(try validate(outside))
        XCTAssertThrowsError(try GeneratedImage.decode(Data([0, 1, 2]), size: 96))
    }

    @MainActor func testFileIDAndQuotaDoNotBecomeFakeImages() async throws {
        let source = GeneratedImage(["fileId": "/not/a/path.png"])
        do {
            _ = try await source.preview(in: FileManager.default.temporaryDirectory, thread: "thread")
            XCTFail("A file ID cannot be read as a file")
        } catch { XCTAssertTrue(error.localizedDescription.contains("编号")) }
        let item = TranscriptItem(turn: "t", raw: [
            "type": "imageGeneration", "id": "i", "failure": ["type": "usageLimitExceeded"]
        ], completed: true)
        XCTAssertTrue(item?.failed == true)
        XCTAssertTrue(item?.detail.contains("额度") == true)
    }

    func testRepeatedCommentaryIsHiddenOnlyForMatchingFinalInSameTurn() {
        let comment: JSON = ["id": "progress", "type": "agentMessage", "phase": "commentary", "text": "已完成"]
        let answer: JSON = ["id": "final", "type": "agentMessage", "phase": "final_answer", "text": "已完成\n\n总结"]
        var transcript = Transcript()
        transcript.prepend([["id": "t", "items": .array([comment, answer])]])
        XCTAssertEqual(transcript.items.map(\.repeatedInFinal), [true, false])
        XCTAssertEqual(transcript.items.first?.text, "已完成")
        var distinct = Transcript()
        distinct.prepend([["id": "t", "items": .array([comment])], ["id": "next", "items": .array([answer])]])
        XCTAssertEqual(distinct.items.map(\.repeatedInFinal), [false, false])
    }

    func testMarkdownTableHandlesEscapesAlignmentAndPartialRows() throws {
        let mark = "\u{60}"
        let source = "## 计时器\n|输入|输出|说明|\n|---:|:---:|:---|\n|120|\(mark)02:00\(mark)|含 \\| 与 \(mark)x|y\(mark)|\n|0|00:00|\n\n> 提醒"
        let parts = MarkdownBlock.parse(source)
        XCTAssertEqual(parts.count, 3)
        guard case .table(let table) = parts[1] else { return XCTFail("Expected a table") }
        XCTAssertEqual(table.columns, [.right, .center, .left])
        XCTAssertEqual(table.rows.count, 2)
        XCTAssertEqual(table.rows[0][2], "含 | 与 \(mark)x|y\(mark)")
        XCTAssertEqual(table.rows[1][2], "")
        XCTAssertEqual(parts.last, .quote("提醒"))
        XCTAssertEqual(MarkdownBlock.parse("a | b\nX | Y"), [.paragraph("a | b\nX | Y", 0)])
        XCTAssertEqual(MarkdownBlock.parse("~~~sh\nx | y\n--|--\n~~~"), [.code("sh", "x | y\n--|--")])
    }
}
