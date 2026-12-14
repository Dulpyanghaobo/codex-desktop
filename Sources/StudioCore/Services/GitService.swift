import Foundation

public struct GitChange: Identifiable, Hashable, Sendable {
    public let path: String
    public let index: Character
    public let working: Character
    public var id: String { path }
    public var untracked: Bool { index == "?" }
    public var staged: Bool { index != " " && !untracked }
    public var unstaged: Bool { working != " " }
    public var privateFile: Bool { path.split(separator: "/").contains { ProjectScope.isPrivate(String($0)) } }
}

public struct GitWorktree: Identifiable, Hashable, Sendable {
    public var id: String { root.path }
    public let root: URL
    public let branch: String
}

public struct GitStatus: Equatable, Sendable {
    public var branch = ""
    public var files: [GitChange] = []
    public var hasCommit = true

    init(_ raw: String) throws {
        for row in raw.split(separator: "\0") {
            if row.hasPrefix("## ") {
                let header = String(row.dropFirst(3))
                if header.hasPrefix("No commits yet on ") {
                    branch = String(header.dropFirst("No commits yet on ".count))
                    hasCommit = false
                } else if header.hasPrefix("HEAD (") { branch = "HEAD" }
                else { branch = header.components(separatedBy: "...").first ?? header }
            } else if row.count > 3 {
                files.append(.init(path: String(row.dropFirst(3)), index: row.first!, working: row.dropFirst().first!))
            }
        }
        guard !branch.isEmpty else { throw StudioError("无法识别 Git 状态。") }
    }
}

/// All arguments are passed directly to git. No interactive prompts, external diffs, hooks,
/// textconv commands, parent-repository discovery, or implicit partial-clone downloads.
public struct GitService: Sendable {
    public let root: URL
    public init(root: URL) { self.root = root }

    public func status() async throws -> GitStatus {
        try GitStatus(await run(["status", "--porcelain=v1", "--branch", "-z", "--no-renames",
                                 "--untracked-files=all", "--ignore-submodules=all"]))
    }

