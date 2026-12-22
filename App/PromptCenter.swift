import NekularityKit
import Observation
import SwiftUI
import WebKit

/// Answers source UI requests (dialogs, choices, text, verification) with
/// SwiftUI sheets and alerts. One request is shown at a time; later ones
/// wait their turn.
@MainActor @Observable
final class PromptCenter: SourceUI {
    enum Kind: Sendable {
        case dialog(title: String, content: String, actions: [DialogButton], reply: @MainActor (Int?) -> Void)
        case text(title: String, imageURL: String?, error: String?, reply: @MainActor (String?) -> Void)
        case choice(title: String, options: [String], initial: Int?, reply: @MainActor (Int?) -> Void)
        case verify(VerificationSession, reply: @MainActor (VerificationOutcome?) -> Void)
    }

    typealias Prompt = SourcePromptQueue<Kind>.Item
    let queue = SourcePromptQueue<Kind> { kind in
        guard case .verify(let session, let reply) = kind else { return }
        Task { @MainActor in reply(await session.run()) }
    }
    private let cookies: CookieJars
    private let userAgent: String

    init(cookies: CookieJars, userAgent: String) {
        self.cookies = cookies
        self.userAgent = userAgent
    }

    func suspendForSwitch() { queue.suspend() }
    func resumeAfterFailedSwitch() { queue.resumeAfterFailedSwitch() }

    // MARK: SourceUI

    func showMessage(_ message: String) { queue.showMessage(message) }

    func showDialog(title: String, content: String, actions: [DialogButton]) async -> Int? {
        await queue.request { .dialog(title: title, content: content, actions: actions, reply: $0) }
    }

    func askText(title: String, imageURL: String?, errorMessage: String?) async -> String? {
        await queue.request { .text(title: title, imageURL: imageURL, error: errorMessage, reply: $0) }
    }

    func askChoice(title: String, options: [String], initialIndex: Int?) async -> Int? {
        guard !options.isEmpty else { return nil }
        return await queue.request { .choice(title: title, options: options, initial: initialIndex, reply: $0) }
    }

    func open(url: URL) {
        guard queue.accepting else { return }
        UIApplication.shared.open(url)
    }

    func showLoading(id: Int64) { queue.showLoading(id: id) }
    func hideLoading(id: Int64) { queue.hideLoading(id: id) }

    func verify(_ challenge: Challenge) async -> VerificationOutcome? {
        guard queue.accepting, !Task.isCancelled else { return nil }
        let session = VerificationSession(challenge: challenge, cookies: cookies, userAgent: userAgent)
        return await queue.request(onCancel: { session.cancel() }) { .verify(session, reply: $0) }
    }
}

extension View {
    func sourcePrompts(_ center: PromptCenter) -> some View { modifier(PromptPresenter(center: center)) }
}

private struct PromptPresenter: ViewModifier {
    let center: PromptCenter
    @State private var presented: PromptCenter.Prompt?
    @State private var dismissing: UUID?

    // SwiftUI may write nil after the disappearing content has gone away.
    // Keep that entire dismissal bound to one ID, even if a reply has already
    // advanced the queue or a suspended session has been rolled back.
    private func beginDismissal(_ id: UUID) {
        guard presented?.id == id, dismissing == nil else { return }
        dismissing = id
        presented = nil
    }

    private func reconcile() {
        guard dismissing == nil else { return }
        if let presented {
            if presented.id != center.queue.current?.id { beginDismissal(presented.id) }
        } else {
            presented = center.queue.current
        }
    }

    private func dismissed(_ id: UUID?) {
        guard let id, id == dismissing || id == presented?.id else { return }
        presented = nil
        // A swipe still owns the current item. A completed reply, cancellation
        // or switch already detached it, so the ID check makes this a no-op.
        center.queue.cancel(id: id)
        dismissing = nil
        reconcile()
    }

