import SwiftUI
import StudioCore
import AVKit
import ImageIO
import WebKit

struct ProjectBrowser: View {
    @Environment(StudioStore.self) private var studio
    @Bindable var session: ChatSession
    private var root: URL { session.root }
    @State private var enlarged: ProjectEntry?
    @State private var hidden = false
    @State private var folders = Set<String>()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 5) {
                if let file = session.previewFile {
                    IconAction(icon: "chevron.left", title: "返回文件树") { session.previewFile = nil }
                    Text(file.name).font(.callout.weight(.medium)).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    IconAction(icon: "paperclip", title: "添加到输入框") { studio.attach([file.url], to: session) }
                        .disabled(session.starting || session.attachments.contains(file.url))
                    IconAction(icon: "arrow.up.left.and.arrow.down.right", title: "放大预览") { enlarged = file }
                    IconAction(icon: "folder", title: "在 Finder 中显示") {
                        NSWorkspace.shared.activateFileViewerSelecting([file.url])
                    }
                } else {
                    Text(root.lastPathComponent).font(.callout.weight(.medium)).lineLimit(1)
                    Spacer()
                    IconAction(icon: hidden ? "eye.slash" : "eye", title: hidden ? "隐藏点文件" : "显示点文件") { hidden.toggle() }
                }
            }.padding(.horizontal, 13).frame(height: 37)
            if let selection = session.previewFile {
                PreviewPane(entry: selection, root: root, obscured: enlarged != nil).id(studio.refreshRequest)
            } else {
                ScrollView {
                    DirectoryRows(directory: root, root: root, depth: 0, showHidden: hidden, selection: $session.previewFile, expanded: $folders)
                        .padding(.horizontal, 9).padding(.bottom, 10)
                }
            }
        }
        .sheet(item: $enlarged) { file in
            VStack(spacing: 0) {
                HStack {
                    Text(file.name).font(.headline).lineLimit(1)
                    Spacer()
                    Button("完成") { enlarged = nil }.keyboardShortcut(.cancelAction)
                }.padding(14)
                Divider()
                PreviewPane(entry: file, root: root)
            }.frame(minWidth: 520, idealWidth: 860, minHeight: 360, idealHeight: 620)
        }
    }
}

private struct DirectoryRows: View {
    @Environment(StudioStore.self) private var studio
    let directory: URL
    let root: URL
    let depth: Int
    let showHidden: Bool
    @Binding var selection: ProjectEntry?
    @State private var entries: [ProjectEntry] = []
    @Binding var expanded: Set<String>
    @State private var hover: String?
    @State private var error: String?
    @State private var loading = true
    @State private var limit = 150

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 1) {
            if loading { ProgressView().controlSize(.mini).padding(.leading, 8) }
            if let error { Text(error).font(.caption).foregroundStyle(.secondary) }
            else if entries.isEmpty && !loading {
                Text("空文件夹").font(.callout).foregroundStyle(.secondary).padding(.leading, CGFloat(depth * 14 + 9))
            }
            ForEach(entries.prefix(limit)) { file in
                let opened = expanded.contains(file.id)
                Button {
                    if file.directory {
                        if opened { expanded.remove(file.id) } else { expanded.insert(file.id) }
                    } else { selection = file }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.secondary).rotationEffect(.degrees(opened ? 90 : 0))
                            .frame(width: 10).opacity(file.directory ? 1 : 0)
                        Image(systemName: symbol(file)).frame(width: 16)
                            .foregroundStyle(file.directory ? Color.accentColor : .secondary)
                        Text(file.name).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, CGFloat(min(depth, 9) * 14 + 5))
                    .padding(.trailing, 6).frame(height: 25).contentShape(Rectangle())
                    .background(.primary.opacity(hover == file.id ? 0.06 : 0), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain).onHover { hover = $0 ? file.id : nil }
                .help(file.name)
                .contextMenu {
                    if !file.directory, let session = studio.selected, session.root == root {
                        Button("添加到输入框", systemImage: "paperclip") { studio.attach([file.url], to: session) }
                            .disabled(session.starting || session.attachments.contains(file.url))
                    }
                    Button("复制相对路径") {
                        if let relative = try? ProjectScope.relative(file.url, in: root) { copyString(relative) }
                    }
                    Button("在 Finder 中显示") { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
                }
                if file.directory && opened {
                    DirectoryRows(directory: file.url, root: root, depth: depth + 1, showHidden: showHidden, selection: $selection, expanded: $expanded)
                }
            }
            if entries.count > limit { Button("显示更多文件") { limit += 150 }.buttonStyle(.link).padding(8) }
        }
        .task(id: "\(showHidden)-\(studio.refreshRequest)") {
            defer { loading = false }
            do {
                let files = try await ProjectFiles.contents(directory, in: root, hidden: showHidden)
                try Task.checkCancellation()
                entries = files
                error = nil
            } catch is CancellationError {} catch { self.error = error.localizedDescription }
        }
    }

    private func symbol(_ file: ProjectEntry) -> String {
        if file.directory { return "folder.fill" }
        switch file.kind {
        case .video: return "film"
        case .image: return "photo"
        case .html: return "globe"
        case .code: return file.url.pathExtension == "swift" ? "swift" : "doc.text"
        }
    }
}

