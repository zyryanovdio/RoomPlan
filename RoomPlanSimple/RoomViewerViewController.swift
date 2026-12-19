import UIKit
import SceneKit
import QuickLook
import ImageIO
import SwiftUI

@MainActor
final class RoomViewerViewController: UIViewController {
    private enum Mode {
        case plan, model, photos, wifi

        var title: String {
            switch self {
            case .plan: return L10n.Viewer.Mode.floorPlan.localized
            case .model: return "3D"
            case .photos: return L10n.Viewer.Mode.photos.localized
            case .wifi: return "Wi-Fi"
            }
        }
    }

    private let room: SavedRoom
    private let storage: RoomStorageManager
    private let isExample: Bool
    private lazy var modelURL = storage.getUsdzURL(for: room)
    private lazy var previewURL = storage.getFloorPlanURL(for: room)
    private lazy var photoURLs = storage.photoURLs(for: room)
    private lazy var geometry = storage.loadFloorPlanData(for: room)
    private lazy var samples = storage.loadWiFiSamples(for: room)
    private lazy var hasModel = FileManager.default.fileExists(atPath: modelURL.path)
    private var modes: [Mode] = []
    private let selector = UISegmentedControl()
    private let canvas = UIView()
    private let hint = UILabel()
    private let summary = UIButton(type: .system)
    private var modelView: SCNView?
    private var modelSpan: Float = 1
    private var modelStart = simd_float4x4(1)
    private var modelCenter = SCNVector3Zero
    private var lastCanvasSize = CGSize.zero

    init(savedRoom: SavedRoom, storage: RoomStorageManager, isExample: Bool = false) {
        room = savedRoom
        self.storage = storage
        self.isExample = isExample
        super.init(nibName: nil, bundle: nil)
    }

    convenience init(savedRoom: SavedRoom) {
        self.init(savedRoom: savedRoom, storage: .shared)
    }

    required init?(coder: NSCoder) { fatalError("Use init(savedRoom:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = room.name
        view.backgroundColor = .systemGroupedBackground
        navigationItem.leftBarButtonItem = UIBarButtonItem(barButtonSystemItem: .close, target: self, action: #selector(close))
        navigationItem.leftBarButtonItem?.accessibilityIdentifier = "viewer.close"
        let menu = exportMenu()
        let share = UIBarButtonItem(image: UIImage(systemName: "square.and.arrow.up"), menu: menu)
        share.isEnabled = !menu.children.isEmpty
        share.accessibilityLabel = L10n.Viewer.export.localized
        share.accessibilityIdentifier = "viewer.export"
        navigationItem.rightBarButtonItem = share

        if geometry != nil || previewURL != nil { modes.append(.plan) }
        if hasModel { modes.append(.model) }
        if !photoURLs.isEmpty { modes.append(.photos) }
        if geometry != nil && !samples.isEmpty { modes.append(.wifi) }
        for (index, mode) in modes.enumerated() {
            selector.insertSegment(withTitle: mode.title, at: index, animated: false)
        }
        selector.isHidden = modes.count < 2
        selector.accessibilityIdentifier = "viewer.modes"
        selector.selectedSegmentIndex = isExample ? modes.firstIndex(of: .model) ?? 0 : 0
        selector.addTarget(self, action: #selector(switchMode), for: .valueChanged)

        canvas.backgroundColor = .secondarySystemGroupedBackground
        canvas.layer.cornerCurve = .continuous
        canvas.layer.cornerRadius = 24
        canvas.clipsToBounds = true
        canvas.setContentHuggingPriority(.defaultLow, for: .vertical)
        hint.font = .preferredFont(forTextStyle: .footnote)
        hint.adjustsFontForContentSizeCategory = true
        hint.textAlignment = .center
        hint.numberOfLines = 0
        hint.textColor = .secondaryLabel
        configureSummary()
        let stack = UIStackView(arrangedSubviews: [selector, canvas, hint, summary])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: safe.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -12),
            canvas.heightAnchor.constraint(greaterThanOrEqualToConstant: 96)
        ])
        switchMode()
    }

    override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        let compact = traitCollection.verticalSizeClass == .compact || traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        hint.isHidden = compact || hint.text == nil
        summary.isHidden = compact
        if compact && navigationItem.rightBarButtonItems?.count == 1, let export = navigationItem.rightBarButtonItem {
            let details = UIBarButtonItem(image: UIImage(systemName: "info.circle"), style: .plain, target: self, action: #selector(showDetails))
            details.accessibilityLabel = L10n.Viewer.title.localized
            navigationItem.rightBarButtonItems = [export, details]
        } else if !compact, let items = navigationItem.rightBarButtonItems, items.count > 1 {
            navigationItem.rightBarButtonItems = [items[0]]
        }
    }

