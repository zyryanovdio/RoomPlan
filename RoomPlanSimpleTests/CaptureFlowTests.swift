import XCTest
import UIKit
@testable import RoomPlanSimple

final class CaptureFlowTests: XCTestCase {
    func testReturningFromFloorPlanCannotRestartOrResaveScan() {
        var phase = CapturePhase.idle
        XCTAssertTrue(phase.advance(to: .authorizing))
        XCTAssertTrue(phase.advance(to: .scanning))
        XCTAssertTrue(phase.advance(to: .processing))
        XCTAssertFalse(phase.advance(to: .processing))
        XCTAssertTrue(phase.advance(to: .ready))
        XCTAssertFalse(phase.advance(to: .authorizing))
        XCTAssertFalse(phase.advance(to: .ready))
        XCTAssertFalse(phase.advance(to: .failed))
        XCTAssertEqual(phase, .ready)
    }

    func testCancellationRejectsDelayedPermissionAndResultCallbacks() {
        for original in [CapturePhase.authorizing, .scanning, .processing, .ready, .failed] {
            var phase = original
            XCTAssertTrue(phase.advance(to: .closed))
            for callback in [CapturePhase.scanning, .processing, .ready, .failed] {
                XCTAssertFalse(phase.advance(to: callback))
            }
            XCTAssertEqual(phase, .closed)
        }
    }

    func testFailedProcessingCannotTriggerAnAutosave() {
        var phase = CapturePhase.processing
        XCTAssertTrue(phase.advance(to: .failed))
        XCTAssertFalse(phase.advance(to: .ready))
    }

    @MainActor
    func testDemoUsesTrackedPositionsAndKeepsEarlierSamplesWhenPaused() throws {
        let manager = WiFiSignalManager()
        manager.updatePosition(.zero, timestamp: 0)
        XCTAssertTrue(manager.collectedSamples.isEmpty)

        manager.startSampling()
        manager.updatePosition(SIMD3(.nan, 0, 0), timestamp: 1)
        manager.updatePosition(.zero, timestamp: 2)
        manager.updatePosition(.zero, timestamp: 3)
        XCTAssertEqual(manager.sampleCount, 1)
        manager.stopSampling()
        manager.updatePosition(.zero, timestamp: 4)
        XCTAssertEqual(manager.sampleCount, 1)

        manager.startSampling()
        manager.updatePosition(SIMD3(5, 0, 0), timestamp: 5)
        XCTAssertEqual(manager.sampleCount, 2)
        let first = try XCTUnwrap(manager.collectedSamples.first)
        let last = try XCTUnwrap(manager.collectedSamples.last)
        XCTAssertLessThan(last.rssi, first.rssi)
        XCTAssertEqual(last.position.x, 5)
        XCTAssertNil(last.ssid)
        XCTAssertNil(last.bssid)
        XCTAssertEqual(last.isSimulated, true)

        manager.clearSamples()
        manager.updatePosition(SIMD3(5, 0, 0), timestamp: 0)
        XCTAssertEqual(manager.currentRSSI, first.rssi)
    }

    func testLegacyWiFiSamplesStillDecodeWithoutSimulationFlag() throws {
        let json = """
        {"id":"00000000-0000-0000-0000-000000000000","timestamp":0,
         "rssi":-57,"position":{"x":1,"y":2,"z":3}}
        """
        let sample = try JSONDecoder().decode(WiFiSample.self, from: Data(json.utf8))
        XCTAssertEqual(sample.rssi, -57)
        XCTAssertNil(sample.isSimulated)
    }

    @MainActor
    func testPhotoCopyReportsErrorsAndPreservesOriginalForRetry() throws {
        let manager = PhotoCaptureManager()
        defer { manager.clearPhotos() }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let image = UIGraphicsImageRenderer(size: CGSize(width: 12, height: 12)).image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 12, height: 12))
        }
        XCTAssertTrue(manager.addPhoto(image))
        let photo = try XCTUnwrap(manager.photos.first)
        let target = directory.appendingPathComponent("photos")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let conflict = target.appendingPathComponent(photo.fileName)
        try Data().write(to: conflict)
        XCTAssertThrowsError(try manager.copyPhotos(to: directory))
        XCTAssertEqual(manager.photoCount, 1)

        try FileManager.default.removeItem(at: conflict)
        let saved = try manager.copyPhotos(to: directory)
        XCTAssertEqual(saved.first?.id, photo.id)
        manager.clearPhotos()
        XCTAssertEqual(manager.photoCount, 0)
        XCTAssertNotNil(PhotoCaptureManager.loadPhoto(fileName: photo.fileName, from: directory))
    }
}
