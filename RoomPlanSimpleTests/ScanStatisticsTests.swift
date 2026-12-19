/*
See LICENSE folder for this sample's licensing information.

Abstract:
Unit tests for ScanStatistics and RoomGeometry utilities.
*/

import XCTest
@testable import RoomPlanSimple

final class ScanStatisticsTests: XCTestCase {

    // MARK: - ScanStatistics Tests

    func testEmptyStatisticsSummary() {
        let stats = ScanStatistics()
        XCTAssertEqual(stats.summary, AppConstants.Strings.noElementsDetected)
    }

    func testStatisticsSummaryWithWalls() {
        var stats = ScanStatistics()
        stats.wallCount = 4
        XCTAssertEqual(stats.summary, L10n.SavedRooms.walls.localized(4))
    }

    func testStatisticsSummarySingular() {
        var stats = ScanStatistics()
        stats.wallCount = 1
        stats.doorCount = 1
        if L10n.SavedRooms.walls.localized(2) == "2 walls" {
            XCTAssertEqual(stats.summary, "1 wall, 1 door")
        } else {
            XCTAssertTrue(stats.summary.contains(L10n.SavedRooms.walls.localized(1)))
            XCTAssertTrue(stats.summary.contains(L10n.SavedRooms.doors.localized(1)))
        }
    }

    func testStatisticsSummaryWithFloorArea() {
        var stats = ScanStatistics()
        stats.floorArea = 25.5
        let expected = 25.5.formatted(.number.precision(.fractionLength(1)))
        XCTAssertTrue(stats.summary.contains(expected), stats.summary)
        XCTAssertEqual(stats.summary, L10n.SavedRooms.area.localized(stats.floorArea))
    }

    func testStatisticsSummaryMultipleElements() {
        var stats = ScanStatistics()
        stats.wallCount = 4
        stats.doorCount = 2
        stats.windowCount = 3
        stats.objectCount = 5

        let summary = stats.summary
        XCTAssertTrue(summary.contains(L10n.SavedRooms.walls.localized(4)))
        XCTAssertTrue(summary.contains(L10n.SavedRooms.doors.localized(2)))
        XCTAssertTrue(summary.contains(L10n.SavedRooms.windows.localized(3)))
        XCTAssertTrue(summary.contains(L10n.SavedRooms.objects.localized(5)))
    }

    func testTotalElements() {
        var stats = ScanStatistics()
        stats.wallCount = 4
        stats.doorCount = 2
        stats.windowCount = 1
        stats.objectCount = 3
        stats.openingCount = 2

        XCTAssertEqual(stats.totalElements, 12)
    }

    func testTotalElementsEmpty() {
        let stats = ScanStatistics()
        XCTAssertEqual(stats.totalElements, 0)
    }
}
