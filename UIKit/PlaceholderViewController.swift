import UIKit
import NekularityKit

/// One screen that the UIKit shell has not implemented yet.
///
/// It says three things and nothing more: which screen it stands in for, that it
/// is empty on purpose, and where the SwiftUI version lives. A placeholder that
/// described a feature would be a claim about work that has not happened.
final class PlaceholderViewController: ThemedViewController {
    private let screen: ShellScreen
    private let badgeLabel = UILabel()
    private let heroLabel = UILabel()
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
        badgeLabel.numberOfLines = 0
        badgeLabel.accessibilityIdentifier = "uikit.placeholder.badge"

        heroLabel.text = screen.title
        heroLabel.numberOfLines = 0
        heroLabel.accessibilityTraits = .header
        heroLabel.accessibilityIdentifier = "uikit.placeholder.title"

        bodyLabel.text = """
        这一屏还没有 UIKit 实现。P0 只搭骨架：容器、设计令牌、导航与这份屏幕清单。
        P1 起按「该屏的 UITests 在新壳全绿、与旧壳版面一致」逐屏接管。
        """
        bodyLabel.numberOfLines = 0

        sourceLabel.text = "对应实现：App/\(screen.source)\n符号：\(screen.symbol)"
        sourceLabel.numberOfLines = 0
        sourceLabel.accessibilityIdentifier = "uikit.placeholder.source"

        for element in [badgeLabel, heroLabel, bodyLabel, sourceLabel] {
            stack.addArrangedSubview(element)
        }
        stack.setCustomSpacing(Tokens.spacing * 1.5, after: heroLabel)
        stack.setCustomSpacing(Tokens.spacing * 1.5, after: bodyLabel)
    }

    override func applyPalette() {
        super.applyPalette()
        badgeLabel.font = font(.caption1)
        heroLabel.font = heroFont()
        bodyLabel.font = font(.subheadline)
        sourceLabel.font = font(.footnote)

        badgeLabel.textColor = palette.accent
        heroLabel.textColor = palette.label
        bodyLabel.textColor = palette.label
        sourceLabel.textColor = palette.secondaryLabel
    }
}
