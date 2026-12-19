/*
See LICENSE folder for this sample's licensing information.

Abstract:
A view that renders a 2D floor plan from CapturedRoom data (Issues #7, #9, #10).
*/

import UIKit
import RoomPlan
import simd

// MARK: - Floor Plan Configuration

enum FloorPlanConfig {
    static let wallColor = UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.86, green: 0.91, blue: 0.97, alpha: 1)
            : UIColor(red: 0.10, green: 0.18, blue: 0.28, alpha: 1)
    }
    static let backgroundColor = UIColor.systemBackground
    static let accentColor = UIColor.systemBlue

    static let wallThickness: CGFloat = 5
    static let padding: CGFloat = 46
    static let dimensionFontSize: CGFloat = 12
    static let labelFontSize: CGFloat = 11

    static let metersToPoints: CGFloat = 100.0 // Base scale: 1 meter = 100 points

    // WiFi heatmap colors
    static let wifiExcellentColor = UIColor.systemGreen
    static let wifiGoodColor = UIColor.systemYellow
    static let wifiFairColor = UIColor.systemOrange
    static let wifiPoorColor = UIColor.systemRed
    static let wifiDotRadius: CGFloat = 15.0
}

// MARK: - Floor Plan Element

struct FloorPlanElement: Codable {
    let rect: CGRect
    let rotation: CGFloat
    let type: ElementType
    let label: String?
    // Earlier saved scans omit the extrusion height. IFC uses a default in that case.
    var height: Float? = nil

    var isDrawable: Bool {
        let coordinates = [rect.origin.x, rect.origin.y, rect.size.width, rect.size.height, rotation]
        return coordinates.allSatisfy { Float($0).isFinite }
            && rect.size.width >= 0 && rect.size.height >= 0
            && (rect.width > 0 || rect.height > 0)
    }

    /// Top-down X/Z coordinates. Surface depth may be zero for RoomPlan walls.
    var planCorners: [CGPoint] {
        let transform = CGAffineTransform(translationX: rect.midX, y: rect.midY).rotated(by: rotation)
        let x = rect.width / 2
        let y = rect.height / 2
        return [
            CGPoint(x: -x, y: -y), CGPoint(x: x, y: -y),
            CGPoint(x: x, y: y), CGPoint(x: -x, y: y)
        ].map { $0.applying(transform) }
    }

    static func surface(_ surface: CapturedRoom.Surface, type: ElementType) -> Self {
        projected(transform: surface.transform, dimensions: surface.dimensions, type: type, label: nil)
    }

    static func projected(transform: simd_float4x4, dimensions: SIMD3<Float>, type: ElementType, label: String?) -> Self {
        let center = transform.columns.3
        return Self(
            rect: CGRect(
                x: CGFloat(center.x) - CGFloat(dimensions.x) / 2,
                y: CGFloat(center.z) - CGFloat(dimensions.z) / 2,
                width: CGFloat(dimensions.x),
                height: CGFloat(dimensions.z)
            ),
            rotation: atan2(CGFloat(transform.columns.0.z), CGFloat(transform.columns.0.x)),
            type: type,
            label: label,
            height: dimensions.y
        )
    }

    enum ElementType: Codable {
        case wall
        case door
        case window
        case opening
        case object(category: String)

        init(from decoder: Decoder) throws {
            let container = try decoder.singleValueContainer()
            let value = try container.decode(String.self)
            switch value {
            case "wall": self = .wall
            case "door": self = .door
            case "window": self = .window
            case "opening": self = .opening
            default:
                if value.starts(with: "object:") {
                    let category = String(value.dropFirst(7))
                    self = .object(category: category)
                } else {
                    self = .object(category: value)
                }
            }
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.singleValueContainer()
            switch self {
            case .wall: try container.encode("wall")
            case .door: try container.encode("door")
            case .window: try container.encode("window")
            case .opening: try container.encode("opening")
            case .object(let category): try container.encode("object:\(category)")
            }
        }
    }
}

// MARK: - Floor Plan Data

struct FloorPlanData: Codable {
    let elements: [FloorPlanElement]
    let boundingBox: CGRect
    let roomDimensions: (width: Float, height: Float, depth: Float)

