import NekularityKit
import SwiftUI

/// Renders canonical interface text through the existing SwiftUI component
/// renderer. The resolved tree is derived in memory and is never persisted.
struct TideInterfaceRenderer: View {
    let text: TideInterfaceText
    var interactive = true
    var actions = TidePageActions()

    var body: some View {
        TidePageRenderer(document: text.resolvedDocument(), interactive: interactive,
                         actions: actions)
            .id(text)
    }
}
