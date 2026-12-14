#!/bin/bash
# Run from an interactive Mac desktop. Never quit an already running Studio.
set -euo pipefail
cd "$(dirname "$0")/.."
source Scripts/toolchain.sh
/usr/bin/codesign --verify --deep --strict "dist/SOMNIS Studio.app"
/usr/bin/xcrun swift - <<'SWIFT'
import AppKit
import Darwin

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func launch(_ executable: String, arguments: [String] = []) -> String {
    let p = Process(), output = Pipe()
    p.executableURL = URL(fileURLWithPath: executable)
    p.arguments = arguments
    p.standardInput = FileHandle.nullDevice
    p.standardOutput = output
    do { try p.run() } catch { fail(error.localizedDescription) }
    let data = output.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    guard p.terminationStatus == 0 else { fail("运行失败 " + executable) }
    return String(decoding: data, as: UTF8.self)
}

func instances() -> [NSRunningApplication] {
    NSRunningApplication.runningApplications(withBundleIdentifier: "studio.somnis.mac")
}

func sample(_ tracked: inout Set<pid_t>) -> Set<pid_t> {
    // Read only PIDs and their parent IDs. No command arguments or environment values.
    let rows = launch("/bin/ps", arguments: ["-axo", "pid=,ppid="])
    var parents: [pid_t: pid_t] = [:]
    for row in rows.split(separator: "\n") {
        let values = row.split(whereSeparator: \.isWhitespace).compactMap { Int32($0) }
        if values.count == 2 { parents[values[0]] = values[1] }
    }
    var seen = 0
    while tracked.count != seen {
        seen = tracked.count
        for (pid, parent) in parents where tracked.contains(parent) { tracked.insert(pid) }
    }
    return tracked.intersection(parents.keys)
}

let root = FileManager.default.currentDirectoryPath
let target = root + "/dist/SOMNIS Studio.app"
guard instances().isEmpty else { fail("SOMNIS Studio 已在运行，未操作已有实例。") }
_ = launch(root + "/run.sh")
let start = Date()
var app: NSRunningApplication?
while app == nil && Date().timeIntervalSince(start) < 10 {
    app = instances().first { $0.bundleURL?.path == target && $0.isFinishedLaunching }
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
}
guard let app else { fail("正式包在 10 秒内未完成启动。") }
let pid = app.processIdentifier
var tracked = Set([pid])
let observation = Date()
while Date().timeIntervalSince(observation) < 4 {
    _ = sample(&tracked)
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15))
}
let quit = Date()
guard instances().contains(where: { $0.processIdentifier == pid && $0.bundleURL?.path == target }),
      app.terminate() else { fail("测试实例已退出或未接受正常退出请求。") }
var remaining = sample(&tracked)
while !remaining.isEmpty && Date().timeIntervalSince(quit) < 10 {
    RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
    remaining = sample(&tracked)
}
guard remaining.isEmpty else { fail("退出后仍有进程 \(remaining.sorted())，请检查。") }
guard tracked.count > 1 else { fail("没有观察到子进程，请检查 Codex CLI。") }
print("LaunchServices OK · \(tracked.count) processes observed · 0 remaining")
SWIFT
