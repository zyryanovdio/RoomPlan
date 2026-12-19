import UIKit
import SwiftUI

final class HelpViewController: UITableViewController {
    var opensScanningGuide = false

    private struct Topic {
        let icon: String
        let title: String
        let content: String

        init(_ icon: String, _ title: String, _ content: String) {
            self.icon = icon
            self.title = title
            self.content = content
        }
    }

    private enum Row {
        case topic(Topic)
        case details(Topic)
    }

    private let groups: [(title: String, topics: [Topic])] = [
        (L10n.Help.gettingStarted, [
            Topic("play.circle", L10n.Onboarding.welcome, L10n.Help.gettingStartedContent),
            Topic("camera.viewfinder", L10n.Help.scanning, L10n.Help.scanningContent),
            Topic("square.and.arrow.up", L10n.Help.exporting, L10n.Help.exportingContent),
            Topic("icloud", L10n.Help.icloudSetup, L10n.Help.icloudSetupContent)
        ]),
        (L10n.Home.features, [
            Topic("cube.transparent", L10n.Help.feature3DTitle, L10n.Help.feature3DDesc),
            Topic("wifi", L10n.Help.featureWiFiTitle, L10n.Help.featureWiFiDesc),
            Topic("camera", L10n.Help.featurePhotoTitle, L10n.Help.featurePhotoDesc),
            Topic("doc.on.doc", L10n.Help.featureExportTitle, L10n.Help.featureExportDesc),
            Topic("icloud.and.arrow.up", L10n.Help.featureICloudTitle, L10n.Help.featureICloudDesc)
        ]),
        (L10n.Help.tips, [
            Topic("lightbulb", L10n.Help.tipLightingTitle, L10n.Help.tipLightingDesc),
            Topic("tortoise", L10n.Help.tipSlowTitle, L10n.Help.tipSlowDesc),
            Topic("arrow.triangle.2.circlepath", L10n.Help.tipRetryTitle, L10n.Help.tipRetryDesc),
            Topic("square.stack.3d.up", L10n.Help.tipSaveTitle, L10n.Help.tipSaveDesc),
            Topic("ruler", L10n.Help.tipMeasureTitle, L10n.Help.tipMeasureDesc)
        ]),
        (L10n.Help.troubleshooting, [
            Topic("exclamationmark.triangle", L10n.Help.troubleNotStartingTitle, L10n.Help.troubleNotStartingDesc),
            Topic("viewfinder", L10n.Help.troublePoorQualityTitle, L10n.Help.troublePoorQualityDesc),
            Topic("internaldrive", L10n.Help.troubleDisappearedTitle, L10n.Help.troubleDisappearedDesc),
            Topic("wifi.slash", L10n.Help.troubleWiFiTitle, L10n.Help.troubleWiFiDesc)
        ])
    ]

    private var expanded = Set<String>()

