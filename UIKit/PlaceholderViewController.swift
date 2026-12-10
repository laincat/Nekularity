import UIKit
import NekularityKit

/// One screen that the UIKit shell has not implemented yet.
///
/// It says three things and nothing more: that this screen is empty on purpose,
/// what P0 did instead, and where the SwiftUI version lives. A placeholder that
/// described a feature would be a claim about work that has not happened.
///
/// The screen's own name is the navigation title, not a second heading underneath
/// it: two identical words on one page read as a bug.
final class PlaceholderViewController: ThemedViewController {
    private let screen: ShellScreen
    private let badgeLabel = UILabel()
    private let headingLabel = UILabel()
    private let bodyLabel = UILabel()
    private let sourceLabel = UILabel()

    init(context: AppContext, screen: ShellScreen) {
        self.screen = screen
        super.init(context: context)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = screen.title
        buildLayout()
        applyPalette()
    }

    private func buildLayout() {
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = Tokens.spacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)

        let margin = Tokens.pageMargin
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: margin),
            stack.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: margin),
            stack.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -margin),
        ])

        badgeLabel.text = "P0 · 空壳"
        badgeLabel.accessibilityIdentifier = "uikit.placeholder.badge"

        headingLabel.text = "还没有 UIKit 实现"
        headingLabel.accessibilityTraits = .header
        headingLabel.accessibilityIdentifier = "uikit.placeholder.title"

        bodyLabel.text = """
        这一屏在 UIKit 里还是空的。P0 只搭骨架：容器、设计令牌、导航与这份屏幕清单；
        P1 起按「该屏的 UITests 在新壳全绿、与旧壳版面一致」逐屏接管。
        """
        // The file it replaces is what makes this page useful rather than decorative.
        sourceLabel.text = "对应实现：App/\(screen.source)\n符号：\(screen.symbol)"
        sourceLabel.accessibilityIdentifier = "uikit.placeholder.source"

        for label in [badgeLabel, headingLabel, bodyLabel, sourceLabel] {
            label.numberOfLines = 0
            // Dynamic Type: the label tracks the category and re-scales the font it
            // was given, which is why nothing here needs a trait callback.
            label.adjustsFontForContentSizeCategory = true
            stack.addArrangedSubview(label)
        }
        stack.setCustomSpacing(Tokens.spacing * 1.5, after: headingLabel)
        stack.setCustomSpacing(Tokens.spacing * 1.5, after: bodyLabel)
    }

    override func applyPalette() {
        super.applyPalette()
        badgeLabel.font = font(.caption1)
        headingLabel.font = Tokens.sectionTitle(compatibleWith: traitCollection)
        bodyLabel.font = font(.subheadline)
        sourceLabel.font = font(.footnote)

        badgeLabel.textColor = palette.accent
        headingLabel.textColor = palette.label
        bodyLabel.textColor = palette.label
        sourceLabel.textColor = palette.secondaryLabel
    }
}
