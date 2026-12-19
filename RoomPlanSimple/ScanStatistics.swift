/*
See LICENSE folder for this sample's licensing information.

Abstract:
Scan statistics and room geometry utilities (Issue #14 - extracted component).
*/

import RoomPlan
import simd

// MARK: - Scan Statistics

struct ScanStatistics: Sendable {
    var wallCount: Int = 0
    var doorCount: Int = 0
    var windowCount: Int = 0
    var objectCount: Int = 0
    var openingCount: Int = 0
    var floorArea: Float = 0

    // Room dimensions
    var roomWidth: Float = 0
    var roomHeight: Float = 0
    var roomDepth: Float = 0

    // Calculated values
    var wallArea: Float = 0
    var volume: Float = 0

    var totalElements: Int {
        wallCount + doorCount + windowCount + objectCount + openingCount
    }

    var summary: String {
        var parts: [String] = []
        let appLanguage = AppSettings.shared.appLanguage
        let english = appLanguage == .english || (appLanguage == .system && Bundle.main.preferredLocalizations.first?.hasPrefix("en") == true)
        func addCount(_ count: Int, _ key: String, singular: String) {
            guard count > 0 else { return }
            parts.append(english && count == 1 ? "1 \(singular)" : key.localized(count))
        }
        addCount(wallCount, L10n.SavedRooms.walls, singular: "wall")
        addCount(doorCount, L10n.SavedRooms.doors, singular: "door")
        addCount(windowCount, L10n.SavedRooms.windows, singular: "window")
        addCount(objectCount, L10n.SavedRooms.objects, singular: "object")
        if openingCount > 0 { parts.append("\(L10n.Stats.openingCount.localized) · \(openingCount)") }
        if floorArea > 0 { parts.append(L10n.SavedRooms.area.localized(floorArea)) }
        return parts.isEmpty ? AppConstants.Strings.noElementsDetected : parts.joined(separator: ", ")
    }

    var detailedSummary: String {
        var lines: [String] = []
        if roomWidth > 0, roomDepth > 0 {
            lines.append(L10n.SavedRooms.dimensions.localized(roomWidth, roomDepth))
        }
        func addMeasurement(_ key: String, _ value: Float, _ unit: Unit) {
            guard value > 0 else { return }
            let formatter = MeasurementFormatter()
            formatter.unitOptions = .providedUnit
            formatter.numberFormatter.maximumFractionDigits = 2
            let measurement = Measurement(value: Double(value), unit: unit)
            lines.append("\(key.localized)  \(formatter.string(from: measurement))")
        }
        addMeasurement(L10n.Stats.height, roomHeight, UnitLength.meters)
        addMeasurement(L10n.Stats.floorArea, floorArea, UnitArea.squareMeters)
        addMeasurement(L10n.Stats.wallArea, wallArea, UnitArea.squareMeters)
        addMeasurement(L10n.Stats.volume, volume, UnitVolume.cubicMeters)
        if totalElements > 0 {
            var counts = self
            counts.floorArea = 0
            lines.append("")
            lines.append(counts.summary)
        }
        return lines.joined(separator: "\n")
    }

    static func from(_ room: CapturedRoom) -> ScanStatistics {
        var stats = ScanStatistics()
        stats.wallCount = room.walls.count
        stats.doorCount = room.doors.count
        stats.windowCount = room.windows.count
        stats.openingCount = room.openings.count
        stats.objectCount = room.objects.count

        // Get dimensions
        let bbox = RoomGeometry.getBoundingBox(from: room)
        stats.roomWidth = bbox.width
        stats.roomHeight = bbox.height
        stats.roomDepth = bbox.depth

        // Calculate areas
        stats.floorArea = RoomGeometry.calculateApproximateFloorArea(from: room)
        stats.wallArea = RoomGeometry.calculateWallArea(from: room)
        stats.volume = stats.floorArea * stats.roomHeight

        return stats
    }
}

// MARK: - Room Geometry Utilities (Issue #19)

enum RoomGeometry {

    /// A floor polygon can be concave and RoomPlan reports its corners in local
    /// coordinates. The magnitude of the vector area is invariant under rotation.
    static func polygonArea(_ corners: [SIMD3<Float>]) -> Float {
        guard corners.count >= 3, let origin = corners.first else { return 0 }
        var normal = SIMD3<Float>.zero
        for i in 1..<(corners.count - 1) {
            normal += simd_cross(corners[i] - origin, corners[i + 1] - origin)
        }
        let area = simd_length(normal) / 2
        return area.isFinite ? area : 0
    }

    static func calculateApproximateFloorArea(from room: CapturedRoom) -> Float {
        let measuredArea = room.floors.reduce(Float.zero) { $0 + polygonArea($1.polygonCorners) }
        if measuredArea > 0 { return measuredArea }
        // Incomplete scans may only have walls. Use their projected extents
        // as an approximation rather than adding each wall's length to both axes.
        let bounds = getBoundingBox(from: room)
        return bounds.width * bounds.depth
    }

    static func getBoundingBox(from room: CapturedRoom) -> (width: Float, height: Float, depth: Float) {
        guard !room.walls.isEmpty else { return (0, 0, 0) }

        let walls = room.walls.map { FloorPlanElement.surface($0, type: .wall) }
        let bounds = FloorPlanData.calculateBoundingBox(elements: walls)
        var minY: Float = .greatestFiniteMagnitude
        var maxY: Float = -.greatestFiniteMagnitude
        for wall in room.walls {
            let centerY = wall.transform.columns.3.y
            let halfHeight = wall.dimensions.y / 2
            minY = min(minY, centerY - halfHeight)
            maxY = max(maxY, centerY + halfHeight)
        }
        return (Float(bounds.width), maxY - minY, Float(bounds.height))
    }

    /// Get center point of room
    static func getRoomCenter(from room: CapturedRoom) -> SIMD3<Float>? {
        guard !room.walls.isEmpty else { return nil }

        var sum = SIMD3<Float>.zero
        for wall in room.walls {
            sum += SIMD3<Float>(
                wall.transform.columns.3.x,
                wall.transform.columns.3.y,
                wall.transform.columns.3.z
            )
        }

        return sum / Float(room.walls.count)
    }

    /// Calculate total wall surface area
    static func calculateWallArea(from room: CapturedRoom) -> Float {
        var totalArea: Float = 0

        for wall in room.walls {
            // Wall area = width * height (x and y dimensions)
            let area = wall.dimensions.x * wall.dimensions.y
            totalArea += area
        }

        return totalArea
    }

    /// Get perimeter of room (sum of wall lengths)
    static func calculatePerimeter(from room: CapturedRoom) -> Float {
        var perimeter: Float = 0

        for wall in room.walls {
            perimeter += wall.dimensions.x
        }

        return perimeter
    }
}
