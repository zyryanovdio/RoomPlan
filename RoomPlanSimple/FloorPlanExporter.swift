/*
See LICENSE folder for this sample's licensing information.

Abstract:
Exports floor plan data to SVG and DXF formats.
*/

import Foundation
import UIKit

/// Exports floor plan geometry to CAD-compatible formats
final class FloorPlanExporter {

    // MARK: - Export Formats

    enum ExportFormat: String, CaseIterable {
        case svg
        case dxf

        /// Localized display name for the format
        var localizedName: String {
            switch self {
            case .svg: return L10n.Export.svg.localized
            case .dxf: return L10n.Export.dxf.localized
            }
        }

        var fileExtension: String {
            switch self {
            case .svg: return "svg"
            case .dxf: return "dxf"
            }
        }
    }

    static func isExportable(_ data: FloorPlanData) -> Bool {
        data.hasUsableGeometry
    }

    private static func singleLine(_ text: String) -> String {
        let invalid = CharacterSet.controlCharacters.union(.newlines).union(CharacterSet(charactersIn: "\u{fffe}\u{ffff}"))
        return text.components(separatedBy: invalid).joined(separator: " ")
    }

    private static func xmlText(_ text: String) -> String {
        singleLine(text)
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    // MARK: - SVG Export

    static func exportToSVG(
        data: FloorPlanData, wifiSamples: [WiFiSample] = [],
        includeDimensions: Bool = true, includeLabels: Bool = true
    ) -> String {
        guard isExportable(data) else { return "" }
        let bounds = data.boundingBox
        let scale: CGFloat = 100 // pixels per meter
        let padding: CGFloat = 50
        let width = bounds.width * scale
        let height = bounds.height * scale
        let canvasWidth = ceil(width + 2 * padding)
        let canvasHeight = ceil(height + 2 * padding)

        func tx(_ x: CGFloat) -> CGFloat { (x - bounds.minX) * scale }
        func ty(_ y: CGFloat) -> CGFloat { (y - bounds.minY) * scale }

        var svg = """
        <?xml version="1.0" encoding="UTF-8"?>
        <svg xmlns="http://www.w3.org/2000/svg" width="\(canvasWidth)" height="\(canvasHeight)"
             viewBox="0 0 \(canvasWidth) \(canvasHeight)">
        <title>\(xmlText(L10n.FloorPlan.title.localized))</title>
        <style>
            .wall { fill: #1a2e47; stroke: #1a2e47; stroke-width: 5; }
            .door { fill: none; stroke: #006ccc; stroke-width: 4; }
            .window { fill: #cce8ff; stroke: #0085db; stroke-width: 4; }
            .opening { fill: none; stroke: #909fb0; stroke-width: 3; stroke-dasharray: 5 5; }
            .object { fill: #e7eff8; stroke: #72849a; stroke-width: 1; }
            text { font: 12px sans-serif; fill: #1a2e47; text-anchor: middle; }
            .dimension { stroke: #72849a; stroke-width: 1; }
        </style>
        <g transform="translate(\(padding), \(padding))">

        """

        for element in data.elements {
            let points = element.planCorners
            let kind = element.layer.svgClass
            if element.rect.isEmpty {
                // SVG ignores zero-height rectangles. A RoomPlan surface represents
                // a plane, so encode its two distinct corners as a line.
                let a = points[0]
                let b = points[2]
                svg += #"<line class="\#(kind)" x1="\#(tx(a.x))" y1="\#(ty(a.y))" x2="\#(tx(b.x))" y2="\#(ty(b.y))"/>"# + "\n"
            } else {
                let vertices = points.map { "\(tx($0.x)),\(ty($0.y))" }.joined(separator: " ")
                svg += #"<polygon class="\#(kind)" points="\#(vertices)"/>"# + "\n"
            }
            if includeLabels, case .object = element.type, let label = element.label {
                let cx = tx(element.rect.midX)
                let cy = ty(element.rect.midY)
                svg += #"<text class="label" x="\#(cx)" y="\#(cy + 4)">\#(xmlText(label))</text>"# + "\n"
            }
        }

        if includeDimensions, data.roomDimensions.width > 0, data.roomDimensions.depth > 0 {
            let roomWidth = String(format: "%.2f m", data.roomDimensions.width)
            let roomDepth = String(format: "%.2f m", data.roomDimensions.depth)
            svg += """
            <line class="dimension" x1="0" y1="\(height + 22)" x2="\(width)" y2="\(height + 22)"/>
            <text x="\(width / 2)" y="\(height + 40)">\(roomWidth)</text>
            <line class="dimension" x1="\(width + 22)" y1="0" x2="\(width + 22)" y2="\(height)"/>
            <text transform="translate(\(width + 40), \(height / 2)) rotate(-90)">\(roomDepth)</text>

            """
        }

        for sample in wifiSamples where sample.position.x.isFinite && sample.position.z.isFinite {
            let x = tx(CGFloat(sample.position.x))
            let y = ty(CGFloat(sample.position.z))
            let color = sample.signalQuality.color
            let source = sample.isSimulated == true ? "simulated" : "unknown"
            svg += #"<circle cx="\#(x)" cy="\#(y)" r="4" fill="\#(color)" data-source="\#(source)" stroke="gray" stroke-width="0.5" opacity="0.8"/>"# + "\n"
        }

        return svg + "</g>\n</svg>\n"
    }

    // MARK: - DXF Export

    fileprivate enum Layer: String, CaseIterable {
        case base = "0", wall = "WALLS", door = "DOORS", window = "WINDOWS"
        case opening = "OPENINGS", object = "OBJECTS", dimension = "DIMENSIONS"
        case wifi = "WIFI", simulatedWiFi = "WIFI_SIMULATED"

        var svgClass: String { String(rawValue.lowercased().dropLast()) }

        var color: Int {
            switch self {
            case .base, .wall, .wifi, .simulatedWiFi: return 7
            case .door: return 3
            case .window: return 5
            case .opening, .object: return 8
            case .dimension: return 1
            }
        }
    }

    static func exportToDXF(
        data: FloorPlanData, wifiSamples: [WiFiSample] = [],
        includeDimensions: Bool = true, includeLabels: Bool = true
    ) -> String {
        guard isExportable(data) else { return "" }
        let bounds = data.boundingBox
        // CAD uses a bottom-left origin, unlike UIKit and SVG.
        func tx(_ x: CGFloat) -> CGFloat { x - bounds.minX }
        func ty(_ y: CGFloat) -> CGFloat { bounds.maxY - y }

        // DXF 2007 supports UTF-8 labels. Each group code/value pair occupies
        // exactly two lines, including user-supplied strings.
        var dxf = "0\nSECTION\n2\nHEADER\n9\n$ACADVER\n1\nAC1021\n9\n$INSUNITS\n70\n6\n0\nENDSEC\n"
        dxf += "0\nSECTION\n2\nTABLES\n0\nTABLE\n2\nLAYER\n100\nAcDbSymbolTable\n70\n\(Layer.allCases.count)\n"
        for layer in Layer.allCases {
            dxf += "0\nLAYER\n100\nAcDbSymbolTableRecord\n100\nAcDbLayerTableRecord\n"
            dxf += "2\n\(layer.rawValue)\n70\n0\n62\n\(layer.color)\n6\nCONTINUOUS\n"
        }
        dxf += "0\nENDTAB\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n"

        func entity(_ type: String, layer: Layer) {
            dxf += "0\n\(type)\n100\nAcDbEntity\n8\n\(layer.rawValue)\n"
        }
        func text(_ label: String, layer: Layer, x: CGFloat, y: CGFloat, angle: Int = 0) {
            entity("TEXT", layer: layer)
            let height = layer == .dimension ? 0.2 : 0.15
            dxf += "100\nAcDbText\n10\n\(x)\n20\n\(y)\n40\n\(height)\n1\n\(singleLine(label))\n"
            dxf += "50\n\(angle)\n72\n1\n11\n\(x)\n21\n\(y)\n100\nAcDbText\n73\n2\n"
        }

        for element in data.elements {
            let points = element.planCorners
            if element.rect.isEmpty {
                entity("LINE", layer: element.layer)
                dxf += "100\nAcDbLine\n10\n\(tx(points[0].x))\n20\n\(ty(points[0].y))\n"
                dxf += "11\n\(tx(points[2].x))\n21\n\(ty(points[2].y))\n"
            } else {
                entity("LWPOLYLINE", layer: element.layer)
                dxf += "100\nAcDbPolyline\n90\n4\n70\n1\n"
                for point in points {
                    dxf += "10\n\(tx(point.x))\n20\n\(ty(point.y))\n"
                }
            }
            if includeLabels, case .object = element.type, let label = element.label {
                text(label, layer: .object, x: tx(element.rect.midX), y: ty(element.rect.midY))
            }
        }

        if includeDimensions, data.roomDimensions.width > 0, data.roomDimensions.depth > 0 {
            let roomWidth = String(format: "%.2f m", data.roomDimensions.width)
            let roomDepth = String(format: "%.2f m", data.roomDimensions.depth)
            text(roomWidth, layer: .dimension, x: bounds.width / 2, y: -0.3)
            text(roomDepth, layer: .dimension, x: bounds.width + 0.3, y: bounds.height / 2, angle: 90)
        }

        for sample in wifiSamples where sample.position.x.isFinite && sample.position.z.isFinite {
            let x = tx(CGFloat(sample.position.x))
            let y = ty(CGFloat(sample.position.z))
            let color: Int
            switch sample.signalQuality {
            case .excellent: color = 3
            case .good: color = 2
            case .fair: color = 30
            case .poor: color = 1
            }
            entity("CIRCLE", layer: sample.isSimulated == true ? .simulatedWiFi : .wifi)
            dxf += "62\n\(color)\n100\nAcDbCircle\n10\n\(x)\n20\n\(y)\n40\n0.1\n"
        }

        return dxf + "0\nENDSEC\n0\nEOF\n"
    }

    // MARK: - Export to File

    static func export(
        data: FloorPlanData, format: ExportFormat, includeDimensions: Bool = true,
        wifiSamples: [WiFiSample] = [], includeLabels: Bool = true
    ) throws -> URL {
        let content: String
        switch format {
        case .svg:
            content = exportToSVG(data: data, wifiSamples: wifiSamples, includeDimensions: includeDimensions, includeLabels: includeLabels)
        case .dxf:
            content = exportToDXF(data: data, wifiSamples: wifiSamples, includeDimensions: includeDimensions, includeLabels: includeLabels)
        }
        guard !content.isEmpty else { throw RoomCaptureError.noScanData }

        let fileName = "FloorPlan_\(UUID().uuidString).\(format.fileExtension)"
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        try content.write(to: fileURL, atomically: true, encoding: .utf8)
        return fileURL
    }
}

private extension FloorPlanElement {
    var layer: FloorPlanExporter.Layer {
        switch type {
        case .wall: return .wall
        case .door: return .door
        case .window: return .window
        case .opening: return .opening
        case .object: return .object
        }
    }
}