    func body(content: Content) -> some View {
        let queue = center.queue
        let shown = presented
        let sheetID = shown?.id ?? dismissing
        let sheet = Binding<PromptCenter.Prompt?>(get: { shown }, set: { value in
            if value == nil, let shown { beginDismissal(shown.id) }
        })
        return content
            .overlay(alignment: .bottom) {
                if let toast = queue.toast {
                    Text(toast)
                        .font(.callout)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(.regularMaterial, in: Capsule())
                        .padding(.bottom, 24)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                        .accessibilityAddTraits(.updatesFrequently)
                }
            }
            .overlay {
                if !queue.loading.isEmpty {
                    ProgressView().controlSize(.large)
                        .padding(24).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            }
            .animation(.default, value: queue.toast)
            .onChange(of: queue.current?.id, initial: true) { _, _ in reconcile() }
            .sheet(item: sheet, onDismiss: { dismissed(sheetID) }) { prompt in
                PromptSheet(prompt: prompt, center: center)
                    .interactiveDismissDisabled(isVerify(prompt))
            }
    }

    func isVerify(_ p: PromptCenter.Prompt) -> Bool { if case .verify = p.kind { true } else { false } }
}

private struct PromptSheet: View {
    let prompt: PromptCenter.Prompt
    let center: PromptCenter
    @State private var text = ""

    var body: some View {
        NavigationStack {
            content
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("取消") { cancel() }
                    }
                }
        }
        .presentationDetents(detents)
    }

    private var detents: Set<PresentationDetent> {
        if case .verify = prompt.kind { [.large] } else { [.medium, .large] }
    }

    @ViewBuilder private var content: some View {
        switch prompt.kind {
        case .dialog(let title, let body, let actions, _):
            ScrollView {
                Text(body).frame(maxWidth: .infinity, alignment: .leading).padding()
                    .textSelection(.enabled)
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 8) {
                    ForEach(Array(actions.enumerated()), id: \.offset) { i, a in
                        Button(role: a.style == "danger" ? .destructive : nil) { reply(index: i) } label: {
                            Text(a.text).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(a.style == "filled" ? AnyButtonStyle(.borderedProminent) : AnyButtonStyle(.bordered))
                        .controlSize(.large)
                    }
                }
                .padding()
            }
        case .text(let title, let imageURL, let error, _):
            Form {
                if let imageURL, let url = URL(string: imageURL) {
                    AsyncImage(url: url) { $0.resizable().scaledToFit() } placeholder: { ProgressView() }
                        .frame(maxHeight: 120)
                }
                TextField("输入", text: $text).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .onSubmit { submitText() }
                if let error { Text(error).foregroundStyle(Design.danger).font(.footnote) }
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("确定") { submitText() } } }
        case .choice(let title, let options, let initial, _):
            List(Array(options.enumerated()), id: \.offset) { i, o in
                Button { reply(index: i) } label: {
                    HStack {
                        Text(o).foregroundStyle(.primary)
                        Spacer()
                        if i == initial { Image(systemName: "checkmark").foregroundStyle(.tint) }
                    }
                }
            }
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        case .verify(let session, _):
            WebViewContainer(webView: session.webView)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle("人机验证").navigationBarTitleDisplayMode(.inline)
        }
    }

    private func reply(index: Int) {
        switch prompt.kind {
        case .dialog(_, _, _, let r), .choice(_, _, _, let r): r(index)
        default: break
        }
    }

    private func submitText() {
        guard case .text(_, _, _, let r) = prompt.kind else { return }
        r(text)
    }

    private func cancel() { center.queue.cancel(id: prompt.id) }
}

/// Type-erased button style, so one call site can pick a style at runtime.
private struct AnyButtonStyle: PrimitiveButtonStyle {
    private let make: (Configuration) -> AnyView
    init<S: PrimitiveButtonStyle>(_ s: S) { make = { AnyView(s.makeBody(configuration: $0)) } }
    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}

private struct WebViewContainer: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
