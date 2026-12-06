import SwiftUI
import UIKit

/// Rows in edit mode that move only up and down, by their handles, and are deleted with the
/// red button or a swipe: UIKit's table reordering. SwiftUI's `List` reorders through a
/// collection view, where the lifted row follows the finger sideways too (seen on iOS 18.5 and
/// in simulator frames on iOS 27).
///
/// The rows are SwiftUI views in hosted cells, with the surrounding SwiftUI environment.
///
/// A second group of rows under its own heading can follow (`second`, Up Next's autoplayed
/// songs). A row moves only within its group (a drop in the other group goes to the nearest end
/// of its own), and each group's `onMove` and `onDelete` give indices within the group.
struct ReorderableRows<Item: Identifiable, Row: View>: UIViewControllerRepresentable {
    let items: [Item]
    var style: UITableView.Style = .insetGrouped
    /// The rows' background; clear when nil (e.g. over Now Playing's colors).
    var rowBackground: Color?
    /// Rows after `items`, under a heading of their own that is shown even without rows.
    var second: SecondGroup?
    /// `from` and `to` are the row's old and new index.
    let onMove: (_ from: Int, _ to: Int) -> Void
    let onDelete: (Int) -> Void
    @ViewBuilder let row: (Item) -> Row

    /// A second group: its rows, the heading above them and its own move and delete callbacks.
    struct SecondGroup {
        let items: [Item]
        let header: AnyView
        let onMove: (_ from: Int, _ to: Int) -> Void
        let onDelete: (Int) -> Void
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIViewController(context: Context) -> UITableViewController {
        let controller = UITableViewController(style: style)
        let table = controller.tableView!
        table.register(UITableViewCell.self, forCellReuseIdentifier: Coordinator.cellID)
        table.register(UITableViewHeaderFooterView.self, forHeaderFooterViewReuseIdentifier: Coordinator.headerID)
        table.sectionHeaderTopPadding = 0
        table.backgroundColor = .clear
        table.dataSource = context.coordinator
        table.delegate = context.coordinator
        table.setEditing(true, animated: false)
        table.accessibilityIdentifier = "reorderableRows"
        context.coordinator.update(self, environment: context.environment, in: table)
        return controller
    }

    func updateUIViewController(_ controller: UITableViewController, context: Context) {
        context.coordinator.update(self, environment: context.environment, in: controller.tableView)
    }

    final class Coordinator: NSObject, UITableViewDataSource, UITableViewDelegate {
        static var cellID: String { "row" }
        static var headerID: String { "header" }
        private var parent: ReorderableRows?
        /// The rows the table shows, by group; a move or delete changes them before the owner's data does.
        private var groups: [[Item]] = [[]]
        private var environment = EnvironmentValues()

        func update(_ parent: ReorderableRows, environment: EnvironmentValues, in table: UITableView) {
            self.parent = parent
            self.environment = environment
            let new = parent.second.map { [parent.items, $0.items] } ?? [parent.items]
            let sameRows = groups.map { $0.map(\.id) } == new.map { $0.map(\.id) }
            groups = new
            if sameRows {
                // E.g. the owner caught up with a move: the dropped row stays where it is.
                table.reconfigureRows(at: table.indexPathsForVisibleRows ?? [])
            } else {
                table.reloadData()
            }
        }

        func numberOfSections(in tableView: UITableView) -> Int { groups.count }

        func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
            groups.indices.contains(section) ? groups[section].count : 0
        }

        func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
            let cell = tableView.dequeueReusableCell(withIdentifier: Self.cellID, for: indexPath)
            guard let parent, groups.indices.contains(indexPath.section),
                  groups[indexPath.section].indices.contains(indexPath.row) else { return cell }
            let item = groups[indexPath.section][indexPath.row]
            let environment = environment
            cell.contentConfiguration = UIHostingConfiguration {
                parent.row(item)
                    .environment(\.self, environment)
            }
            cell.backgroundColor = parent.rowBackground.map(UIColor.init) ?? .clear
            return cell
        }

        // The first group has no heading; the second one's is a hosted SwiftUI view over a
        // material, so the rows that scroll under it (the plain style's headings stay on top)
        // don't show through its text.
        func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
            guard hasSecondGroupHeader(section), let header = parent?.second?.header else { return nil }
            let view = tableView.dequeueReusableHeaderFooterView(withIdentifier: Self.headerID)
            let environment = environment
            view?.contentConfiguration = UIHostingConfiguration {
                header.environment(\.self, environment)
            }
            var background = UIBackgroundConfiguration.clear()
            background.visualEffect = UIBlurEffect(style: .systemUltraThinMaterial)
            view?.backgroundConfiguration = background
            return view
        }

        // Only the second group's heading has a height of its own. Everything else answers
        // `automaticDimension`, which is what a table uses without these methods (its
        // `sectionHeaderHeight` and `estimatedSectionHeaderHeight` start there), so a table
        // without a second group lays out as it did before they existed.
        func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
            UITableView.automaticDimension
        }

        func tableView(_ tableView: UITableView, estimatedHeightForHeaderInSection section: Int) -> CGFloat {
            hasSecondGroupHeader(section) ? 44 : UITableView.automaticDimension
        }

        private func hasSecondGroupHeader(_ section: Int) -> Bool {
            section == 1 && parent?.second != nil
        }

        func tableView(_ tableView: UITableView, canMoveRowAt indexPath: IndexPath) -> Bool { true }

        /// A row stays in its group: a drop in the other one goes to the nearest end of its own.
        func tableView(_ tableView: UITableView, targetIndexPathForMoveFromRowAt source: IndexPath,
                       toProposedIndexPath proposed: IndexPath) -> IndexPath {
            guard proposed.section != source.section, groups.indices.contains(source.section) else { return proposed }
            let last = max(groups[source.section].count - 1, 0)
            return IndexPath(row: proposed.section < source.section ? 0 : last, section: source.section)
        }

        func tableView(_ tableView: UITableView, moveRowAt source: IndexPath, to destination: IndexPath) {
            guard source.section == destination.section, source.row != destination.row,
                  groups.indices.contains(source.section), groups[source.section].indices.contains(source.row),
                  groups[source.section].indices.contains(destination.row) else { return }
            var group = groups[source.section]
            group.insert(group.remove(at: source.row), at: destination.row)
            groups[source.section] = group
            if source.section == 0 {
                parent?.onMove(source.row, destination.row)
            } else {
                parent?.second?.onMove(source.row, destination.row)
            }
        }

        func tableView(_ tableView: UITableView, commit editingStyle: UITableViewCell.EditingStyle,
                       forRowAt indexPath: IndexPath) {
            guard editingStyle == .delete, groups.indices.contains(indexPath.section),
                  groups[indexPath.section].indices.contains(indexPath.row) else { return }
            groups[indexPath.section].remove(at: indexPath.row)
            tableView.deleteRows(at: [indexPath], with: .automatic)
            if indexPath.section == 0 {
                parent?.onDelete(indexPath.row)
            } else {
                parent?.second?.onDelete(indexPath.row)
            }
        }
    }
}
