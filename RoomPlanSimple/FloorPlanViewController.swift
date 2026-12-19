/*
See LICENSE folder for this sample's licensing information.

Abstract:
Preview a captured floor plan and share the selected layers.
*/

import UIKit
import RoomPlan

final class FloorPlanViewController: UIViewController {
    private let floorPlanView = FloorPlanView()
    private let summaryButton = UIButton(type: .system)
    private let controls = UIStackView()
    private var plan: FloorPlanData?
    private var stats = ScanStatistics()
    private var wifiSamples: [WiFiSample] = []

    init(room: CapturedRoom, wifiSamples: [WiFiSample] = []) {
        self.wifiSamples = wifiSamples
        self.plan = FloorPlanData.from(room)
        self.stats = ScanStatistics.from(room)
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = L10n.FloorPlan.title.localized
        navigationItem.largeTitleDisplayMode = .never
        view.backgroundColor = .systemBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            barButtonSystemItem: .done, target: self, action: #selector(dismissView)
        )
        let share = UIBarButtonItem(image: UIImage(systemName: "square.and.arrow.up"), menu: exportMenu())
        share.accessibilityIdentifier = "plan.export"
        share.accessibilityLabel = L10n.FloorPlan.export.localized
        navigationItem.rightBarButtonItem = share

