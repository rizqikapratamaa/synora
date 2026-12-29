import AppKit
import SwiftUI

/// Messages of the open chat. It reads the conversation, which changes when a message is added
/// or finished, but never the text being streamed. Only `ChatMessageBody` reads that.
struct ChatTranscriptView: View {
    let container: AppContainer
    let viewModel: ChatViewModel
    let onEdit: (ChatMessage) -> Void

    @State private var follow = TranscriptFollowState()
    @State private var showsJumpButton = false

    private static let bottomID = "transcript-bottom"

    var body: some View {
        let messages = viewModel.activeConversation.messages
        GeometryReader { viewport in
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: SynoraTokens.Spacing.sm) {
                        ForEach(messages) { message in
                            ChatMessageRow(
                                message: message,
                                reply: viewModel.streamingReply?.messageID == message.id ? viewModel.streamingReply : nil,
                                isLast: message.id == messages.last?.id,
                                canChange: !viewModel.isGenerating,
                                container: container,
                                viewModel: viewModel,
                                onEdit: onEdit
                            )
                            .equatable()
                            .synoraTransition(.rise)
                        }
                        Color.clear
                            .frame(height: SynoraTokens.Size.hairline)
                            .id(Self.bottomID)
                    }
                    .frame(maxWidth: SynoraTokens.Size.readingWidth)
                    .padding(.horizontal, SynoraTokens.Spacing.xxl)
                    .padding(.top, SynoraTokens.Spacing.xl)
                    .frame(maxWidth: .infinity, minHeight: viewport.size.height, alignment: .top)
                    .synoraAnimation(.standard, value: messages.count)
                    .background {
                        GeometryReader { content in
                            Color.clear.onChange(of: content.frame(in: .named("transcript"))) { _, frame in
                                contentMoved(to: frame, viewportHeight: viewport.size.height, proxy: proxy)
                            }
                        }
                    }
                    .background {
                        ReaderScrollObserver { distance in
                            follow.readerScrolled(distanceFromEnd: distance)
                            updateJumpButton(viewportHeight: viewport.size.height)
                        }
                        .accessibilityHidden(true)
                    }
                }
                .coordinateSpace(name: "transcript")
                .defaultScrollAnchor(.bottom)
                .onChange(of: messages.count) { old, new in
                    // Sending a message always brings the reader back to the end.
                    guard new > old else { return }
                    follow.isFollowing = true
                    scrollToEnd(proxy)
                }
                .onChange(of: viewModel.isGenerating) { _, isGenerating in
                    // The finished message gains its actions, so settle at the end once more.
                    guard !isGenerating, follow.isFollowing else { return }
                    Task { scrollToEnd(proxy) }
                }
                .overlay(alignment: .bottom) {
                    if showsJumpButton {
                        jumpButton(proxy)
                            .synoraTransition(.rise)
                    }
                }
                .synoraAnimation(.standard, value: showsJumpButton)
            }
        }
        // A fresh scroll view per chat, so opening one lands at its end without animating rows in.
        .id(viewModel.activeConversationID)
        .accessibilityLabel("Messages")
    }

    private func contentMoved(to frame: CGRect, viewportHeight: CGFloat, proxy: ScrollViewProxy) {
        let grew = follow.contentMoved(contentHeight: frame.height, distanceFromEnd: frame.maxY - viewportHeight)
        if grew && follow.isFollowing && viewModel.isGenerating {
            scrollToEnd(proxy)
        }
        updateJumpButton(viewportHeight: viewportHeight)
    }

    private func updateJumpButton(viewportHeight: CGFloat) {
        let shouldShow = !follow.isFollowing && follow.distanceFromEnd > viewportHeight / 4
        if shouldShow != showsJumpButton { showsJumpButton = shouldShow }
    }

    /// Not animated while following. Each update adds a line at most, and an animation that is
    /// still running when the next one arrives leaves the newest text off screen.
    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        proxy.scrollTo(Self.bottomID, anchor: .bottom)
    }

    private func jumpButton(_ proxy: ScrollViewProxy) -> some View {
        SynoraIconButton(systemImage: "arrow.down", label: "Jump to latest message") {
            follow.isFollowing = true
            showsJumpButton = false
            withSynoraAnimation { scrollToEnd(proxy) }
        }
        .background(Circle().fill(SynoraTokens.Colors.elevatedSurface))
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(SynoraTokens.Colors.border, lineWidth: SynoraTokens.Size.hairline).allowsHitTesting(false))
        .synoraElevation(.floating)
        .padding(.bottom, SynoraTokens.Spacing.md)
    }
}

/// Decides whether the transcript keeps up with a growing reply. A plain class, so tracking
/// does not redraw anything.
///
/// Only a real scroll by the reader changes the decision. Positions alone cannot, because the
/// lazy stack revises its estimated height while text streams, which also moves the content.
@MainActor
final class TranscriptFollowState {
    var isFollowing = true
    private(set) var distanceFromEnd: CGFloat = 0
    private var contentHeight: CGFloat = 0

    private static let endTolerance: CGFloat = 24

    /// Records a layout change and returns true when the content became taller.
    func contentMoved(contentHeight height: CGFloat, distanceFromEnd distance: CGFloat) -> Bool {
        defer { contentHeight = height }
        distanceFromEnd = max(0, distance)
        return height > contentHeight + 0.5
    }

    /// Scrolling up stops following, and returning to the end resumes it.
    func readerScrolled(distanceFromEnd distance: CGFloat) {
        distanceFromEnd = max(0, distance)
        isFollowing = distanceFromEnd <= Self.endTolerance
    }
}

/// Reports scrolling done by a person. AppKit does not post this for programmatic scrolling.
private struct ReaderScrollObserver: NSViewRepresentable {
    let onScroll: (CGFloat) -> Void

    func makeNSView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.onScroll = onScroll
        return view
    }

    func updateNSView(_ view: ObserverView, context: Context) {
        view.onScroll = onScroll
    }

    final class ObserverView: NSView {
        var onScroll: ((CGFloat) -> Void)?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard window != nil, let scrollView = enclosingScrollView else { return }
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(didScroll),
                name: NSScrollView.didLiveScrollNotification,
                object: scrollView
            )
        }

        @objc private func didScroll(_ notification: Notification) {
            guard let scrollView = notification.object as? NSScrollView, let document = scrollView.documentView else { return }
            let visible = scrollView.documentVisibleRect
            onScroll?(document.isFlipped ? document.bounds.maxY - visible.maxY : visible.minY - document.bounds.minY)
        }
    }
}