    private func configureSummary() {
        var config = UIButton.Configuration.tinted()
        config.baseBackgroundColor = .systemBlue
        config.baseForegroundColor = .label
        config.imageColorTransformer = UIConfigurationColorTransformer { _ in .systemBlue }
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = UIFont.preferredFont(forTextStyle: .headline)
            return attributes
        }
        config.titlePadding = 3
        config.cornerStyle = .large
        config.contentInsets = .init(top: 15, leading: 18, bottom: 15, trailing: 18)
        let values = [room.floorArea > 0 ? L10n.SavedRooms.area.localized(room.floorArea) : "", room.dimensionsSummary]
        let dimensions = values.filter { !$0.isEmpty }.joined(separator: "   ·   ")
        config.title = dimensions.isEmpty ? L10n.Viewer.title.localized : dimensions
        config.subtitle = dimensions.isEmpty ? nil : L10n.Viewer.title.localized
        config.image = UIImage(systemName: "info.circle")
        config.imagePlacement = .trailing
        config.imagePadding = 12
        config.titleAlignment = .leading
        summary.configuration = config
        summary.contentHorizontalAlignment = .fill
        summary.accessibilityIdentifier = "viewer.details"
        summary.addTarget(self, action: #selector(showDetails), for: .touchUpInside)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if canvas.bounds.size != lastCanvasSize {
            lastCanvasSize = canvas.bounds.size
            fitCamera()
        }
    }

    private func fitCamera() {
        guard let camera = modelView?.pointOfView?.camera else { return }
        camera.projectionDirection = canvas.bounds.width > canvas.bounds.height ? .vertical : .horizontal
        camera.orthographicScale = Double(modelSpan) * 0.53
    }

    @objc private func resetCamera() {
        guard let modelView else { return }
        modelView.defaultCameraController.stopInertia()
        modelView.defaultCameraController.target = modelCenter
        modelView.pointOfView?.simdTransform = modelStart
        fitCamera()
    }

    @objc private func showDetails() {
        let details = UIHostingController(rootView: RoomDetails(room: room, isExample: isExample))
        details.sheetPresentationController?.detents = [.medium(), .large()]
        details.sheetPresentationController?.prefersGrabberVisible = true
        present(details, animated: true)
    }

    @objc private func close() {
        dismiss(animated: true) {
            if self.isExample { try? self.storage.deleteRoom(self.room) }
        }
    }

    @objc private func switchMode() {
        // Keep the scene and camera while switching tabs. Only one mode is visible.
        modelView?.defaultCameraController.stopInertia()
        canvas.subviews.forEach { $0.removeFromSuperview() }
        hint.text = nil
        defer { view.setNeedsLayout() }
        guard modes.indices.contains(selector.selectedSegmentIndex) else {
            showUnavailable(L10n.Scan.Error.noData.localized)
            return
        }
        let mode = modes[selector.selectedSegmentIndex]
        switch mode {
        case .model:
            showModel()
        case .plan, .wifi:
            showPlan(wifi: mode == .wifi)
        case .photos:
            showPhotos()
        }
    }

    private func place(_ content: UIView) {
        content.frame = canvas.bounds
        content.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        canvas.addSubview(content)
    }

    private func showUnavailable(_ message: String) {
        let label = UILabel()
        label.text = message
        label.numberOfLines = 0
        label.textAlignment = .center
        label.textColor = .secondaryLabel
        place(label)
    }

    private func showPlan(wifi: Bool) {
        if let geometry {
            let plan = FloorPlanView()
            plan.configure(with: geometry, wifiSamples: wifi ? samples : [])
            plan.showWifiHeatmap = wifi
            plan.isAccessibilityElement = true
            plan.accessibilityIdentifier = "viewer.plan"
            plan.accessibilityLabel = L10n.FloorPlan.title.localized
            plan.accessibilityValue = room.summary
            place(plan)
            hint.text = wifi ? L10n.Viewer.wifiSamplesCount.localized(samples.count) : L10n.Viewer.floorPlanHint.localized
        } else if let image = storage.getFloorPlanImage(for: room) {
            let scroll = UIScrollView()
            scroll.delegate = self
            scroll.maximumZoomScale = 5
            place(scroll)
            let imageView = UIImageView(image: image)
            imageView.frame = scroll.bounds
            imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            imageView.contentMode = .scaleAspectFit
            scroll.addSubview(imageView)
            hint.text = L10n.Viewer.floorPlanHint.localized
        } else {
            showUnavailable(L10n.Viewer.noFloorPlan.localized)
        }
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        if modelView?.superview == nil { modelView = nil }
    }

    private func showModel() {
        if let modelView {
            presentModel(modelView)
            return
        }
        guard let scene = try? SCNScene(url: modelURL, options: nil), !scene.rootNode.childNodes.isEmpty else {
            showUnavailable(L10n.Viewer.no3DModel.localized)
            return
        }
        let model = SCNView()
        model.backgroundColor = UIColor { traits in
            traits.userInterfaceStyle == .dark ? UIColor(red: 0.1, green: 0.15, blue: 0.22, alpha: 1)
                : UIColor(red: 0.89, green: 0.93, blue: 0.99, alpha: 1)
        }
        model.scene = scene
        model.allowsCameraControl = true
        model.antialiasingMode = .multisampling4X
        model.isAccessibilityElement = true
        model.accessibilityLabel = L10n.Viewer.Mode.model3D.localized
        model.accessibilityIdentifier = "viewer.model"
        let (minPoint, maxPoint) = scene.rootNode.boundingBox
        let center = (SIMD3<Float>(minPoint) + SIMD3<Float>(maxPoint)) / 2
        let span = max(simd_length(SIMD3<Float>(maxPoint) - SIMD3<Float>(minPoint)), 0.5)
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.zFar = Double(span * 15)
        camera.camera?.automaticallyAdjustsZRange = true
        camera.camera?.usesOrthographicProjection = true
        modelSpan = span
        let start = center + SIMD3<Float>(0.74, 0.65, 1) * span
        camera.simdPosition = start
        camera.simdLook(at: center)
        scene.rootNode.addChildNode(camera)
        model.pointOfView = camera
        modelView = model
        modelStart = camera.simdTransform
        fitCamera()
        modelCenter = SCNVector3(center)
        model.defaultCameraController.target = modelCenter
        model.defaultCameraController.interactionMode = .orbitTurntable

        func light(_ type: SCNLight.LightType, intensity: CGFloat, position: SIMD3<Float>) {
            let node = SCNNode()
            node.light = SCNLight()
            node.light?.type = type
            node.light?.intensity = intensity
            node.simdPosition = center + position * span
            node.simdLook(at: center)
            scene.rootNode.addChildNode(node)
        }
        light(.ambient, intensity: 490, position: [0, 1, 0])
        light(.directional, intensity: 540, position: [0.7, 1.8, 0.9])
        light(.directional, intensity: 190, position: [-1, 0.4, 0.5])
        presentModel(model)
    }

    private func presentModel(_ model: SCNView) {
        place(model)
        hint.text = L10n.Viewer.model3DHint.localized
        let reset = UIButton(type: .system)
        var config = UIButton.Configuration.tinted()
        config.image = UIImage(systemName: "viewfinder")
        config.cornerStyle = .capsule
        reset.configuration = config
        reset.accessibilityLabel = "viewer.reset".localized
        reset.accessibilityIdentifier = "viewer.reset"
        reset.addTarget(self, action: #selector(resetCamera), for: .touchUpInside)
        reset.translatesAutoresizingMaskIntoConstraints = false
        canvas.addSubview(reset)
        NSLayoutConstraint.activate([
            reset.widthAnchor.constraint(equalToConstant: 44), reset.heightAnchor.constraint(equalToConstant: 44),
            reset.trailingAnchor.constraint(equalTo: canvas.trailingAnchor, constant: -12),
            reset.bottomAnchor.constraint(equalTo: canvas.bottomAnchor, constant: -12)
        ])
    }

    private func showPhotos() {
        let layout = UICollectionViewCompositionalLayout { _, environment in
            let columns = max(2, Int(environment.container.effectiveContentSize.width / 155))
            let item = NSCollectionLayoutItem(layoutSize: .init(widthDimension: .fractionalWidth(1), heightDimension: .fractionalHeight(1)))
            item.contentInsets = .init(top: 3, leading: 3, bottom: 3, trailing: 3)
            let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .fractionalWidth(1 / CGFloat(columns)))
            return NSCollectionLayoutSection(group: .horizontal(layoutSize: size, repeatingSubitem: item, count: columns))
        }
        let photos = UICollectionView(frame: .zero, collectionViewLayout: layout)
        photos.backgroundColor = .clear
        photos.delegate = self
        photos.dataSource = self
        photos.register(UICollectionViewCell.self, forCellWithReuseIdentifier: "photo")
        place(photos)
    }

    // MARK: - Share

    private func exportMenu() -> UIMenu {
        var groups: [UIMenu] = []
        func action(_ title: String, _ icon: String, _ make: @escaping (RoomStorageManager, SavedRoom) throws -> URL) -> UIAction {
            UIAction(title: title.localized, image: UIImage(systemName: icon)) { [weak self] _ in
                guard let self else { return }
                do {
                    let url = try make(self.storage, self.room)
                    let share = UIActivityViewController(activityItems: [url], applicationActivities: nil)
                    share.popoverPresentationController?.barButtonItem = self.navigationItem.rightBarButtonItem
                    if url != self.modelURL && url != self.previewURL {
                        share.completionWithItemsHandler = { _, _, _, _ in
                            try? FileManager.default.removeItem(at: url)
                        }
                    }
                    self.present(share, animated: true)
                } catch {
                    let alert = UIAlertController(title: L10n.Export.error.localized, message: error.localizedDescription, preferredStyle: .alert)
                    alert.addAction(UIAlertAction(title: L10n.Common.ok.localized, style: .default))
                    self.present(alert, animated: true)
                }
            }
        }
        if hasModel {
            groups.append(UIMenu(options: .displayInline, children: [
                action(L10n.Export.usdz, "cube") { $0.getUsdzURL(for: $1) },
                action(L10n.Export.obj, "cube.transparent") { try $0.exportToOBJ(for: $1) },
                action(L10n.Export.stl, "printer") { try $0.exportToSTL(for: $1) }
            ]))
        }
        var plans: [UIAction] = []
        if let geometry, FloorPlanExporter.isExportable(geometry) {
            plans.append(action(L10n.Export.svg, "pencil.and.outline") { try $0.exportToSVG(for: $1) })
            plans.append(action(L10n.Export.dxf, "ruler") { try $0.exportToDXF(for: $1) })
            plans.append(action(L10n.Export.ifc, "building.2") { try $0.exportToIFC(for: $1) })
        }
        if let previewURL {
            plans.append(action(L10n.Export.png, "photo") { _, _ in previewURL })
        }
        if !plans.isEmpty { groups.append(UIMenu(options: .displayInline, children: plans)) }
        if hasModel {
            groups.append(UIMenu(options: .displayInline, children: [
                action(L10n.Export.complete, "folder") { try $0.exportRoomAsZIP(for: $1) }
            ]))
        }
        return UIMenu(children: groups)
    }
}