        let safe = view.safeAreaLayoutGuide
        for subview in [floorPlanView, summaryButton, controls] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
        summaryButton.addTarget(self, action: #selector(showStatistics), for: .touchUpInside)
        summaryButton.accessibilityIdentifier = "plan.statistics"

        controls.axis = .horizontal
        controls.distribution = .fillEqually
        controls.spacing = 8
        addToggle(title: L10n.FloorPlan.dimensions.localized, icon: "ruler", identifier: "plan.dimensions",
                  setting: \.showDimensions)
        addToggle(title: L10n.FloorPlan.labels.localized, icon: "tag", identifier: "plan.labels",
                  setting: \.showLabels)
        if !wifiSamples.isEmpty {
            addToggle(title: L10n.WiFi.title.localized, icon: "wifi", identifier: "plan.wifi",
                      setting: \.showWifiHeatmap)
        }

        let width = controls.widthAnchor.constraint(equalTo: safe.widthAnchor, constant: -32)
        width.priority = .defaultHigh
        NSLayoutConstraint.activate([
            floorPlanView.topAnchor.constraint(equalTo: safe.topAnchor),
            floorPlanView.leadingAnchor.constraint(equalTo: safe.leadingAnchor),
            floorPlanView.trailingAnchor.constraint(equalTo: safe.trailingAnchor),
            floorPlanView.bottomAnchor.constraint(equalTo: summaryButton.topAnchor),
            summaryButton.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            summaryButton.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
            summaryButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            summaryButton.bottomAnchor.constraint(equalTo: controls.topAnchor, constant: -8),
            controls.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            width,
            controls.widthAnchor.constraint(lessThanOrEqualToConstant: 520),
            controls.widthAnchor.constraint(lessThanOrEqualTo: safe.widthAnchor, constant: -32),
            controls.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -12),
            controls.heightAnchor.constraint(greaterThanOrEqualToConstant: 48)
        ])
        configureFloorPlan()
    }

    private func addToggle(title: String, icon: String, identifier: String,
                           setting: ReferenceWritableKeyPath<FloorPlanView, Bool>) {
        let button = UIButton(type: .system)
        button.configuration = .tinted()
        button.accessibilityIdentifier = identifier
        button.accessibilityLabel = title
        button.isSelected = floorPlanView[keyPath: setting]
        button.changesSelectionAsPrimaryAction = true
        button.addAction(UIAction { [weak self, weak button] _ in
            guard let self, let button else { return }
            self.floorPlanView[keyPath: setting] = button.isSelected
        }, for: .primaryActionTriggered)
        button.configurationUpdateHandler = { button in
            var configuration: UIButton.Configuration = button.isSelected ? .tinted() : .gray()
            configuration.baseForegroundColor = button.isSelected ? .systemBlue : .secondaryLabel
            configuration.cornerStyle = .large
            configuration.image = UIImage(systemName: icon)
            configuration.imagePlacement = .top
            configuration.imagePadding = 5
            configuration.contentInsets = NSDirectionalEdgeInsets(top: 9, leading: 4, bottom: 9, trailing: 4)
            configuration.title = title
            configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
                var outgoing = incoming
                outgoing.font = .preferredFont(forTextStyle: .caption1)
                return outgoing
            }
            button.configuration = configuration
            button.titleLabel?.numberOfLines = 2
            button.titleLabel?.textAlignment = .center
            button.titleLabel?.adjustsFontSizeToFitWidth = true
            button.titleLabel?.minimumScaleFactor = 0.8
        }
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        controls.addArrangedSubview(button)
    }

    func updateRoom(_ room: CapturedRoom) {
        plan = FloorPlanData.from(room)
        stats = ScanStatistics.from(room)
        if isViewLoaded { configureFloorPlan() }
    }

    private func configureFloorPlan() {
        guard let plan else { return }
        floorPlanView.configure(with: plan, wifiSamples: wifiSamples)
        var configuration = UIButton.Configuration.plain()
        configuration.image = UIImage(systemName: "info.circle")
        configuration.imagePlacement = .trailing
        configuration.imagePadding = 10
        var metrics = [String]()
        if stats.floorArea > 0 { metrics.append(L10n.SavedRooms.area.localized(stats.floorArea)) }
        if stats.roomWidth > 0, stats.roomDepth > 0 {
            metrics.append(L10n.SavedRooms.dimensions.localized(stats.roomWidth, stats.roomDepth))
        }
        configuration.title = metrics.isEmpty ? L10n.Viewer.Mode.info.localized : metrics.joined(separator: "   ·   ")
        summaryButton.configuration = configuration
        summaryButton.titleLabel?.adjustsFontSizeToFitWidth = true
        navigationItem.rightBarButtonItem?.isEnabled = plan.hasUsableGeometry
    }

    @objc private func showStatistics() {
        var message = stats.detailedSummary
        if !wifiSamples.isEmpty { message += "\n" + L10n.Viewer.wifiSamplesCount.localized(wifiSamples.count) }
        let alert = UIAlertController(title: L10n.Viewer.title.localized, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: L10n.Common.done.localized, style: .default))
        present(alert, animated: true)
    }

    @objc private func dismissView() {
        dismiss(animated: true)
    }

    private func exportMenu() -> UIMenu {
        UIMenu(children: [
            UIAction(title: L10n.Export.pngImage.localized, image: UIImage(systemName: "photo")) { [weak self] _ in
                self?.exportAsPNG()
            },
            UIAction(title: L10n.Export.svgVector.localized, image: UIImage(systemName: "pencil.and.outline")) { [weak self] _ in
                self?.exportVector(.svg)
            },
            UIAction(title: L10n.Export.dxfCad.localized, image: UIImage(systemName: "ruler")) { [weak self] _ in
                self?.exportVector(.dxf)
            }
        ])
    }

    private var visibleSamples: [WiFiSample] {
        floorPlanView.showWifiHeatmap ? wifiSamples : []
    }

    private func exportAsPNG() {
        guard let plan else { return }
        do {
            let png = try FloorPlanView.pngData(
                for: plan, size: CGSize(width: 1024, height: 1024), wifiSamples: visibleSamples,
                includeDimensions: floorPlanView.showDimensions, includeLabels: floorPlanView.showLabels
            )
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("FloorPlan_\(UUID().uuidString).png")
            try png.write(to: url, options: .atomic)
            share(url)
        } catch {
            showExportError(error)
        }
    }

    private func exportVector(_ format: FloorPlanExporter.ExportFormat) {
        guard let plan else { return }
        do {
            let url = try FloorPlanExporter.export(
                data: plan, format: format, includeDimensions: floorPlanView.showDimensions,
                wifiSamples: visibleSamples, includeLabels: floorPlanView.showLabels
            )
            share(url)
        } catch {
            showExportError(error)
        }
    }

    private func share(_ url: URL) {
        let activity = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        activity.popoverPresentationController?.barButtonItem = navigationItem.rightBarButtonItem
        activity.completionWithItemsHandler = { [weak self] _, _, _, error in
            try? FileManager.default.removeItem(at: url)
            if let error { self?.showExportError(error) }
        }
        present(activity, animated: true)
    }

    private func showExportError(_ error: Error) {
        let alert = UIAlertController(
            title: L10n.Export.error.localized,
            message: error.localizedDescription,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: L10n.Common.ok.localized, style: .default))
        present(alert, animated: true)
    }
}
