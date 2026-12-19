import UIKit

/// A cutaway of a 5 × 4 m living room. The example uses the same viewer and
/// exporters as a scan, but its files never enter the user's library or iCloud.
@MainActor
enum ExampleRoom {
    static var title: String { "roomType.livingRoom".localized }
    static let area: Float = 20
    static let width: Float = 5
    static let depth: Float = 4
    nonisolated static let height: Float = 2.58

    static var measurements: String {
        let formatter = MeasurementFormatter()
        formatter.unitOptions = .providedUnit
        formatter.numberFormatter.maximumFractionDigits = 1
        let floor = formatter.string(from: Measurement(value: Double(area), unit: UnitArea.squareMeters))
        let length = formatter.string(from: Measurement(value: Double(depth), unit: UnitLength.meters))
        return "\(floor)   ·   \(width.formatted()) × \(length)"
    }

    static var plan: FloorPlanData {
        func element(_ type: FloorPlanElement.ElementType, _ x: CGFloat, _ z: CGFloat,
                     _ width: CGFloat, _ depth: CGFloat = 0, angle: CGFloat = 0,
                     height: Float = ExampleRoom.height) -> FloorPlanElement {
            let rect = CGRect(x: x - width / 2, y: z - depth / 2, width: width, height: depth)
            let label: String?
            if case let .object(category) = type {
                label = "object.\(category)".localized
            } else {
                label = nil
            }
            return FloorPlanElement(rect: rect, rotation: angle, type: type, label: label, height: height)
        }
        let elements = [
            element(.wall, 0, -2, 5), element(.wall, 0, 2, 5),
            element(.wall, -2.5, 0, 4, angle: .pi / 2), element(.wall, 2.5, 0, 4, angle: .pi / 2),
            element(.window, -2.5, -0.125, 2.75, angle: .pi / 2, height: 1.74),
            element(.door, -1.08, 2, 0.94, height: 2.1),
            element(.object(category: "sofa"), 0, -1.39, 2.74, 1.05, height: 1.08),
            element(.object(category: "table"), 0, 0.23, 1.18, 0.68, height: 0.51),
            element(.object(category: "chair"), 1.796, 0.62, 0.93, 0.95, angle: 0.56, height: 1),
            element(.object(category: "table"), -1.866, -1.32, 0.68, 0.68, height: 0.62),
            element(.object(category: "storage"), -2.16, 1.665, 0.62, 0.48, height: 0.65)
        ]
        return FloorPlanData(elements: elements, boundingBox: CGRect(x: -2.5, y: -2, width: 5, height: 4),
                             roomDimensions: (width, height, depth))
    }

    static func prepare() throws -> (room: SavedRoom, storage: RoomStorageManager) {
        guard let model = Bundle.main.url(forResource: "LivingRoom", withExtension: "usdz") else {
            throw CocoaError(.fileNoSuchFile)
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("RoomPlanExample", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let id = UUID()
        let room = SavedRoom(id: id, name: title, date: Date(), wallCount: 4, doorCount: 1, windowCount: 1,
                             objectCount: 5, floorArea: area, roomWidth: width, roomHeight: height, roomDepth: depth,
                             usdzFileName: "\(id).usdz", floorPlanFileName: "\(id)_floorplan.png",
                             roomType: .livingRoom, roomTypeConfidence: 1)
        let storage = RoomStorageManager(localDirectory: directory)
        try storage.persistRoom(room, floorPlan: plan) { url in
            try FileManager.default.copyItem(at: model, to: url)
        }
        return (room, storage)
    }
}
