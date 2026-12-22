import NekularityKit
import SwiftUI

/// Renders canonical interface text through the existing SwiftUI component
/// renderer. The resolved tree is derived in memory and is never persisted.
struct TideInterfaceRenderer: View {
    let text: TideInterfaceText
    var interactive = true
    var actions = TidePageActions()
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
        ZStack(alignment: .top) {
            TidePageRenderer(document: text.resolvedDocument(), interactive: interactive,
                             actions: actions, scriptRunner: runner)
                .id(text)
                .id(authorizationSignature)
            if let store {
                let diagnostics = store.pendingDiagnostics(text)
                if !diagnostics.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(diagnostics) { diagnostic in
                            Text(diagnostic.message)
                                .font(.caption2)
                                .foregroundStyle(.white)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.88), in: RoundedRectangle(cornerRadius: 10))
                    .padding(8)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("interface.degraded")
                }
            }
        }
    }
}
