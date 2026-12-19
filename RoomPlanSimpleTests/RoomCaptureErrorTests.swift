/*
See LICENSE folder for this sample's licensing information.

Abstract:
Unit tests for RoomCaptureError types.
*/

import XCTest
@testable import RoomPlanSimple

final class RoomCaptureErrorTests: XCTestCase {

    // MARK: - Error Description Tests

    func testNoScanDataErrorDescription() {
        let error = RoomCaptureError.noScanData
        XCTAssertNotNil(error.errorDescription)
        XCTAssertFalse(error.errorDescription!.isEmpty)
    }

    func testExportFailedErrorDescription() {
        let underlying = NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "Test error"])
        let error = RoomCaptureError.exportFailed(underlying: underlying)
        XCTAssertTrue(error.localizedDescription.contains(underlying.localizedDescription))
        XCTAssertTrue(error.localizedDescription.contains(L10n.Scan.Error.exportFailed.localized))
    }

    func testSessionFailedErrorDescription() {
        let underlying = NSError(domain: "test", code: 2, userInfo: nil)
        let error = RoomCaptureError.sessionFailed(underlying: underlying)
        XCTAssertTrue(error.localizedDescription.contains(underlying.localizedDescription))
        XCTAssertTrue(error.localizedDescription.contains(L10n.Scan.Error.sessionFailed.localized))
    }

    func testProcessingFailedErrorDescription() {
        let underlying = NSError(domain: "test", code: 3, userInfo: nil)
        let error = RoomCaptureError.processingFailed(underlying: underlying)
        XCTAssertTrue(error.localizedDescription.contains(underlying.localizedDescription))
        XCTAssertTrue(error.localizedDescription.contains(L10n.Scan.failed.localized))
    }

    func testDeviceNotSupportedErrorDescription() {
        let error = RoomCaptureError.deviceNotSupported
        XCTAssertEqual(error.localizedDescription, L10n.Scan.Error.deviceNotSupported.localized)
    }

    // MARK: - Recovery Suggestion Tests

    func testAllErrorsHaveRecoverySuggestions() {
        let errors: [RoomCaptureError] = [
            .noScanData,
            .exportFailed(underlying: NSError(domain: "", code: 0)),
            .sessionFailed(underlying: NSError(domain: "", code: 0)),
            .processingFailed(underlying: NSError(domain: "", code: 0)),
            .deviceNotSupported
        ]

        for error in errors {
            XCTAssertNotNil(error.recoverySuggestion, "Missing recovery suggestion for \(error)")
            XCTAssertFalse(error.recoverySuggestion!.isEmpty, "Empty recovery suggestion for \(error)")
        }
    }

    // MARK: - Export Format Tests

    func testExportFormatCases() {
        XCTAssertEqual(Set(ExportFormat.allCases), [.parametric, .model, .mesh, .obj, .stl, .ifc])
        XCTAssertEqual(Set(ExportFormat.allCases.filter(\.requiresConversion)), [.obj, .stl])
        XCTAssertEqual(ExportFormat.allCases.filter(\.isIfcExport), [.ifc])
    }

    func testExportFormatFileExtension() {
        for format in [ExportFormat.parametric, .model, .mesh] {
            XCTAssertEqual(format.fileExtension, "usdz")
        }
        XCTAssertEqual(ExportFormat.obj.fileExtension, "obj")
        XCTAssertEqual(ExportFormat.stl.fileExtension, "stl")
        XCTAssertEqual(ExportFormat.ifc.fileExtension, "ifc")
    }

    func testExportFormatRawValues() {
        XCTAssertFalse(ExportFormat.parametric.rawValue.isEmpty)
        XCTAssertFalse(ExportFormat.mesh.rawValue.isEmpty)
    }
}