private struct PreviewPane: View {
    let entry: ProjectEntry
    let root: URL
    var obscured = false
    @State private var text: String?
    @State private var player: AVPlayer?
    @State private var image: NSImage?
    @State private var source = false
    @State private var error: String?

    var body: some View {
        VStack(spacing: 0) {
            if let error { ContentUnavailableView(error, systemImage: "doc.questionmark") }
            else if let image {
                Image(nsImage: image).resizable().scaledToFit().padding(12).accessibilityLabel(entry.name)
            } else if let player {
                NativeMovie(player: player).frame(minHeight: 150)
                PlaybackControls(player: player)
            } else if let text {
                HStack {
                    if entry.kind == .html {
                        Picker("预览方式", selection: $source) {
                            Text("预览").tag(false)
                            Text("源码").tag(true)
                        }.labelsHidden().pickerStyle(.segmented).fixedSize()
                    } else {
                        Text(entry.url.pathExtension.uppercased()).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    Spacer()
                    CopyButton(text: text, title: "复制文件内容")
                }.padding(.horizontal, 12).padding(.vertical, 7)
                if entry.kind == .html && !source {
                    StaticWebPreview(html: text)
                    Text("静态预览 · 禁止脚本及外部资源").font(.caption).foregroundStyle(.secondary).padding(8)
                } else { SourceView(content: text) }
            } else { ProgressView().controlSize(.small) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
        .onDisappear { player?.pause() }
        .onChange(of: obscured) { _, covered in if covered { player?.pause() } }
        .task(id: entry.id) {
            do {
                let file = try ProjectFiles.validate(entry.url, in: root)
                switch entry.kind {
                case .image:
                    let data = try await ProjectFiles.data(file, in: root, limit: 48 * 1024 * 1024)
                    let bitmap = await Task.detached { () -> CGImage? in
                        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
                        let options: [CFString: Any] = [kCGImageSourceThumbnailMaxPixelSize: 2400,
                            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true]
                        return CGImageSourceCreateThumbnailAtIndex(src, 0, options as CFDictionary)
                    }.value
                    guard let bitmap else { throw StudioError("无法读取图片。") }
                    image = NSImage(cgImage: bitmap, size: .zero)
                case .video:
                    let asset = AVURLAsset(url: file, options: [AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue])
                    guard try await asset.load(.isPlayable) else { throw StudioError("无法播放此视频格式。") }
                    player = AVPlayer(playerItem: AVPlayerItem(asset: asset))
                case .code, .html: text = try await ProjectFiles.text(file, in: root)
                }
            } catch { self.error = error.localizedDescription }
        }
    }
}

private struct NativeMovie: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        // Keep the transport visible even in a narrow inspector without a hover target.
        view.controlsStyle = .none
        view.videoGravity = .resizeAspect
        view.player = player
        return view
    }
    func updateNSView(_ view: AVPlayerView, context: Context) {
        if view.player !== player { view.player = player }
    }
    static func dismantleNSView(_ view: AVPlayerView, coordinator: Void) {
        view.player?.pause()
        view.player = nil
    }
}

private struct PlaybackControls: View {
    let player: AVPlayer
    @State private var scrub: Double?
    @State private var playing = false
    @State private var muted = false
    @State private var duration: Double = 0
    @State private var lastPosition: Double = 0

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.25, paused: !playing)) { _ in
            let position = max(0, playing ? player.currentTime().seconds : lastPosition)
            let ended = duration > 0 && position >= duration - 0.01
            HStack(spacing: 9) {
                IconAction(icon: playing ? "pause.fill" : ended ? "arrow.counterclockwise" : "play.fill",
                           title: playing ? "暂停" : ended ? "重新播放" : "播放") {
                    if playing {
                        lastPosition = position
                        player.pause()
                    } else {
                        if ended { seek(0) }
                        player.play()
                    }
                }
                Slider(value: Binding(
                    get: { min(duration, scrub ?? position) },
                    set: { scrub = $0 }
                ), in: 0...max(0.001, duration), onEditingChanged: { editing in
                    if !editing, let scrub { seek(scrub); self.scrub = nil }
                }).disabled(duration <= 0).controlSize(.small).accessibilityLabel("播放进度")
                Text("\(time(scrub ?? position)) / \(time(duration))")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary).fixedSize()
                IconAction(icon: muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                           title: muted ? "取消静音" : "静音") {
                    muted.toggle()
                    player.isMuted = muted
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .task {
            if let value = try? await player.currentItem?.asset.load(.duration).seconds, value.isFinite, value > 0 {
                duration = value
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification,
                                                        object: player.currentItem)) { _ in
            lastPosition = duration
            playing = false
        }
        .onReceive(player.publisher(for: \.rate)) { rate in
            playing = rate != 0
            if !playing { lastPosition = max(0, player.currentTime().seconds) }
        }
    }

    private func seek(_ seconds: Double) {
        lastPosition = seconds
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func time(_ seconds: Double) -> String {
        guard seconds.isFinite && seconds >= 0 && seconds < 1e9 else { return "–:––" }
        return String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60)
    }
}

