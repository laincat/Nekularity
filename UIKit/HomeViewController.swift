import UIKit
import NekularityKit

/// The UIKit shell's front page.
///
/// P0 has no feature screens, so this page does the only useful thing a skeleton
/// can: it says which shell is running, shows that the kit's stores were actually
/// assembled, and opens the list of screens still owed. A placeholder that said
/// nothing but "hello" would not tell a person whether the wiring works.
final class HomeViewController: ThemedViewController {
    private let heroLabel = UILabel()
    private let subheadLabel = UILabel()
    private let bodyLabel = UILabel()
    private let factsCard = UIView()
    private let factsStack = UIStackView()
    private let catalogButton = UIButton(type: .system)
    private let footnoteLabel = UILabel()
    private var factNameLabels: [UILabel] = []
    private var factValueLabels: [UILabel] = []

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "NekularityU"
        buildLayout()
        applyPalette()
    }

    // MARK: - Layout

    private func buildLayout() {
        let scroll = UIScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.alwaysBounceVertical = true
        scroll.accessibilityIdentifier = "uikit.home.scroll"
        view.addSubview(scroll)

        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = Tokens.spacing
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)

        let margin = Tokens.pageMargin
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: margin),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: margin),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -margin),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -margin),
            stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -2 * margin),
        ])

        heroLabel.text = "UIKit 壳"
        heroLabel.numberOfLines = 0
        // A heading, not a paragraph: VoiceOver then offers "heading" navigation.
        heroLabel.accessibilityTraits = .header
        heroLabel.accessibilityIdentifier = "uikit.home.title"

        subheadLabel.text = "P0 骨架 · SwiftUI 版仍在出货"
        subheadLabel.numberOfLines = 0

        bodyLabel.text = """
        这个壳是新界面，还在往回填：导航、设计令牌与屏幕清单已经就位，每屏在 \
        P1–P5 里按「该屏的 UITests 在新壳全绿、与旧壳版面一致」逐屏接管。\
        现有 Nekularity 一行未改，两版同一套 kit。
        """
        bodyLabel.numberOfLines = 0

        factsStack.axis = .vertical
        factsStack.spacing = 8
        factsStack.translatesAutoresizingMaskIntoConstraints = false
        factsCard.translatesAutoresizingMaskIntoConstraints = false
        factsCard.addSubview(factsStack)
        let padding = Tokens.cardPadding
        NSLayoutConstraint.activate([
            factsStack.topAnchor.constraint(equalTo: factsCard.topAnchor, constant: padding),
            factsStack.leadingAnchor.constraint(equalTo: factsCard.leadingAnchor, constant: padding),
            factsStack.trailingAnchor.constraint(equalTo: factsCard.trailingAnchor, constant: -padding),
            factsStack.bottomAnchor.constraint(equalTo: factsCard.bottomAnchor, constant: -padding),
        ])
        fillFacts()

        catalogButton.addTarget(self, action: #selector(openCatalog), for: .touchUpInside)
        catalogButton.accessibilityIdentifier = "uikit.home.catalog"

        footnoteLabel.text = "\(ScreenCatalog.all.count) 屏待迁移 · Widgets 与 Live Activity 受平台限制留在 SwiftUI"
        footnoteLabel.numberOfLines = 0

        for element in [heroLabel, subheadLabel, bodyLabel, footnoteLabel] {
            // Dynamic Type: the label follows the category and re-scales the font it
            // was given, so no trait callback is needed for a type-size change.
            element.adjustsFontForContentSizeCategory = true
        }

        for element in [heroLabel, subheadLabel, bodyLabel, factsCard, catalogButton, footnoteLabel] {
            stack.addArrangedSubview(element)
        }
        stack.setCustomSpacing(Tokens.spacing * 1.5, after: factsCard)
        // Added once, here: `applyPalette()` runs again for every trait change, and a
        // constraint created there would pile up one copy per change.
        catalogButton.heightAnchor.constraint(greaterThanOrEqualToConstant: Tokens.minimumTap).isActive = true
    }

    private func fillFacts() {
        for fact in context.assembled {
            let name = UILabel()
            name.text = fact.name
            name.adjustsFontForContentSizeCategory = true
            name.setContentHuggingPriority(.required, for: .horizontal)
            name.setContentCompressionResistancePriority(.required, for: .horizontal)

            let value = UILabel()
            value.text = fact.detail
            value.textAlignment = .right
            value.numberOfLines = 0
            value.adjustsFontForContentSizeCategory = true
            factValueLabels.append(value)

            let row = UIStackView(arrangedSubviews: [name, value])
            row.axis = .horizontal
            row.spacing = 12
            row.alignment = .firstBaseline
            row.accessibilityIdentifier = "uikit.home.fact.\(fact.name)"
            factsStack.addArrangedSubview(row)
            // The name column is the label voice, the value the reading one; both
            // are coloured in `applyPalette()`.
            factNameLabels.append(name)
        }
    }

    // MARK: - Tokens

    override func applyPalette() {
        super.applyPalette()
        // Fonts come back from the tokens too: Dynamic Type moves them, so they
        // belong with the colours rather than in `viewDidLoad()`.
        heroLabel.font = heroFont()
        subheadLabel.font = font(.headline)
        bodyLabel.font = font(.subheadline)
        footnoteLabel.font = font(.footnote)

        heroLabel.textColor = palette.label
        subheadLabel.textColor = palette.secondaryLabel
        bodyLabel.textColor = palette.label
        footnoteLabel.textColor = palette.secondaryLabel
        for label in factNameLabels { label.font = font(.footnote); label.textColor = palette.secondaryLabel }
        for label in factValueLabels { label.font = font(.subheadline); label.textColor = palette.label }

        factsCard.backgroundColor = palette.card
        factsCard.layer.cornerRadius = palette.cardRadius
        factsCard.layer.cornerCurve = .continuous
        // No hairline border: a `borderColor` is a CGColor, which is a snapshot and
        // would keep the old separator colour after a light/dark switch, while the
        // card's own background is a dynamic colour that adapts by itself. The
        // surface contrast is what makes it read as a card.

        var configuration = UIButton.Configuration.filled()
        configuration.title = "屏幕清单（\(ScreenCatalog.all.count) 屏）"
        configuration.baseBackgroundColor = palette.accent
        configuration.baseForegroundColor = palette.onAccent
        configuration.cornerStyle = .capsule
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 20, bottom: 12, trailing: 20)
        catalogButton.configuration = configuration
        catalogButton.titleLabel?.adjustsFontForContentSizeCategory = true
    }

    // MARK: - Navigation

    @objc private func openCatalog() {
        show(ScreenCatalogViewController(context: context), sender: self)
    }
}
