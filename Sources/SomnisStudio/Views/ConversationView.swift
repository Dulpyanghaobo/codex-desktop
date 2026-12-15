import SwiftUI
import StudioCore

struct ConversationView: View {
    @Environment(StudioStore.self) private var studio
    @Bindable var session: ChatSession
    @State private var follow = true
    @State private var farFromBottom = false

    private var empty: Bool { session.threadID == nil && !session.active && session.goal == nil }

    var body: some View {
        VStack(spacing: 0) {
            if empty {
                Spacer(minLength: 10)
                NewTaskHeader(session: session).padding(.bottom, 23)
            } else {
                timeline
            }
            VStack(spacing: 12) {
                if let goal = session.goal { GoalSummary(session: session, goal: goal) }
                if let error = session.error {
                    ProblemBanner(message: error, action: session.loaded ? "关闭" : "重试") {
                        session.error = nil
                        if !session.loaded { Task { await studio.loadHistory(session) } }
                    }
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                } else if studio.models.isEmpty, let error = studio.modelError {
                    ProblemBanner(message: error, action: "刷新模型") { Task { await studio.refreshModels() } }
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                }
                if let approval = session.approvals.first {
                    ApprovalView(session: session, request: approval).id(approval.id)
                }
                Composer(session: session)
            }
            .frame(maxWidth: empty ? 736 : 830)
            .padding(.horizontal, 23).padding(.bottom, empty ? 0 : 20)
            .zIndex(1)
            if empty {
                QuickActions(session: session).padding(.top, 16)
                Spacer(minLength: 12)
                Spacer().frame(height: 65)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var timeline: some View {
        ScrollViewReader { proxy in
            GeometryReader { geometry in
                let followThreshold = geometry.size.height + 75
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 16) {
                        if session.loading { ProgressView().controlSize(.small).frame(maxWidth: .infinity) }
                        else if session.nextCursor != nil {
                            Button("载入更早的消息") {
                                follow = false
                                let anchor = session.transcript.items.first?.id
                                Task {
                                    await studio.loadHistory(session, older: true)
                                    if let anchor { proxy.scrollTo(anchor, anchor: .top) }
                                }
                            }.buttonStyle(.link).frame(maxWidth: .infinity)
                        }
                        ForEach(session.transcript.items) { item in
                            MessageView(item: item).equatable()
                        }
                        if !session.pendingText.isEmpty { UserText(text: session.pendingText) }
                        if session.active || session.goal?.active == true {
                            HStack(spacing: 8) {
                                if session.approvals.isEmpty { ProgressView().controlSize(.small) }
                                else { Image(systemName: "hand.raised").foregroundStyle(.orange) }
                                Text(session.status)
                                if let start = session.activeSince { Text(start, style: .timer).monospacedDigit() }
                            }.font(.callout).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.top, 24)
                    .frame(maxWidth: 820)
                    .padding(.horizontal, 30)
                    .frame(maxWidth: .infinity)
                    // A non-lazy target remains addressable even for long histories.
                    Color.clear.frame(height: 18)
                        .onGeometryChange(for: Bool.self) { geo in
                            geo.frame(in: .named("timeline")).maxY > followThreshold
                        } action: { far in
                            farFromBottom = far
                            if !far { follow = true }
                        }
                        .id("end")
                }
                .clipped()
                .coordinateSpace(name: "timeline")
                .background(ScrollIntent { goingUp in
                    if goingUp { follow = false }
                    else if !farFromBottom { follow = true }
                })
                .overlay(alignment: .bottom) {
                    if !follow && farFromBottom {
                        Button {
                            follow = true
                            proxy.scrollTo("end", anchor: .bottom)
                        } label: { Image(systemName: "arrow.down").frame(width: 24, height: 24) }
                            .buttonStyle(.bordered).buttonBorderShape(.circle).padding(.bottom, 9)
                            .accessibilityLabel("回到最新消息")
                    }
                }
                .onChange(of: session.transcript.revision, initial: true) { _, _ in
                    if follow { proxy.scrollTo("end", anchor: .bottom) }
                }
                .task(id: TailLayout(size: geometry.size, count: session.transcript.items.count,
                                     loading: session.loading, active: session.active)) {
                    // LazyVStack's estimates change after wrapping Markdown and resizing
                    // the inspector. Re-anchor after the layout pass, unless the reader scrolled.
                    guard follow else { return }
                    do { try await Task.sleep(for: .milliseconds(85)) } catch { return }
                    if follow { proxy.scrollTo("end", anchor: .bottom) }
                }
                .onChange(of: session.starting) { _, active in
                    if active { follow = true; proxy.scrollTo("end", anchor: .bottom) }
                }
            }
        }
    }
}

private struct TailLayout: Equatable {
    let size: CGSize
    let count: Int
    let loading: Bool
    let active: Bool
}

private struct ScrollIntent: NSViewRepresentable {
    let handler: (Bool) -> Void
    init(_ handler: @escaping (Bool) -> Void) { self.handler = handler }
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.observer = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak view] event in
            if let view, view.window === event.window, event.scrollingDeltaY != 0,
               view.bounds.contains(view.convert(event.locationInWindow, from: nil)) {
                handler(event.scrollingDeltaY > 0)
            }
            return event
        }
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator {
        var observer: Any?
        deinit { if let observer { NSEvent.removeMonitor(observer) } }
    }
}
