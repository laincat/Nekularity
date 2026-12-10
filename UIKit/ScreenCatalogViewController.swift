import UIKit
import NekularityKit

/// The list of screens the UIKit shell still owes, one row per screen.
///
/// It is the migration's checklist made tappable: each row opens the placeholder
/// that names the SwiftUI file it will replace. As screens land in P1–P5 a row is
/// either crossed off or, better, stops being a placeholder; the list is where
/// that progress is visible without reading a plan document.
final class ScreenCatalogViewController: ThemedViewController {
    private static let cellIdentifier = "screen"

    private let table = UITableView(frame: .zero, style: .insetGrouped)
    private let groups = ScreenCatalog.grouped

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "屏幕清单"
        buildTable()
        applyPalette()
    }

    private func buildTable() {
        table.translatesAutoresizingMaskIntoConstraints = false
        table.dataSource = self
        table.delegate = self
        table.register(UITableViewCell.self, forCellReuseIdentifier: Self.cellIdentifier)
        table.accessibilityIdentifier = "uikit.catalog.table"
        view.addSubview(table)
        NSLayoutConstraint.activate([
            table.topAnchor.constraint(equalTo: view.topAnchor),
            table.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            table.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            table.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    override func applyPalette() {
        super.applyPalette()
        table.backgroundColor = palette.page
        table.separatorColor = palette.separator
        if table.dataSource != nil { table.reloadData() }
    }

    private func screen(at indexPath: IndexPath) -> ShellScreen {
        groups[indexPath.section].screens[indexPath.row]
    }
}

extension ScreenCatalogViewController: UITableViewDataSource {
    func numberOfSections(in tableView: UITableView) -> Int {
        groups.count
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        groups[section].screens.count
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        groups[section].group.rawValue
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: Self.cellIdentifier, for: indexPath)
        let screen = screen(at: indexPath)
        var content = UIListContentConfiguration.subtitleCell()
        content.text = screen.title
        content.secondaryText = screen.detail
        content.image = UIImage(systemName: screen.symbol)
        content.textProperties.color = palette.label
        content.secondaryTextProperties.color = palette.secondaryLabel
        content.imageProperties.tintColor = palette.accent
        cell.contentConfiguration = content
        cell.backgroundColor = palette.card
        cell.accessoryType = .disclosureIndicator
        // The identifier is what the interface test taps; the order in this list is
        // not something a test should depend on.
        cell.accessibilityIdentifier = "catalog.row.\(screen.id)"
        return cell
    }
}

extension ScreenCatalogViewController: UITableViewDelegate {
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        let screen = screen(at: indexPath)
        tableView.deselectRow(at: indexPath, animated: palette.allowsMotion)
        show(PlaceholderViewController(context: context, screen: screen), sender: self)
    }
}
