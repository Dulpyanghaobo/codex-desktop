import SwiftUI
import StudioCore

struct GeneratedImageView: View {
    @Environment(StudioStore.self) private var studio
    let item: TranscriptItem
    @State private var preview: GeneratedImage.Preview?
    @State private var error: String?
    @State private var enlarged = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if item.running {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Codex 正在生成图片…").foregroundStyle(.secondary)
                }.padding(.vertical, 10)
            } else if item.failed {
                Label(item.detail.isEmpty ? "图片生成未完成" : item.detail, systemImage: "photo.badge.exclamationmark")
                    .foregroundStyle(.secondary)
            } else if let preview {
                Button { enlarged = true } label: {
                    Image(decorative: preview.thumbnail, scale: 2)
                        .resizable().aspectRatio(contentMode: .fit)
                        .frame(maxWidth: 470, maxHeight: 350, alignment: .leading)
                        .clipShape(RoundedRectangle(cornerRadius: 13))
                }.buttonStyle(.plain).help("放大查看").accessibilityLabel("查看生成的图片")
                HStack(spacing: 9) {
                    Text("\(preview.width.formatted(.number.grouping(.never))) × \(preview.height.formatted(.number.grouping(.never)))")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    IconAction(icon: "arrow.up.left.and.arrow.down.right", title: "放大查看") { enlarged = true }
                    IconAction(icon: copied ? "checkmark" : "doc.on.doc", title: copied ? "已复制" : "复制图片") { copy(preview) }
                    IconAction(icon: "square.and.arrow.down", title: "存储原图…") { save(preview) }
                    Button("用作参考图", systemImage: "photo.badge.plus") {
                        guard let session = studio.selected else { return }
                        guard session.attachments.count < 12 else { session.error = "每次最多添加 12 个附件。"; return }
                        guard preview.data.count <= ProjectFiles.imageInputLimit else {
                            session.error = "图片超过 20 MiB，请存储后缩小再添加。"
                            return
                        }
                        session.referenceImage = preview
                        studio.perform(.image, in: session)
                    }.disabled(studio.selected?.starting == true || studio.selected?.preparingImage == true ||
                               !studio.features.images).controlSize(.small)
                }.foregroundStyle(.secondary)
                .sheet(isPresented: $enlarged) {
                    ImageViewer(preview: preview, save: { save(preview) })
                }
            } else if let error {
                Label(error, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.secondary)
                Button("再次载入") { Task { await load() } }.buttonStyle(.link)
            } else {
                ProgressView("读取图片…").controlSize(.small)
            }
        }
        .task(id: item.status) { await load() }
    }

    private func load() async {
        guard !item.running, !item.failed, preview == nil, let source = item.image,
              let session = studio.selected, let thread = session.threadID else { return }
        error = nil
        do {
            let value = try await source.preview(in: session.root, thread: thread)
            if !Task.isCancelled { preview = value }
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }

    private func copy(_ image: GeneratedImage.Preview) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        copied = pasteboard.setData(image.data, forType: NSPasteboard.PasteboardType(image.type.identifier))
        Task { try? await Task.sleep(for: .seconds(1.3)); copied = false }
    }

    private func save(_ image: GeneratedImage.Preview) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [image.type]
        panel.nameFieldStringValue = "Codex-" + item.itemID.suffix(8) + "." + (image.type.preferredFilenameExtension ?? "png")
        panel.directoryURL = studio.selected?.root
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            do {
                try await Task.detached { try image.data.write(to: url, options: .atomic) }.value
                studio.refreshRequest += 1
            } catch { studio.banner = "未能存储图片。\(error.localizedDescription)" }
        }
    }
}

private struct ImageViewer: View {
    @Environment(\.dismiss) private var dismiss
    let preview: GeneratedImage.Preview
    let save: () -> Void
    @State private var scale: CGFloat = 1

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Label("生成图片", systemImage: "photo").font(.headline)
                Spacer()
                Slider(value: $scale, in: 1...4).frame(width: 120).accessibilityLabel("缩放")
                Button("存储原图…", action: save)
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            GeometryReader { geo in
                ScrollView([.horizontal, .vertical]) {
                    Image(nsImage: NSImage(data: preview.data) ?? NSImage(cgImage: preview.thumbnail, size: .zero))
                        .resizable().scaledToFit()
                        .frame(width: geo.size.width * scale, height: geo.size.height * scale)
                        .accessibilityLabel("Codex 生成的图片")
                }
            }
        }.padding(17).frame(width: 724, height: 480)
    }
}
