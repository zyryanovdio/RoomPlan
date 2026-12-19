/*
See LICENSE folder for this sample's licensing information.

Abstract:
Manages export functionality for captured room data (Issue #14 refactoring).
*/

import UIKit
import RoomPlan
import ModelIO

/// Handles room export operations and share sheet presentation
@MainActor
final class RoomExportManager {

    // MARK: - Properties

    private weak var presentingViewController: UIViewController?
    private weak var sourceView: UIView?

    // MARK: - Initialization

    init(presentingViewController: UIViewController, sourceView: UIView?) {
        self.presentingViewController = presentingViewController
        self.sourceView = sourceView
    }

    // MARK: - Export Methods

    /// Shows export options action sheet
    func showExportOptions(
        statistics: ScanStatistics,
        onFloorPlan: @escaping () -> Void,
        onSave: (() -> Void)?,
        onExport: @escaping (ExportFormat) -> Void
    ) {
        let alert = UIAlertController(
            title: AppConstants.Strings.exportTitle,
            message: "\(statistics.summary)\n\n\(AppConstants.Strings.exportMessage)",
            preferredStyle: .actionSheet
        )

        if let onSave {
            alert.addAction(UIAlertAction(title: L10n.Export.saveRoom.localized, style: .default) { _ in
                onSave()
            })
        }

        // View Floor Plan option
        alert.addAction(UIAlertAction(title: L10n.Export.viewFloorPlan.localized, style: .default) { _ in
            onFloorPlan()
        })

        for format in ExportFormat.allCases {
            alert.addAction(UIAlertAction(title: format.localizedName, style: .default) { _ in
                onExport(format)
            })
        }

        alert.addAction(UIAlertAction(title: AppConstants.Strings.cancelButton, style: .cancel))

        anchor(alert.popoverPresentationController)

        presentingViewController?.present(alert, animated: true)
    }

    /// Performs export of captured room to file
    func performExport(
        results: CapturedRoom,
        format: ExportFormat,
        onError: @escaping (RoomCaptureError) -> Void
    ) {
        let fileName = "\(AppConstants.Export.filePrefix)_\(formatDate(Date())).\(format.fileExtension)"
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let destinationURL = directory.appendingPathComponent(fileName)

        do {
            // Isolate ModelIO sidecars and temporary USDZ files for concurrent shares.
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            if format.isIfcExport {
                // Generate IFC via Rust bimifc-writer from CapturedRoom data
                let floorPlanData = FloorPlanData.from(results)
                try IfcExportBridge.writeIFC(from: floorPlanData, to: destinationURL)
            } else if format.requiresConversion {
                // First export to USDZ, then convert
                let tempUSDZ = directory.appendingPathComponent("source.usdz")
                defer { try? FileManager.default.removeItem(at: tempUSDZ) }
                try results.export(to: tempUSDZ, exportOptions: format.exportOption)

                // Convert using ModelIO
                try convertToFormat(from: tempUSDZ, to: destinationURL, format: format)
            } else {
                try results.export(to: destinationURL, exportOptions: format.exportOption)
            }
            guard let size = try destinationURL.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 else {
                throw RoomCaptureError.noScanData
            }
            presentShareSheet(for: destinationURL, onError: onError)
        } catch {
            try? FileManager.default.removeItem(at: directory)
            onError(RoomCaptureError.exportFailed(underlying: error))
        }
    }

    /// Convert USDZ to OBJ/STL using ModelIO
    private func convertToFormat(from sourceURL: URL, to destinationURL: URL, format: ExportFormat) throws {
        // Load USDZ with ModelIO
        let asset = MDLAsset(url: sourceURL)

        guard asset.count > 0 else { throw RoomCaptureError.noScanData }
        guard MDLAsset.canExportFileExtension(format.fileExtension) else {
            throw CocoaError(.fileWriteUnsupportedScheme)
        }

        // Export to target format
        try asset.export(to: destinationURL)
    }

    // MARK: - Private Methods

    private func anchor(_ popover: UIPopoverPresentationController?) {
        guard let popover else { return }
        if let sourceView, sourceView.window != nil {
            popover.sourceView = sourceView
            popover.sourceRect = sourceView.bounds
        } else if let view = presentingViewController?.view {
            popover.sourceView = view
            popover.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
            popover.permittedArrowDirections = []
        }
    }

    private func presentShareSheet(for url: URL, onError: @escaping (RoomCaptureError) -> Void) {
        let directory = url.deletingLastPathComponent()
        guard let presentingViewController else {
            try? FileManager.default.removeItem(at: directory)
            return
        }
        let activityVC = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        activityVC.modalPresentationStyle = .popover

        anchor(activityVC.popoverPresentationController)

        activityVC.completionWithItemsHandler = { _, _, _, error in
            try? FileManager.default.removeItem(at: directory)
            if let error {
                onError(RoomCaptureError.exportFailed(underlying: error))
            }
        }

        presentingViewController.present(activityVC, animated: true)
    }

    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = AppConstants.Export.dateFormat
        return formatter.string(from: date)
    }
}