extension RoomViewerViewController: UICollectionViewDataSource, UICollectionViewDelegate, QLPreviewControllerDataSource {
    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        scrollView.subviews.first(where: { $0 is UIImageView })
    }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        photoURLs.count
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: "photo", for: indexPath)
        var background = UIBackgroundConfiguration.clear()
        background.cornerRadius = 12
        if let image = CGImageSourceCreateWithURL(photoURLs[indexPath.item] as CFURL, nil) {
            let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                            kCGImageSourceCreateThumbnailWithTransform: true,
                                            kCGImageSourceThumbnailMaxPixelSize: 512]
            if let thumbnail = CGImageSourceCreateThumbnailAtIndex(image, 0, options as CFDictionary) {
                background.image = UIImage(cgImage: thumbnail)
                background.imageContentMode = .scaleAspectFill
            }
        }
        cell.backgroundConfiguration = background
        cell.isAccessibilityElement = true
        cell.accessibilityTraits = [.button, .image]
        cell.accessibilityLabel = "\(L10n.Viewer.photos.localized) \(indexPath.item + 1) / \(photoURLs.count)"
        return cell
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        let preview = QLPreviewController()
        preview.dataSource = self
        preview.currentPreviewItemIndex = indexPath.item
        present(preview, animated: true)
    }

    func numberOfPreviewItems(in controller: QLPreviewController) -> Int { photoURLs.count }
    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
        photoURLs[index] as NSURL
    }
}

