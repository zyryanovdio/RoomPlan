import XCTest
import UIKit
import simd
@testable import RoomPlanSimple

final class FloorPlanExportTests: XCTestCase {
    private let label = "Стол <A&B>\u{1}\r\n0\nENDSEC"
    private var plan: FloorPlanData {
        let elements = [
            FloorPlanElement(rect: CGRect(x: -2, y: -1, width: 4, height: 0), rotation: 0, type: .wall, label: nil),
            FloorPlanElement(rect: CGRect(x: 1, y: 0, width: 2, height: 0), rotation: .pi / 2, type: .opening, label: nil),
            FloorPlanElement(rect: CGRect(x: -1, y: -0.5, width: 2, height: 1), rotation: .pi / 4,
                             type: .object(category: "table"), label: label, height: 0.75)
        ]
        return FloorPlanData(elements: elements, boundingBox: CGRect(x: -2, y: -1, width: 4, height: 3),
                             roomDimensions: (4, 2.5, 3))
    }

    private var sample: WiFiSample {
        WiFiSample(id: UUID(), timestamp: Date(), ssid: "PrivateNetwork", bssid: "HiddenID",
                   rssi: -42, position: .init(x: -1, y: 1.5, z: 0.5))
    }

    func testConcaveFloorAreaIsIndependentOfSurfaceCoordinates() {
        // 4 x 3 rectangle minus a 2 x 2 cutout.
        let corners: [SIMD3<Float>] = [
            [10, 4, 12], [14, 4, 12], [14, 4, 13], [12, 4, 13], [12, 4, 15], [10, 4, 15]
        ]
        XCTAssertEqual(RoomGeometry.polygonArea(corners), 8, accuracy: 0.001)
        XCTAssertEqual(RoomGeometry.polygonArea(corners.map { [$0.x, $0.z, $0.y] }), 8, accuracy: 0.001)
        XCTAssertEqual(RoomGeometry.polygonArea([]), 0)
    }

    func testProjectionPreservesRotationHeightAndThinWalls() throws {
        var transform = matrix_identity_float4x4
        transform.columns.0 = [0, 0, 1, 0]
        transform.columns.2 = [-1, 0, 0, 0]
        transform.columns.3 = [2, 1.5, -1, 1]
        let wall = FloorPlanElement.projected(transform: transform, dimensions: [4, 3, 0], type: .wall, label: nil)
        let box = FloorPlanData.calculateBoundingBox(elements: [wall])
        XCTAssertEqual(box.minX, 2, accuracy: 0.0001)
        XCTAssertEqual(box.minY, -3, accuracy: 0.0001)
        XCTAssertEqual(box.height, 4, accuracy: 0.0001)
        XCTAssertEqual(box.width, 0, accuracy: 0.0001)
        let copy = try JSONDecoder().decode(FloorPlanElement.self, from: JSONEncoder().encode(wall))
        XCTAssertEqual(copy.height, 3)
        let legacy = FloorPlanData(elements: [wall], boundingBox: wall.rect, roomDimensions: (0, 3, 4))
        let restored = try JSONDecoder().decode(FloorPlanData.self, from: JSONEncoder().encode(legacy))
        XCTAssertEqual(restored.boundingBox, box)
        XCTAssertTrue(FloorPlanExporter.isExportable(restored))
    }