    public func diff(_ file: GitChange, staged: Bool) async throws -> String {
        guard !file.privateFile, !file.path.hasPrefix("/"), !file.path.split(separator: "/").contains("..") else {
            throw StudioError("已跳过私有文件或项目外路径。")
        }
        let path = root.appendingPathComponent(file.path)
        if FileManager.default.fileExists(atPath: path.path) {
            _ = try ProjectScope.relative(path, in: root)
        }
        var args = ["diff", "--no-ext-diff", "--no-textconv", "--no-color", "--no-renames", "--unified=4"]
        if file.untracked {
            let resource = try path.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey])
            guard resource.isRegularFile == true && resource.isSymbolicLink != true && (resource.fileSize ?? Int.max) <= 1_048_576 else {
                throw StudioError("未跟踪文件过大或类型不适合显示差异。")
            }
            args += ["--no-index", "--", "/dev/null", file.path]
        } else {
            if staged { args.append("--cached") }
            args += ["--", file.path]
        }
        return try await run(args, allowed: file.untracked ? [0, 1] : [0], maxBytes: 512 * 1024)
    }

    public func branches() async throws -> [String] {
        let text = try await run(["for-each-ref", "--format=%(refname:strip=2)", "refs/heads"])
        return text.split(separator: "\n").map(String.init)
    }

    public func worktrees() async throws -> [GitWorktree] {
        let raw = try await run(["worktree", "list", "--porcelain", "-z"])
        return raw.components(separatedBy: "\0\0").compactMap { record in
            let fields = record.components(separatedBy: "\0")
            guard let first = fields.first, first.hasPrefix("worktree "), !fields.contains("bare") else { return nil }
            let path = String(first.dropFirst("worktree ".count))
            let branch = fields.first { $0.hasPrefix("branch refs/heads/") }.map { String($0.dropFirst("branch refs/heads/".count)) }
            return GitWorktree(root: URL(fileURLWithPath: path, isDirectory: true), branch: branch ?? "HEAD")
        }
    }

    public func switchBranch(_ name: String, create: Bool) async throws {
        try await validate(name)
        guard try await status().files.isEmpty else { throw StudioError("当前目录有未提交的更改，请使用独立 Worktree。") }
        var args = ["switch", "--no-guess", "--no-overwrite-ignore", "--no-recurse-submodules"]
        if create { args.append("-c") }
        _ = try await run(args + [name], timeout: 90, modifying: true)
    }

    public func createWorktree(branch: String, under base: URL) async throws -> URL {
        try await validate(branch)
        let status = try await status()
        guard status.hasCommit else { throw StudioError("仓库还没有提交，暂时不能创建 Worktree。") }
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let directory = try ProjectScope.directory(base)
        let target = directory.appendingPathComponent(root.lastPathComponent + "-" + UUID().uuidString.prefix(8).lowercased(), isDirectory: true)
        guard !Self.overlap(target, root) else { throw StudioError("Worktree 存储目录必须独立于当前项目。") }
        _ = try await run(["worktree", "add", "-b", branch, target.path, "HEAD"], timeout: 150, modifying: true)
        return try ProjectScope.directory(target)
    }

    public static func overlap(_ first: URL, _ second: URL) -> Bool {
        let a = (try? ProjectScope.canonical(first))?.path ?? first.standardizedFileURL.path
        let b = (try? ProjectScope.canonical(second))?.path ?? second.standardizedFileURL.path
        return a == b || a.hasPrefix(b + "/") || b.hasPrefix(a + "/")
    }

    private func validate(_ branch: String) async throws {
        guard !branch.isEmpty && !branch.hasPrefix("-") && !branch.contains("@{") && !branch.utf8.contains(0),
              branch != "HEAD" else { throw StudioError("分支名称无效。") }
        _ = try await run(["check-ref-format", "--branch", branch])
    }

    private func run(_ args: [String], allowed: Set<Int32> = [0], maxBytes: Int = 4_194_304,
                     timeout: Double = 20, modifying: Bool = false) async throws -> String {
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                do {
                    guard try ProjectScope.directory(root).path == root.path,
                          FileManager.default.fileExists(atPath: root.appendingPathComponent(".git").path) else {
                        throw StudioError("请选择包含 .git 的项目根目录。")
                    }
                    let p = Process(), out = Pipe(), err = Pipe()
                    p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
                    p.currentDirectoryURL = root
                    p.arguments = ["--no-pager", "--literal-pathspecs", "-c", "core.fsmonitor=false",
                                   "-c", "core.hooksPath=/dev/null", "-c", "color.ui=false",
                                   "-c", "submodule.recurse=false"] + args
                    p.environment = ["HOME": FileManager.default.homeDirectoryForCurrentUser.path,
                                     "PATH": "/usr/bin:/bin:/usr/sbin:/sbin:/opt/homebrew/bin:/usr/local/bin",
                                     "LC_ALL": "C", "GIT_TERMINAL_PROMPT": "0", "GIT_NO_LAZY_FETCH": "1",
                                     "GIT_ALLOW_PROTOCOL": "", "GIT_OPTIONAL_LOCKS": modifying ? "1" : "0",
                                     "GIT_CEILING_DIRECTORIES": root.deletingLastPathComponent().path]
                    p.standardInput = FileHandle.nullDevice
                    p.standardOutput = out
                    p.standardError = err
                    try p.run()
                    let timer = DispatchWorkItem {
                        if p.isRunning {
                            p.terminate()
                            DispatchQueue.global().asyncAfter(deadline: .now() + 1) {
                                if p.isRunning { _ = Darwin.kill(p.processIdentifier, SIGKILL) }
                            }
                        }
                    }
                    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
                    defer { timer.cancel() }
                    let errorOutput = BoundedReader()
                    let readers = DispatchGroup()
                    readers.enter()
                    DispatchQueue.global(qos: .utility).async {
                        errorOutput.read(err.fileHandleForReading, limit: 2048)
                        readers.leave()
                    }
                    let output = BoundedReader()
                    output.read(out.fileHandleForReading, limit: maxBytes)
                    p.waitUntilExit()
                    readers.wait()
                    guard allowed.contains(p.terminationStatus) else {
                        let reason = errorOutput.value.trimmingCharacters(in: .whitespacesAndNewlines)
                        throw StudioError(reason.isEmpty ? "Git 未完成操作（\(p.terminationStatus)）。" : reason)
                    }
                    guard !output.truncated else { throw StudioError("Git 输出过大，请在终端中查看。") }
                    done.resume(returning: output.value)
                } catch { done.resume(throwing: error) }
            }
        }
    }
}

private final class BoundedReader: @unchecked Sendable {
    // Each instance has one writer; the parent reads only after the dispatch group has joined.
    private var data = Data()
    var truncated = false
    var value: String { String(decoding: data, as: UTF8.self) }
    func read(_ handle: FileHandle, limit: Int) {
        while let part = try? handle.read(upToCount: 64 * 1024), !part.isEmpty {
            if part.count > limit - data.count { truncated = true }
            data.append(part.prefix(limit - data.count))
        }
        try? handle.close()
    }
}
