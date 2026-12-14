import Foundation
import XCTest
@testable import StudioCore

final class GitTests: XCTestCase {
    private var base: URL!
    private var repo: URL!
    private var file: URL!

    override func setUpWithError() throws {
        base = try ProjectScope.canonical(FileManager.default.temporaryDirectory)
            .appendingPathComponent("StudioGit-\(UUID().uuidString)", isDirectory: true)
        repo = base.appendingPathComponent("项目 Alpha", isDirectory: true)
        try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
        file = repo.appendingPathComponent("开发 示例.txt")
        try "first\n".write(to: file, atomically: true, encoding: .utf8)
        try git(["init", "-q", "-b", "main"])
        try git(["add", "--", "开发 示例.txt"])
        try git(["commit", "-qm", "Initial"])
    }

    private func git(_ args: [String]) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-c", "core.hooksPath=/dev/null", "-c", "user.name=StudioTest",
                       "-c", "user.email=studio@example.invalid", "-c", "commit.gpgsign=false"] + args
        p.currentDirectoryURL = repo
        try p.run()
        p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0)
    }

    override func tearDownWithError() throws {
        if let base, base.lastPathComponent.hasPrefix("StudioGit-") { try FileManager.default.removeItem(at: base) }
    }

    func testWorkingStagedAndUntracked() async throws {
        let service = GitService(root: repo)
        try "second\n".write(to: file, atomically: true, encoding: .utf8)
        try git(["add", "--", "开发 示例.txt"])
        try "third\n".write(to: file, atomically: true, encoding: .utf8)
        try "new\n".write(to: repo.appendingPathComponent("-flag [test].txt"), atomically: true, encoding: .utf8)
        let state = try await service.status()
        XCTAssertEqual(state.branch, "main")
        XCTAssertEqual(state.files.count, 2)
        let change = try XCTUnwrap(state.files.first(where: { !$0.untracked }))
        XCTAssertTrue(change.staged && change.unstaged)
        let pending = try await service.diff(change, staged: false)
        let staged = try await service.diff(change, staged: true)
        XCTAssertTrue(pending.contains("+third"))
        XCTAssertTrue(staged.contains("+second"))
        let added = try await service.diff(try XCTUnwrap(state.files.first(where: \.untracked)), staged: false)
        XCTAssertTrue(added.contains("+new"))
    }

    func testBranchesAndIsolation() async throws {
        let service = GitService(root: repo)
        try await service.switchBranch("trial", create: true)
        try await service.switchBranch("main", create: false)
        let names = try await service.branches()
        XCTAssertEqual(names, ["main", "trial"])
        try "local change\n".write(to: file, atomically: true, encoding: .utf8)
        do { try await service.switchBranch("trial", create: false); XCTFail("dirty switch") } catch {}
        do { try await service.switchBranch("--force", create: true); XCTFail("unsafe branch") } catch {}
        let tree = try await service.createWorktree(branch: "studio/parallel", under: base.appendingPathComponent("Trees"))
        let other = tree.appendingPathComponent(file.lastPathComponent)
        XCTAssertEqual(try String(contentsOf: other, encoding: .utf8), "first\n")
        try "second task".write(to: other, atomically: true, encoding: .utf8)
        XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "local change\n")
        let worktrees = try await service.worktrees()
        XCTAssertEqual(worktrees.map(\.branch), ["main", "studio/parallel"])
        XCTAssertFalse(GitService.overlap(repo, tree))
        XCTAssertTrue(GitService.overlap(repo, file))
    }

    func testAttachmentsRevalidatedAtSendTime() throws {
        let image = repo.appendingPathComponent("sample.png")
        let small = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRZkAAAAASUVORK5CYII="))
        try small.write(to: image)
        func input() throws -> JSON { try ProjectFiles.attachmentInput(image, in: repo, acceptsImages: true) }
        XCTAssertEqual(try input(), ["type": "localImage", "path": .string(image.path)])
        XCTAssertThrowsError(try ProjectFiles.attachmentInput(image, in: repo, acceptsImages: false))
        let reference = try ProjectFiles.attachmentInput(file, in: repo, acceptsImages: false)
        XCTAssertTrue(reference["text"].string?.contains(file.lastPathComponent) == true)
        XCTAssertFalse(reference["text"].string?.contains(base.path) == true)
        let handle = try FileHandle(forWritingTo: image)
        try handle.truncate(atOffset: UInt64(ProjectFiles.imageInputLimit + 1))
        try handle.close()
        XCTAssertThrowsError(try input())
        try "plain text".write(to: image, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try input())
        let destination = repo.appendingPathComponent("other.png")
        try small.write(to: destination)
        try FileManager.default.removeItem(at: image)
        try FileManager.default.createSymbolicLink(at: image, withDestinationURL: destination)
        XCTAssertThrowsError(try input())
    }

    func testScopeDisallowsEscapes() throws {
        let outside = base.appendingPathComponent("outside")
        try "test".write(to: outside, atomically: true, encoding: .utf8)
        let link = repo.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        XCTAssertThrowsError(try ProjectScope.relative(link, in: repo))
        XCTAssertThrowsError(try ProjectFiles.linkedFile(link, in: repo))
        XCTAssertThrowsError(try ProjectScope.relative(outside, in: repo))
        XCTAssertThrowsError(try ProjectScope.relative(repo.appendingPathComponent(".git/config"), in: repo))
        XCTAssertEqual(try ProjectScope.relative(file, in: repo), file.lastPathComponent)
        XCTAssertTrue(ProjectScope.matches(FileManager.default.temporaryDirectory.path,
                                           try ProjectScope.canonical(FileManager.default.temporaryDirectory)))
    }

    func testMarkdownFileLinksAndTree() async throws {
        let nested = repo.appendingPathComponent("Sources", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: false)
        let code = nested.appendingPathComponent("Time.swift")
        try "let time = 1".write(to: code, atomically: true, encoding: .utf8)
        let env = repo.appendingPathComponent(".env.test")
        try "TEST=1".write(to: env, atomically: true, encoding: .utf8)
        let rows = try await ProjectFiles.contents(repo, in: repo, hidden: true)
        XCTAssertTrue(rows.first?.directory == true)
        XCTAssertFalse(rows.contains { $0.name == ".git" || $0.name == ".env.test" })
        XCTAssertEqual(try ProjectFiles.linkedFile(file, in: repo), file)
        for link in ["Sources/Time.swift#L42", "Sources/Time.swift:1:1", "Sources/Time.swift"] {
            XCTAssertEqual(try ProjectFiles.linkedFile(try XCTUnwrap(URL(string: link)), in: repo), code)
        }
        for link in ["../outside", "Sources/%2e%2e/bad", ".env.test", "file://external.invalid/s", "test://test", "/tmp"] {
            let url = try XCTUnwrap(URL(string: link))
            XCTAssertThrowsError(try ProjectFiles.linkedFile(url, in: repo))
        }
        let text = try await ProjectFiles.text(code, in: repo)
        XCTAssertEqual(text, "let time = 1")
        do { _ = try await ProjectFiles.data(code, in: repo, limit: 3); XCTFail("allowed oversized text") } catch {}
        try Data([0, 1, 2]).write(to: code)
        do { _ = try await ProjectFiles.text(code, in: repo); XCTFail("rendered binary as text") } catch {}
        let status = try await GitService(root: repo).status()
        let skipped = try XCTUnwrap(status.files.first { $0.path == ".env.test" })
        XCTAssertTrue(skipped.privateFile)
        do { _ = try await GitService(root: repo).diff(skipped, staged: false); XCTFail("private diff") } catch {}
    }
}