private struct RoomDetails: View {
    let room: SavedRoom
    let isExample: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if !isExample {
                    LabeledContent(L10n.Viewer.Info.date.localized, value: room.formattedDate)
                }
                if let notes = room.notes, !notes.isEmpty { Text(notes) }
                Section {
                    if room.floorArea > 0 { LabeledContent(L10n.Viewer.Info.area.localized, value: L10n.SavedRooms.area.localized(room.floorArea)) }
                    if !room.dimensionsSummary.isEmpty { LabeledContent(L10n.Viewer.Info.dimensions.localized, value: room.dimensionsSummary) }
                    if room.roomHeight > 0 { LabeledContent(L10n.Stats.height.localized, value: Measurement(value: Double(room.roomHeight), unit: UnitLength.meters).formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(0...2))))) }
                }
                Section {
                    LabeledContent(L10n.Viewer.Info.walls.localized, value: room.wallCount.formatted())
                    LabeledContent(L10n.Viewer.Info.doors.localized, value: room.doorCount.formatted())
                    LabeledContent(L10n.Viewer.Info.windows.localized, value: room.windowCount.formatted())
                    LabeledContent(L10n.Viewer.Info.objects.localized, value: room.objectCount.formatted())
                }
            }
            .navigationTitle(room.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L10n.Common.done.localized) { dismiss() }.accessibilityIdentifier("details.close")
                }
            }
        }
    }
}