    /// A single wall is a valid line even when one bounding dimension is zero.
    var hasUsableGeometry: Bool {
        let box = boundingBox
        let coordinates = [box.origin.x, box.origin.y, box.size.width, box.size.height, box.maxX, box.maxY]
        let dimensions = [roomDimensions.width, roomDimensions.depth, roomDimensions.height]
        return !elements.isEmpty && elements.allSatisfy { $0.isDrawable }
            && coordinates.allSatisfy { Float($0).isFinite }
            && box.size.width >= 0 && box.size.height >= 0 && (box.width > 0 || box.height > 0)
            && dimensions.allSatisfy { $0.isFinite && $0 >= 0 }
    }

    enum CodingKeys: String, CodingKey {
        case elements, boundingBox, roomWidth, roomHeight, roomDepth
    }

    init(elements: [FloorPlanElement], boundingBox: CGRect, roomDimensions: (width: Float, height: Float, depth: Float)) {
        self.elements = elements
        self.boundingBox = boundingBox
        self.roomDimensions = roomDimensions
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        elements = try container.decode([FloorPlanElement].self, forKey: .elements)
        // Older scans stored the bounds of unrotated elements. Refit their geometry
        // in memory so the preview and every export use the same world coordinates.
        let savedBounds = try container.decode(CGRect.self, forKey: .boundingBox)
        boundingBox = elements.isEmpty ? savedBounds : Self.calculateBoundingBox(elements: elements)
        let width = try container.decode(Float.self, forKey: .roomWidth)
        let height = try container.decode(Float.self, forKey: .roomHeight)
        let depth = try container.decode(Float.self, forKey: .roomDepth)
        roomDimensions = (width, height, depth)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(elements, forKey: .elements)
        try container.encode(boundingBox, forKey: .boundingBox)
        try container.encode(roomDimensions.width, forKey: .roomWidth)
        try container.encode(roomDimensions.height, forKey: .roomHeight)
        try container.encode(roomDimensions.depth, forKey: .roomDepth)
    }

    static func from(_ room: CapturedRoom) -> FloorPlanData {
        var elements = room.walls.map { FloorPlanElement.surface($0, type: .wall) }
        elements += room.doors.map { .surface($0, type: .door) }
        elements += room.windows.map { .surface($0, type: .window) }
        elements += room.openings.map { .surface($0, type: .opening) }
        elements += room.objects.map { object in
            .projected(
                transform: object.transform,
                dimensions: object.dimensions,
                type: .object(category: String(describing: object.category)),
                label: labelFor(category: object.category)
            )
        }

        // A partially tracked item may have no measured extent yet.
        elements.removeAll { !$0.isDrawable }
        return FloorPlanData(
            elements: elements,
            boundingBox: calculateBoundingBox(elements: elements),
            roomDimensions: RoomGeometry.getBoundingBox(from: room)
        )
    }

    static func calculateBoundingBox(elements: [FloorPlanElement]) -> CGRect {
        var bounds = CGRect.null
        for element in elements where element.isDrawable {
            for corner in element.planCorners {
                bounds = bounds.union(CGRect(origin: corner, size: .zero))
            }
        }
        return bounds.isNull ? .zero : bounds
    }

    private static func labelFor(category: CapturedRoom.Object.Category) -> String {
        switch category {
        case .storage: return L10n.ObjectType.storage.localized
        case .refrigerator: return L10n.ObjectType.fridge.localized
        case .stove: return L10n.ObjectType.stove.localized
        case .bed: return L10n.ObjectType.bed.localized
        case .sink: return L10n.ObjectType.sink.localized
        case .washerDryer: return L10n.ObjectType.washer.localized
        case .toilet: return L10n.ObjectType.toilet.localized
        case .bathtub: return L10n.ObjectType.bathtub.localized
        case .oven: return L10n.ObjectType.oven.localized
        case .dishwasher: return L10n.ObjectType.dishwasher.localized
        case .table: return L10n.ObjectType.table.localized
        case .sofa: return L10n.ObjectType.sofa.localized
        case .chair: return L10n.ObjectType.chair.localized
        case .fireplace: return L10n.ObjectType.fireplace.localized
        case .television: return L10n.ObjectType.tv.localized
        case .stairs: return L10n.ObjectType.stairs.localized
        @unknown default: return L10n.ObjectType.unknown.localized
        }
    }
}