    override func viewDidLoad() {
        super.viewDidLoad()
        title = L10n.Help.title.localized
        if opensScanningGuide {
            expanded.insert(L10n.Help.scanning)
        }
        if navigationController?.viewControllers.first === self {
            navigationItem.rightBarButtonItem = UIBarButtonItem(
                systemItem: .done,
                primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) }
            )
        }
        navigationItem.rightBarButtonItem?.accessibilityIdentifier = "help.done"
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "Topic")
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "Details")
        tableView.estimatedRowHeight = 56
        tableView.rowHeight = UITableView.automaticDimension
        tableView.cellLayoutMarginsFollowReadableWidth = true
    }

    // Detail rows have separate accessibility focus so a long guide does not
    // need to be read out in full before the user can close its heading.
    private func rows(in section: Int) -> [Row] {
        var rows: [Row] = []
        for topic in groups[section].topics {
            rows.append(.topic(topic))
            if expanded.contains(topic.title) {
                rows.append(.details(topic))
            }
        }
        return rows
    }

    override func numberOfSections(in tableView: UITableView) -> Int {
        groups.count
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        rows(in: section).count
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        groups[section].title.localized
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        switch rows(in: indexPath.section)[indexPath.row] {
        case .topic(let topic):
            let cell = tableView.dequeueReusableCell(withIdentifier: "Topic", for: indexPath)
            var configuration = cell.defaultContentConfiguration()
            configuration.image = UIImage(systemName: topic.icon)
            configuration.imageProperties.tintColor = .systemBlue
            configuration.text = topic.title.localized
            configuration.textProperties.numberOfLines = 0
            configuration.directionalLayoutMargins.top = 15
            configuration.directionalLayoutMargins.bottom = 15
            cell.contentConfiguration = configuration
            cell.accessibilityIdentifier = topic.title
            cell.accessibilityLabel = configuration.text
            cell.accessibilityTraits = .button
            configureDisclosure(cell, expanded: expanded.contains(topic.title))
            return cell

        case .details(let topic):
            let cell = tableView.dequeueReusableCell(withIdentifier: "Details", for: indexPath)
            let text = topic.content.localized
            cell.selectionStyle = .none
            cell.contentConfiguration = UIHostingConfiguration {
                GuideText(text: text)
            }
            .margins(.vertical, 14)
            cell.accessibilityIdentifier = topic.content
            cell.accessibilityTraits = .staticText
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = text
            return cell
        }
    }

    private func configureDisclosure(_ cell: UITableViewCell, expanded: Bool) {
        let symbol = expanded ? "chevron.up" : "chevron.down"
        let icon = UIImageView(image: UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(
            textStyle: .footnote, scale: .medium
        )))
        icon.tintColor = expanded ? .systemBlue : .tertiaryLabel
        cell.accessoryView = icon
        cell.accessibilityExpandedStatus = expanded ? .expanded : .collapsed
    }

    override func tableView(_ tableView: UITableView, willSelectRowAt indexPath: IndexPath) -> IndexPath? {
        guard case .topic = rows(in: indexPath.section)[indexPath.row] else { return nil }
        return indexPath
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard case .topic(let topic) = rows(in: indexPath.section)[indexPath.row],
              let cell = tableView.cellForRow(at: indexPath) else { return }

        let opening = !expanded.contains(topic.title)
        let detail = IndexPath(row: indexPath.row + 1, section: indexPath.section)
        let animate = !UIAccessibility.isReduceMotionEnabled
        let animation: UITableView.RowAnimation = animate ? .fade : .none
        configureDisclosure(cell, expanded: opening)
        if opening {
            expanded.insert(topic.title)
            tableView.insertRows(at: [detail], with: animation)
            let visibleBottom = tableView.bounds.maxY - tableView.adjustedContentInset.bottom
            if visibleBottom - tableView.rectForRow(at: indexPath).maxY < 120 {
                tableView.scrollToRow(at: indexPath, at: .top, animated: animate)
            }
        } else {
            expanded.remove(topic.title)
            tableView.deleteRows(at: [detail], with: animation)
        }
        UIAccessibility.post(notification: .layoutChanged, argument: cell)
    }
}

private struct GuideText: View {
    let text: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(text.components(separatedBy: "\n\n").enumerated()), id: \.offset) { _, paragraph in
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(paragraph.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                        instruction(line)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(.body)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func instruction(_ line: String) -> some View {
        let number = line.prefix(while: \.isNumber)
        if !typeSize.isAccessibilitySize, !number.isEmpty, line.dropFirst(number.count).hasPrefix(". ") {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(verbatim: String(number))
                    .font(.callout.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.tint)
                    .frame(minWidth: 26, minHeight: 26)
                    .background(Color.blue.opacity(0.1), in: Circle())
                Text(verbatim: String(line.dropFirst(number.count + 2)))
            }
        } else {
            Text(verbatim: line)
                .fontWeight(line.hasSuffix(":") || line.hasSuffix("：") ? .semibold : .regular)
        }
    }
}