    func testSVGIsWellFormedWithLocalizedLabelsAndZeroDepthSurfaces() {
        let svg = FloorPlanExporter.exportToSVG(data: plan, wifiSamples: [sample])
        let parser = XMLParser(data: Data(svg.utf8))
        XCTAssertTrue(parser.parse(), String(describing: parser.parserError))
        XCTAssertTrue(svg.contains(#"<line class="wall""#))
        XCTAssertTrue(svg.contains(#"<line class="opening""#))
        XCTAssertTrue(svg.contains(#"<polygon class="object""#))
        XCTAssertTrue(svg.contains("Стол &lt;A&amp;B&gt;"))
        XCTAssertTrue(svg.contains(#"<circle cx="100.0" cy="150.0""#))
        XCTAssertFalse(svg.contains("PrivateNetwork"))
        XCTAssertFalse(svg.contains("HiddenID"))
    }

    func testDXFUsesRotatedCoordinatesAndProperlyDelimitedLabels() throws {
        let dxf = FloorPlanExporter.exportToDXF(data: plan, wifiSamples: [sample])
        let lines = dxf.split(separator: "\n")
        XCTAssertEqual(lines.count % 2, 0)
        for index in stride(from: 0, to: lines.count, by: 2) {
            XCTAssertNotNil(Int(lines[index]), "Expected a group code at line \(index + 1)")
        }
        XCTAssertTrue(dxf.contains("\n2\nOPENINGS\n"))
        XCTAssertTrue(dxf.contains("\n2\nWIFI\n"))
        XCTAssertTrue(dxf.contains("\n8\nWIFI\n"))
        XCTAssertTrue(dxf.contains("Стол <A&B>"))
        XCTAssertEqual(dxf.components(separatedBy: "\n0\nENDSEC\n").count - 1, 3)
        let opening = try XCTUnwrap(dxf.components(separatedBy: "\n8\nOPENINGS\n100\nAcDbLine\n").dropFirst().first)
        let coordinates = opening.split(separator: "\n")
        guard coordinates.count >= 8 else { return XCTFail("Missing DXF line coordinates") }
        let values = stride(from: 1, to: 8, by: 2).compactMap { Double(coordinates[$0]) }
        XCTAssertEqual(values.count, 4)
        for (actual, expected) in zip(values, [4.0, 3.0, 4.0, 1.0]) {
            XCTAssertEqual(actual, expected, accuracy: 1e-6)
        }
    }

    func testVectorFormatsHonorPreviewTogglesAndSkipInvalidSamples() {
        let invalid = WiFiSample(id: UUID(), timestamp: Date(), ssid: nil, bssid: nil,
                                 rssi: -40, position: .init(x: .nan, y: 1, z: 0))
        let svg = FloorPlanExporter.exportToSVG(data: plan, wifiSamples: [invalid], includeDimensions: false, includeLabels: false)
        let dxf = FloorPlanExporter.exportToDXF(data: plan, wifiSamples: [invalid], includeDimensions: false, includeLabels: false)
        XCTAssertFalse(svg.contains("<text "))
        XCTAssertFalse(svg.contains("<circle "))
        XCTAssertFalse(dxf.contains("\n0\nTEXT\n"))
        XCTAssertFalse(dxf.contains("\n0\nCIRCLE\n"))
    }

    @MainActor
    func testPNGIsFullResolutionAndRespectsLayers() async throws {
        let plan = ExampleRoom.plan
        let size = CGSize(width: 320, height: 240)
        let png = try FloorPlanView.pngData(for: plan, size: size)
        let preview = try XCTUnwrap(UIImage(data: png)?.cgImage)
        XCTAssertEqual(preview.width, 640)
        XCTAssertEqual(preview.height, 480)
        let plain = try FloorPlanView.pngData(for: plan, size: size, includeDimensions: false, includeLabels: false)
        XCTAssertNotEqual(png, plain)
        XCTAssertThrowsError(try FloorPlanView.pngData(for: plan, size: .zero))
    }

    @MainActor
    func testIFCWriterProducesSTEPWithQuotedProjectName() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".ifc")
        defer { try? FileManager.default.removeItem(at: url) }
        try IfcExportBridge.writeIFC(from: ExampleRoom.plan, to: url, roomName: "Alex's room")
        let step = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(step.hasPrefix("ISO-10303-21;"))
        XCTAssertTrue(step.contains("IFCPROJECT("))
        XCTAssertTrue(step.contains("Alex''s room"))
        XCTAssertTrue(step.contains("IFCWALL"))
        XCTAssertTrue(step.contains("END-ISO-10303-21;"))
    }

    func testInvalidGeometryRejectedBeforeFileOrFFIWrites() {
        for box in [CGRect.null, CGRect.infinite, CGRect.zero] {
            let invalid = FloorPlanData(elements: plan.elements, boundingBox: box, roomDimensions: (4, 2.5, 3))
            XCTAssertThrowsError(try FloorPlanExporter.export(data: invalid, format: .svg))
            XCTAssertThrowsError(try FloorPlanExporter.export(data: invalid, format: .dxf))
            XCTAssertTrue(IfcExportBridge.generateIFC(from: invalid).isEmpty)
        }
        let badElement = FloorPlanElement(rect: plan.boundingBox, rotation: .nan, type: .wall, label: nil)
        let invalid = FloorPlanData(elements: [badElement], boundingBox: plan.boundingBox, roomDimensions: (4, 2.5, 3))
        XCTAssertFalse(FloorPlanExporter.isExportable(invalid))
    }

    func testBackToBackExportsDoNotOverwritePendingShares() throws {
        let first = try FloorPlanExporter.export(data: plan, format: .svg, includeDimensions: false)
        defer { try? FileManager.default.removeItem(at: first) }
        let second = try FloorPlanExporter.export(data: plan, format: .svg, wifiSamples: [sample])
        defer { try? FileManager.default.removeItem(at: second) }
        XCTAssertNotEqual(first, second)
        XCTAssertFalse(try String(contentsOf: first, encoding: .utf8).contains("<circle "))
        XCTAssertTrue(try String(contentsOf: second, encoding: .utf8).contains("<circle "))
    }
}