// MARK: - Floor Plan View

class FloorPlanView: UIView, UIGestureRecognizerDelegate {

    private var floorPlanData: FloorPlanData?
    private var scale: CGFloat = 1.0
    private var offset: CGPoint = .zero

    // Zoom, pan, and rotation
    private var zoomScale: CGFloat = 1.0
    private var panOffset: CGPoint = .zero
    private var rotationAngle: CGFloat = 0.0
    private var minZoom: CGFloat = 0.5
    private var maxZoom: CGFloat = 4.0

    // WiFi heatmap
    private var wifiSamples: [WiFiSample] = []

    var showDimensions: Bool = true {
        didSet { setNeedsDisplay() }
    }

    var showLabels: Bool = true {
        didSet { setNeedsDisplay() }
    }

    var showWifiHeatmap: Bool = true {
        didSet { setNeedsDisplay() }
    }

    // MARK: - Initialization

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupView()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupView()
    }

    private func setupView() {
        backgroundColor = FloorPlanConfig.backgroundColor
        clipsToBounds = true
        isAccessibilityElement = true
        accessibilityTraits = [.image, .allowsDirectInteraction]
        accessibilityLabel = L10n.FloorPlan.title.localized
        accessibilityHint = L10n.Viewer.floorPlanHint.localized
        contentMode = .redraw
        isUserInteractionEnabled = true

        // Add zoom gesture
        let pinchGesture = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        addGestureRecognizer(pinchGesture)

        // Add pan gesture
        let panGesture = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        panGesture.minimumNumberOfTouches = 1
        panGesture.maximumNumberOfTouches = 2
        addGestureRecognizer(panGesture)

        // Add rotation gesture
        let rotationGesture = UIRotationGestureRecognizer(target: self, action: #selector(handleRotation(_:)))
        addGestureRecognizer(rotationGesture)

        // Add double-tap to reset zoom
        let doubleTapGesture = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTapGesture.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTapGesture)

        // Enable simultaneous gestures
        pinchGesture.delegate = self
        panGesture.delegate = self
        rotationGesture.delegate = self
    }

    // MARK: - Gesture Handlers

    @objc private func handlePinch(_ gesture: UIPinchGestureRecognizer) {
        if gesture.state == .changed {
            let newZoom = zoomScale * gesture.scale
            zoomScale = min(max(newZoom, minZoom), maxZoom)
            gesture.scale = 1.0
            setNeedsDisplay()
        }
    }

    @objc private func handlePan(_ gesture: UIPanGestureRecognizer) {
        if gesture.state == .changed {
            let translation = gesture.translation(in: self)
            panOffset.x += translation.x
            panOffset.y += translation.y
            gesture.setTranslation(.zero, in: self)
            setNeedsDisplay()
        }
    }

    @objc private func handleRotation(_ gesture: UIRotationGestureRecognizer) {
        guard gesture.state == .changed else { return }
        rotationAngle += gesture.rotation
        gesture.rotation = 0
        setNeedsDisplay()
    }

    @objc private func handleDoubleTap(_ gesture: UITapGestureRecognizer) {
        resetZoom()
    }

    // MARK: - Public Methods

    /// Snapshots are independent of zoom, device pixel density and interface style.
    static func pngData(
        for data: FloorPlanData, size: CGSize = CGSize(width: 800, height: 800),
        wifiSamples: [WiFiSample] = [], includeDimensions: Bool = true, includeLabels: Bool = true
    ) throws -> Data {
        guard data.hasUsableGeometry, size.width > 0, size.height > 0,
              size.width.isFinite, size.height.isFinite else { throw RoomCaptureError.noScanData }
        let canvas = FloorPlanView(frame: CGRect(origin: .zero, size: size))
        canvas.overrideUserInterfaceStyle = .light
        canvas.configure(with: data, wifiSamples: wifiSamples)
        canvas.showDimensions = includeDimensions
        canvas.showLabels = includeLabels
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(bounds: canvas.bounds, format: format)
        return renderer.pngData { context in
            canvas.traitCollection.performAsCurrent {
                UIColor.white.setFill()
                context.fill(canvas.bounds)
                canvas.draw(canvas.bounds)
            }
        }
    }

    func configure(with room: CapturedRoom, wifiSamples: [WiFiSample] = []) {
        configure(with: FloorPlanData.from(room), wifiSamples: wifiSamples)
    }

    func configure(with data: FloorPlanData, wifiSamples: [WiFiSample]) {
        floorPlanData = data
        let dimensions = data.roomDimensions
        accessibilityValue = L10n.SavedRooms.dimensions.localized(dimensions.width, dimensions.depth)
        setWifiSamples(wifiSamples)
        resetZoom()
        calculateTransform()
    }

    func setWifiSamples(_ samples: [WiFiSample]) {
        wifiSamples = samples.filter { $0.position.x.isFinite && $0.position.z.isFinite && (-127...0).contains($0.rssi) }
        setNeedsDisplay()
    }

    func clear() {
        floorPlanData = nil
        wifiSamples = []
        accessibilityValue = nil
        resetZoom()
    }

    func resetZoom() {
        zoomScale = 1.0
        panOffset = .zero
        rotationAngle = 0.0
        setNeedsDisplay()
    }

    // MARK: - Transform Calculation

    private func calculateTransform() {
        guard let data = floorPlanData else { return }

        let padding = min(FloorPlanConfig.padding, min(bounds.width, bounds.height) / 5)
        let availableWidth = bounds.width - 2 * padding
        let availableHeight = bounds.height - 2 * padding
        let box = data.boundingBox
        guard availableWidth > 0, availableHeight > 0, !box.isInfinite, !box.isNull else { return }

        // Fit even a lone wall. Using a small lower bound avoids division by zero.
        let pointsPerMeter = min(availableWidth / max(box.width, 0.01), availableHeight / max(box.height, 0.01))
        scale = pointsPerMeter / FloorPlanConfig.metersToPoints
        offset = CGPoint(x: bounds.midX - box.midX * pointsPerMeter, y: bounds.midY - box.midY * pointsPerMeter)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        calculateTransform()
    }

    // MARK: - Drawing

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext(),
              let data = floorPlanData, data.hasUsableGeometry else { return }

        context.saveGState()

        // Apply zoom, pan, and rotation transformations
        context.translateBy(x: bounds.midX + panOffset.x, y: bounds.midY + panOffset.y)
        context.rotate(by: rotationAngle)
        context.scaleBy(x: zoomScale, y: zoomScale)
        context.translateBy(x: -bounds.midX, y: -bounds.midY)

        drawGrid(in: context)

        // Draw WiFi heatmap first (behind floor plan)
        if showWifiHeatmap && !wifiSamples.isEmpty {
            drawWifiHeatmap(in: context)
        }

        // Draw elements by type so later strokes can cut openings into walls.
        let walls = data.elements.filter { if case .wall = $0.type { return true } else { return false } }
        let doors = data.elements.filter { if case .door = $0.type { return true } else { return false } }
        let windows = data.elements.filter { if case .window = $0.type { return true } else { return false } }
        let openings = data.elements.filter { if case .opening = $0.type { return true } else { return false } }
        let objects = data.elements.filter { if case .object = $0.type { return true } else { return false } }

        // Keep architectural outlines on top of furniture that touches a wall.
        objects.forEach { drawElement($0, in: context) }
        walls.forEach { drawElement($0, in: context) }
        openings.forEach { drawElement($0, in: context) }
        doors.forEach { drawElement($0, in: context) }
        windows.forEach { drawElement($0, in: context) }

        // Draw dimensions
        if showDimensions {
            drawDimensions(data: data, in: context)
        }

        context.restoreGState()

        // Draw legend (not affected by zoom/pan)
        if showWifiHeatmap && !wifiSamples.isEmpty {
            drawWifiLegend(in: context)
        }

        // Draw zoom/rotation indicator
        if zoomScale != 1.0 || rotationAngle != 0.0 {
            drawTransformIndicator(in: context)
        }
    }

    // Subtle metric reference grid, drawn in the same space as the floor plan.
    private func drawGrid(in context: CGContext) {
        let meters = FloorPlanConfig.metersToPoints * scale
        let step = pow(2, ceil(log2(22 / (meters * zoomScale)))) * meters
        guard step.isFinite, step > 0 else { return }
        let visible = context.boundingBoxOfClipPath
        guard !visible.isInfinite, !visible.isNull else { return }
        let startX = floor((visible.minX - offset.x) / step) * step + offset.x
        let startY = floor((visible.minY - offset.y) / step) * step + offset.y
        let dot = 1.4 / zoomScale
        context.setFillColor(UIColor.secondaryLabel.withAlphaComponent(0.18).cgColor)
        for row in 0...Int(ceil(visible.height / step)) {
            for col in 0...Int(ceil(visible.width / step)) {
                context.fillEllipse(in: CGRect(x: startX + CGFloat(col) * step, y: startY + CGFloat(row) * step,
                                               width: dot, height: dot))
            }
        }
    }

    // MARK: - WiFi Heatmap Drawing

    private func drawWifiHeatmap(in context: CGContext) {
        guard !wifiSamples.isEmpty else { return }

        // Draw interpolated heatmap gradient
        drawInterpolatedHeatmap(in: context)

        // Draw sample point markers on top
        drawSampleMarkers(in: context)
    }

    private func drawInterpolatedHeatmap(in context: CGContext) {
        guard let floorPlanData = floorPlanData else { return }

        // Create a lower resolution grid for performance
        let gridSpacing: CGFloat = 20 // pixels
        let minX = floorPlanData.boundingBox.minX
        let minZ = floorPlanData.boundingBox.minY
        let maxX = floorPlanData.boundingBox.maxX
        let maxZ = floorPlanData.boundingBox.maxY

        // Transform to screen coordinates
        let screenMinPoint = transformPoint(x: Float(minX), z: Float(minZ))
        let screenMaxPoint = transformPoint(x: Float(maxX), z: Float(maxZ))

        // Calculate grid dimensions
        let width = min(abs(screenMaxPoint.x - screenMinPoint.x), bounds.width)
        let height = min(abs(screenMaxPoint.y - screenMinPoint.y), bounds.height)

        let cols = Int(width / gridSpacing) + 1
        let rows = Int(height / gridSpacing) + 1

        // Inverse Distance Weighting (IDW) interpolation
        let radius: Float = 2.0 // meters - influence radius

        for row in 0..<rows {
            for col in 0..<cols {
                let screenX = min(screenMinPoint.x, screenMaxPoint.x) + CGFloat(col) * gridSpacing
                let screenY = min(screenMinPoint.y, screenMaxPoint.y) + CGFloat(row) * gridSpacing

                // Convert back to world coordinates
                let worldX = Float((screenX - offset.x) / (FloorPlanConfig.metersToPoints * scale))
                let worldZ = Float((screenY - offset.y) / (FloorPlanConfig.metersToPoints * scale))

                // Calculate interpolated signal strength
                var weightedSum: Float = 0
                var weightSum: Float = 0

                for sample in wifiSamples {
                    let dx = worldX - sample.position.x
                    let dz = worldZ - sample.position.z
                    let squaredDistance = dx * dx + dz * dz
                    guard squaredDistance <= radius * radius else { continue }
                    let weight = 1 / max(squaredDistance, 0.0001)

                    weightedSum += Float(sample.rssi) * weight
                    weightSum += weight
                }

                // Draw interpolated point if we have weights
                if weightSum > 0 {
                    let interpolatedRSSI = Int(weightedSum / weightSum)
                    let color = colorForSignal(rssi: interpolatedRSSI)

                    // Draw as semi-transparent square for smooth gradient
                    context.setFillColor(color.withAlphaComponent(0.3).cgColor)
                    context.fill(CGRect(
                        x: screenX,
                        y: screenY,
                        width: gridSpacing,
                        height: gridSpacing
                    ))
                }
            }
        }
    }

    private func drawSampleMarkers(in context: CGContext) {
        for sample in wifiSamples {
            let point = transformPoint(x: sample.position.x, z: sample.position.z)
            let color = colorForSignal(rssi: sample.rssi)
            let radius = FloorPlanConfig.wifiDotRadius * 0.5 // Smaller markers

            // Draw sample point marker
            context.saveGState()

            // White outline
            context.setFillColor(UIColor.white.cgColor)
            context.fillEllipse(in: CGRect(
                x: point.x - radius * 1.2,
                y: point.y - radius * 1.2,
                width: radius * 2.4,
                height: radius * 2.4
            ))

            // Colored center
            context.setFillColor(color.cgColor)
            context.fillEllipse(in: CGRect(
                x: point.x - radius,
                y: point.y - radius,
                width: radius * 2,
                height: radius * 2
            ))

            context.restoreGState()
        }
    }

    private func colorForSignal(rssi: Int) -> UIColor {
        switch rssi {
        case -50...0:
            return FloorPlanConfig.wifiExcellentColor
        case -60..<(-50):
            return FloorPlanConfig.wifiGoodColor
        case -70..<(-60):
            return FloorPlanConfig.wifiFairColor
        default:
            return FloorPlanConfig.wifiPoorColor
        }
    }

    private func transformPoint(x: Float, z: Float) -> CGPoint {
        CGPoint(
            x: CGFloat(x) * FloorPlanConfig.metersToPoints * scale + offset.x,
            y: CGFloat(z) * FloorPlanConfig.metersToPoints * scale + offset.y
        )
    }

    private func drawWifiLegend(in context: CGContext) {
        let legendX: CGFloat = 16
        let legendY: CGFloat = 16
        let dotSize: CGFloat = 12
        let spacing: CGFloat = 20

        let items: [(String, UIColor)] = [
            (L10n.WiFi.excellent.localized, FloorPlanConfig.wifiExcellentColor),
            (L10n.WiFi.good.localized, FloorPlanConfig.wifiGoodColor),
            (L10n.WiFi.fair.localized, FloorPlanConfig.wifiFairColor),
            (L10n.WiFi.poor.localized, FloorPlanConfig.wifiPoorColor)
        ]

        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: UIColor.label
        ]
        let labelWidth = items.map { $0.0.size(withAttributes: attributes).width }.max() ?? 0
        let bgRect = CGRect(x: legendX - 8, y: legendY - 8, width: labelWidth + dotSize + 24,
                            height: CGFloat(items.count) * spacing + 8)
        UIColor.systemBackground.withAlphaComponent(0.92).setFill()
        UIBezierPath(roundedRect: bgRect, cornerRadius: 10).fill()

        for (index, item) in items.enumerated() {
            let y = legendY + CGFloat(index) * spacing

            // Draw colored dot
            context.setFillColor(item.1.cgColor)
            context.fillEllipse(in: CGRect(x: legendX, y: y, width: dotSize, height: dotSize))

            // Draw label
            item.0.draw(at: CGPoint(x: legendX + dotSize + 6, y: y - 1), withAttributes: attributes)
        }
    }

    private func drawTransformIndicator(in context: CGContext) {
        var indicators: [String] = []

        if zoomScale != 1.0 {
            indicators.append(String(format: "%.0f%%", zoomScale * 100))
        }

        if rotationAngle != 0.0 {
            let degrees = Int(rotationAngle * 180 / .pi) % 360
            indicators.append(String(format: "%d°", degrees))
        }

        let text = indicators.joined(separator: " • ")
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: UIColor.secondaryLabel
        ]
        let size = text.size(withAttributes: attributes)
        let point = CGPoint(x: bounds.width - size.width - 16, y: bounds.height - size.height - 16)
        text.draw(at: point, withAttributes: attributes)
    }

    private func drawElement(_ element: FloorPlanElement, in context: CGContext) {
        let transformedRect = transformRect(element.rect)

        context.saveGState()

        // Apply rotation around center
        let center = CGPoint(x: transformedRect.midX, y: transformedRect.midY)
        context.translateBy(x: center.x, y: center.y)
        context.rotate(by: element.rotation)
        context.translateBy(x: -center.x, y: -center.y)

        switch element.type {
        case .wall:
            drawWall(rect: transformedRect, in: context)
        case .door:
            // The scan doesn't indicate hinge handing. Draw a conventional swing
            // toward the room interior so an exterior door isn't clipped.
            let box = transformRect(floorPlanData?.boundingBox ?? .zero)
            let inward = -(box.midX - center.x) * sin(element.rotation) + (box.midY - center.y) * cos(element.rotation)
            if inward < 0 {
                context.translateBy(x: 0, y: 2 * center.y)
                context.scaleBy(x: 1, y: -1)
            }
            drawDoor(rect: transformedRect, in: context)
        case .window:
            drawWindow(rect: transformedRect, in: context)
        case .opening:
            drawOpening(rect: transformedRect, in: context)
        case .object(let category):
            drawObject(rect: transformedRect, category: category, label: element.label, in: context)
        }

        context.restoreGState()
    }

    private func transformRect(_ rect: CGRect) -> CGRect {
        CGRect(
            x: rect.origin.x * FloorPlanConfig.metersToPoints * scale + offset.x,
            y: rect.origin.y * FloorPlanConfig.metersToPoints * scale + offset.y,
            width: rect.width * FloorPlanConfig.metersToPoints * scale,
            height: rect.height * FloorPlanConfig.metersToPoints * scale
        )
    }

    private func drawWall(rect: CGRect, in context: CGContext) {
        var body = rect
        if rect.width >= rect.height {
            body.size.height = max(rect.height, FloorPlanConfig.wallThickness)
            body.size.width += FloorPlanConfig.wallThickness
        } else {
            body.size.width = max(rect.width, FloorPlanConfig.wallThickness)
            body.size.height += FloorPlanConfig.wallThickness
        }
        body.origin = CGPoint(x: rect.midX - body.width / 2, y: rect.midY - body.height / 2)
        context.setFillColor(FloorPlanConfig.wallColor.cgColor)
        context.fill(body)
    }

    private func clearWall(_ rect: CGRect, in context: CGContext) {
        let depth = max(rect.height, FloorPlanConfig.wallThickness) + 2
        context.setFillColor(FloorPlanConfig.backgroundColor.cgColor)
        context.fill(CGRect(x: rect.minX, y: rect.midY - depth / 2, width: rect.width, height: depth))
    }

    private func drawDoor(rect: CGRect, in context: CGContext) {
        clearWall(rect, in: context)
        let hinge = CGPoint(x: rect.minX, y: rect.midY)
        context.setStrokeColor(FloorPlanConfig.accentColor.cgColor)
        context.setLineWidth(2)
        context.move(to: hinge)
        context.addLine(to: CGPoint(x: hinge.x, y: hinge.y + rect.width))
        context.strokePath()
        context.setLineWidth(1)
        context.setLineDash(phase: 0, lengths: [3, 2])
        context.addArc(center: hinge, radius: rect.width, startAngle: 0, endAngle: .pi / 2, clockwise: false)
        context.strokePath()
    }

    private func drawWindow(rect: CGRect, in context: CGContext) {
        clearWall(rect, in: context)
        let depth = max(rect.height, FloorPlanConfig.wallThickness)
        let frame = CGRect(x: rect.minX, y: rect.midY - depth / 2, width: rect.width, height: depth)
        context.setStrokeColor(FloorPlanConfig.accentColor.cgColor)
        context.setFillColor(FloorPlanConfig.accentColor.withAlphaComponent(0.12).cgColor)
        context.fill(frame)
        context.setLineWidth(1.4)
        context.stroke(frame)
        context.move(to: CGPoint(x: frame.midX, y: frame.minY))
        context.addLine(to: CGPoint(x: frame.midX, y: frame.maxY))
        context.strokePath()
    }

    private func drawOpening(rect: CGRect, in context: CGContext) {
        clearWall(rect, in: context)
        context.setStrokeColor(UIColor.secondaryLabel.cgColor)
        context.setLineWidth(1)
        context.setLineDash(phase: 0, lengths: [4, 4])
        context.move(to: CGPoint(x: rect.minX, y: rect.midY))
        context.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        context.strokePath()
    }

    private func drawObject(rect: CGRect, category: String, label: String?, in context: CGContext) {
        let ink = FloorPlanConfig.wallColor
        let radius = min(5, min(rect.width, rect.height) / 5)
        let path = UIBezierPath(roundedRect: rect, cornerRadius: radius)
        FloorPlanConfig.backgroundColor.setFill()
        path.fill()
        ink.withAlphaComponent(0.08).setFill()
        path.fill()
        ink.withAlphaComponent(0.5).setStroke()
        path.lineWidth = 1.1
        path.stroke()

        // Architectural symbols are confined to the measured object footprint.
        guard min(rect.width, rect.height) > 10 else { return }
        let inset = rect.insetBy(dx: 3, dy: 3)
        context.setLineWidth(0.8)
        switch category.lowercased() {
        case "bed":
            let pillowWidth = (inset.width - 2) / 2
            for x in [inset.minX, inset.midX + 1] {
                let pillow = CGRect(x: x, y: inset.minY, width: pillowWidth, height: inset.height * 0.18)
                UIBezierPath(roundedRect: pillow, cornerRadius: 2).stroke()
            }
            let seam = inset.minY + inset.height * 0.28
            context.move(to: CGPoint(x: rect.minX, y: seam))
            context.addLine(to: CGPoint(x: rect.maxX, y: seam))
            context.strokePath()
        case "sofa", "chair":
            let seat = CGRect(x: inset.minX, y: inset.minY + inset.height * 0.2,
                              width: inset.width, height: inset.height * 0.8)
            UIBezierPath(roundedRect: seat, cornerRadius: 2).stroke()
        case "sink", "bathtub":
            UIBezierPath(roundedRect: inset, cornerRadius: min(inset.width, inset.height) / 3).stroke()
        case "stairs":
            for index in 1..<8 {
                let y = rect.minY + rect.height * CGFloat(index) / 8
                context.move(to: CGPoint(x: rect.minX, y: y))
                context.addLine(to: CGPoint(x: rect.maxX, y: y))
            }
            context.strokePath()
        default:
            break
        }

        guard showLabels, let label else { return }
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: FloorPlanConfig.labelFontSize, weight: .medium),
            .foregroundColor: ink
        ]
        let size = label.size(withAttributes: attributes)
        guard size.width <= rect.width - 8, size.height <= rect.height - 4 else { return }
        // Keep labels upright even when RoomPlan or the user turns the room.
        if context.ctm.a < 0 {
            context.translateBy(x: 2 * rect.midX, y: 2 * rect.midY)
            context.rotate(by: .pi)
        }
        let origin = CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2)
        label.draw(at: origin, withAttributes: attributes)
    }

    private func drawDimensions(data: FloorPlanData, in context: CGContext) {
        let dims = data.roomDimensions
        guard dims.width > 0, dims.depth > 0 else { return }
        let box = transformRect(data.boundingBox)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedDigitSystemFont(ofSize: FloorPlanConfig.dimensionFontSize, weight: .medium),
            .foregroundColor: FloorPlanConfig.wallColor
        ]

        func dimension(_ length: Float, span: CGFloat, center: CGPoint, angle: CGFloat) {
            let label = Measurement(value: Double(length), unit: UnitLength.meters)
                .formatted(.measurement(width: .abbreviated, usage: .asProvided, numberFormatStyle: .number.precision(.fractionLength(2))))
            let size = label.size(withAttributes: attributes)
            context.saveGState()
            context.translateBy(x: center.x, y: center.y)
            context.rotate(by: angle)
            context.setLineWidth(1)
            context.setStrokeColor(UIColor.tertiaryLabel.cgColor)
            for sign: CGFloat in [-1, 1] {
                let x = sign * span / 2
                context.move(to: CGPoint(x: x, y: -4))
                context.addLine(to: CGPoint(x: x, y: 4))
                context.move(to: CGPoint(x: x, y: 0))
                context.addLine(to: CGPoint(x: sign * (size.width / 2 + 8), y: 0))
            }
            if span > size.width + 24 { context.strokePath() } else { context.beginPath() }
            label.draw(at: CGPoint(x: -size.width / 2, y: -size.height / 2), withAttributes: attributes)
            context.restoreGState()
        }

        dimension(dims.width, span: box.width, center: CGPoint(x: box.midX, y: box.maxY + 23), angle: 0)
        dimension(dims.depth, span: box.height, center: CGPoint(x: box.maxX + 23, y: box.midY), angle: -.pi / 2)
    }

    // MARK: - UIGestureRecognizerDelegate

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        // Allow pinch, pan, and rotation to work simultaneously
        return true
    }
}
