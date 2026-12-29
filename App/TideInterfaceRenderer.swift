import NekularityKit
import SwiftUI

/// Renders canonical interface text through the existing SwiftUI component
/// renderer. The resolved tree is derived in memory and is never persisted.
struct TideInterfaceRenderer: View {
    let text: TideInterfaceText
    var interactive = true
    var actions = TidePageActions()
    // The applied-page host owns the Studio presentation; the renderer only lays out its control.
    var openEditor: (() -> Void)? = nil
    var nativeOfficialHome = false
    @Environment(TideInterfaceStore.self) private var store: TideInterfaceStore?

    /// The sandbox runner for this text. Preview mode (`interactive == false`)
    /// never executes scripts or touches authorizations; applied mode exposes
    /// only bridges authorized for this exact content.
    private var runner: ((String, [String], String?) -> TideScriptSandbox.Outcome)? {
        guard TideRenderPolicy(interactive: interactive).allowsScripts, let store else { return nil }
        let sandbox = TideScriptSandbox(timeout: 0.25)
        return { source, bridges, nodeID in
            let authorized = nodeID.map { store.authorizedBridges(for: text, nodeID: $0) }
                ?? store.authorizedBridges(for: text)
            do {
                let value = try sandbox.run(source: source,
                                            authorizedBridges: authorized,
                                            bridges: bridges.map { TideScriptSandbox.Bridge(name: $0, value: nil) })
                return .value(value)
            } catch {
                return .refused(TideInterfaceCodec.readable(error))
            }
        }
    }

    private var authorizationSignature: [TideAuthorizationRecord] {
        store?.authorization.records(for: text) ?? []
    }

    var body: some View {
        let diagnostics = store?.pendingDiagnostics(text) ?? []
        GeometryReader { viewport in
            VStack(spacing: 0) {
                if !diagnostics.isEmpty {
                    HStack(alignment: .top, spacing: 0) {
                        // Keep short messages at their measured height. Longer messages
                        // can scroll without taking over the page's separate viewport.
                        diagnosticBanner(diagnostics, maxHeight: viewport.size.height / 3)
                        if let openEditor { editorButton(openEditor) }
                    }
                    .layoutPriority(1)
                }
                TidePageRenderer(document: text.resolvedDocument(), interactive: interactive,
                                 actions: actions, scriptRunner: runner,
                                 nativeOfficialHome: interactive && nativeOfficialHome)
                    .id(text)
                    .id(authorizationSignature)
            }
            .overlay(alignment: .topTrailing) {
                if diagnostics.isEmpty, !nativeOfficialHome, let openEditor { editorButton(openEditor) }
            }
        }
    }

    private func diagnosticBanner(_ diagnostics: [TideDiagnostic], maxHeight: CGFloat) -> some View {
        let messages = VStack(alignment: .leading, spacing: 4) {
            ForEach(diagnostics) { diagnostic in
                Text(diagnostic.message)
                    .font(.caption2)
                    .foregroundStyle(.white)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)

        let label = Text(verbatim: diagnostics.map(\.message).joined(separator: "\n"))
        return ViewThatFits(in: .vertical) {
            messages.fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label)
                .accessibilityIdentifier("interface.degraded")
            // Label the scroll view itself, instead of grouping it into a
            // replacement element. The same text need not be announced twice.
            ScrollView(.vertical) { messages.accessibilityHidden(true) }
                .accessibilityLabel(label)
                .accessibilityIdentifier("interface.degraded")
        }
        .frame(maxHeight: max(0, maxHeight - 16))
        .background(Color.red.opacity(0.88), in: RoundedRectangle(cornerRadius: 10))
        .padding(8)
    }

    private func editorButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "slider.horizontal.3")
                .font(.callout.weight(.semibold))
                .frame(width: 44, height: 44)
                .background(.ultraThinMaterial, in: Circle())
        }
        .padding(.trailing, 12)
        .padding(.top, 6)
        .accessibilityLabel("编辑界面")
        .accessibilityIdentifier("interface.openStudio")
    }
}