private struct SourceView: NSViewRepresentable {
    let content: String
    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        let view = scroll.documentView as! NSTextView
        view.isEditable = false
        view.isRichText = false
        view.isSelectable = true
        view.usesFindBar = true
        view.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        view.textContainerInset = NSSize(width: 9, height: 12)
        view.string = content
        return scroll
    }
    func updateNSView(_ nsView: NSScrollView, context: Context) {
        if let view = nsView.documentView as? NSTextView, view.string != content { view.string = content }
    }
}

/// WebKit is only used to render inert local HTML snippets. It never receives file read access.
private struct StaticWebPreview: NSViewRepresentable {
    let html: String
    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        config.defaultWebpagePreferences.allowsContentJavaScript = false
        config.preferences.javaScriptCanOpenWindowsAutomatically = false
        let browser = WKWebView(frame: .zero, configuration: config)
        browser.navigationDelegate = context.coordinator
        let policy = "default-src 'none'; img-src data:; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-src 'none'"
        browser.loadHTMLString("<!doctype html><meta http-equiv=\"Content-Security-Policy\" content=\"\(policy)\">" + html, baseURL: nil)
        return browser
    }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator: NSObject, WKNavigationDelegate {
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            action.request.url?.absoluteString == "about:blank" && action.navigationType == .other ? .allow : .cancel
        }
    }
}
