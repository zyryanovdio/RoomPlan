/*
See LICENSE folder for this sample's licensing information.

Abstract:
The sample app's main view controller that manages the scanning process.
*/

import UIKit
import RoomPlan
import AudioToolbox
import ARKit
import AVFoundation

/// A capture controller owns exactly one scan. RoomPlan can deliver view and
/// session callbacks in either order, including after the user has left.
enum CapturePhase {
    case idle, authorizing, scanning, processing, ready, failed, closed

    @discardableResult
    mutating func advance(to next: Self) -> Bool {
        switch (self, next) {
        case (.closed, _):
            return false
        case (_, .closed), (.idle, .authorizing), (.authorizing, .scanning),
             (.authorizing, .failed), (.scanning, .processing), (.scanning, .ready),
             (.scanning, .failed), (.processing, .ready), (.processing, .failed):
            self = next
            return true
        default:
            return false
        }
    }
}

@MainActor
class RoomCaptureViewController: UIViewController, RoomCaptureViewDelegate, RoomCaptureSessionDelegate {

    @IBOutlet var exportButton: UIButton?
    @IBOutlet var doneButton: UIBarButtonItem?
    @IBOutlet var cancelButton: UIBarButtonItem?

    private var phase: CapturePhase = .idle
    private var roomCaptureView: RoomCaptureView?
    private var finalResults: CapturedRoom?
    private var savedRoom: SavedRoom?
    private var lastObjectCount = 0

    private let statusLabel = UILabel()
    private let statusBackground = UIView()
    private var hideStatusTask: Task<Void, Never>?

    private let photoCaptureManager = PhotoCaptureManager()
    private let photoButton = UIButton(type: .system)
    private let photoCountLabel = UILabel()

    private let wifiSignalManager = WiFiSignalManager()
    private let wifiToggleButton = UIButton(type: .system)
    private let wifiStatusLabel = UILabel()
    private let wifiOverlayView = WiFiOverlayView(frame: .zero)

    private lazy var exportManager = RoomExportManager(presentingViewController: self, sourceView: exportButton)

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        setupControls()
        updateControls()
        HapticFeedbackManager.shared.prepareGenerators()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)

        // Returning from a full-screen floor plan or share sheet must never
        // replace a finished scan with a new one.
        guard phase.advance(to: .authorizing) else { return }
        guard RoomCaptureSession.isSupported else {
            failCapture(.deviceNotSupported)
            return
        }

        showStatus(L10n.Scan.preparing.localized)
        Task { [weak self] in
            let authorized = await AVCaptureDevice.requestAccess(for: .video)
            guard let self, self.phase == .authorizing else { return }
            if authorized {
                self.startSession()
            } else {
                self.showCameraAccessAlert()
            }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if isBeingDismissed || isMovingFromParent || navigationController?.isBeingDismissed == true {
            endCapture()
        }
    }

    // MARK: - Controls

    private func setupControls() {
        navigationItem.largeTitleDisplayMode = .never
        if #available(iOS 26, *) {
            doneButton?.style = .prominent
            doneButton?.tintColor = .systemBlue
        } else {
            doneButton?.style = .done
        }
        exportButton?.configuration?.title = L10n.Viewer.export.localized
        exportButton?.configuration?.image = UIImage(systemName: "square.and.arrow.up")
        exportButton?.configuration?.imagePadding = 8
        exportButton?.configuration?.baseBackgroundColor = .systemBlue
        exportButton?.accessibilityIdentifier = "scan.export"

        wifiOverlayView.frame = view.bounds
        wifiOverlayView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.insertSubview(wifiOverlayView, at: 0)

        let safe = view.safeAreaLayoutGuide
        for button in [photoButton, wifiToggleButton] {
            button.translatesAutoresizingMaskIntoConstraints = false
            button.tintColor = .white
            button.backgroundColor = UIColor.black.withAlphaComponent(0.68)
            button.layer.cornerRadius = 28
            button.layer.borderWidth = 1
            button.layer.borderColor = UIColor.white.withAlphaComponent(0.35).cgColor
            button.setPreferredSymbolConfiguration(.init(pointSize: 21, weight: .medium), forImageIn: .normal)
            view.addSubview(button)
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: 56),
                button.heightAnchor.constraint(equalToConstant: 56),
                button.centerYAnchor.constraint(equalTo: safe.centerYAnchor)
            ])
        }
        photoButton.setImage(UIImage(systemName: "camera.fill"), for: .normal)
        photoButton.accessibilityLabel = L10n.Feature.photoCaptureTitle.localized
        photoButton.accessibilityIdentifier = "scan.photo"
        photoButton.addTarget(self, action: #selector(capturePhoto), for: .touchUpInside)
        wifiToggleButton.accessibilityLabel = L10n.WiFi.trackingTitle.localized
        wifiToggleButton.accessibilityIdentifier = "scan.wifiDemo"
        wifiToggleButton.addTarget(self, action: #selector(toggleWifi), for: .touchUpInside)

        for label in [photoCountLabel, wifiStatusLabel] {
            label.translatesAutoresizingMaskIntoConstraints = false
            label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
            label.textColor = .white
            label.textAlignment = .center
            label.layer.cornerRadius = 10
            label.clipsToBounds = true
            label.isAccessibilityElement = false
            view.addSubview(label)
        }
        photoCountLabel.backgroundColor = .systemBlue
        wifiStatusLabel.backgroundColor = UIColor.black.withAlphaComponent(0.72)
        wifiStatusLabel.numberOfLines = 2

        statusBackground.translatesAutoresizingMaskIntoConstraints = false
        statusBackground.layer.cornerRadius = 14
        statusBackground.layer.cornerCurve = .continuous
        statusBackground.isHidden = true
        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = .preferredFont(forTextStyle: .subheadline)
        statusLabel.adjustsFontForContentSizeCategory = true
        statusLabel.textAlignment = .center
        statusLabel.textColor = .white
        statusLabel.numberOfLines = 0
        statusBackground.addSubview(statusLabel)
        view.addSubview(statusBackground)

        NSLayoutConstraint.activate([
            photoButton.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -20),
            photoCountLabel.topAnchor.constraint(equalTo: photoButton.topAnchor, constant: -4),
            photoCountLabel.trailingAnchor.constraint(equalTo: photoButton.trailingAnchor, constant: 4),
            photoCountLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 22),
            photoCountLabel.heightAnchor.constraint(equalToConstant: 22),
            wifiToggleButton.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 20),
            wifiStatusLabel.topAnchor.constraint(equalTo: wifiToggleButton.bottomAnchor, constant: 6),
            wifiStatusLabel.centerXAnchor.constraint(equalTo: wifiToggleButton.centerXAnchor),
            wifiStatusLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 56),
            wifiStatusLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 92),
            wifiStatusLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: 22),
            statusBackground.topAnchor.constraint(equalTo: safe.topAnchor, constant: 16),
            statusBackground.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            statusBackground.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 20),
            statusLabel.leadingAnchor.constraint(equalTo: statusBackground.leadingAnchor, constant: 16),
            statusLabel.trailingAnchor.constraint(equalTo: statusBackground.trailingAnchor, constant: -16),
            statusLabel.topAnchor.constraint(equalTo: statusBackground.topAnchor, constant: 10),
            statusLabel.bottomAnchor.constraint(equalTo: statusBackground.bottomAnchor, constant: -10)
        ])

        wifiSignalManager.onSampleCaptured = { [weak self] sample in
            guard let self else { return }
            let position = SIMD3<Float>(sample.position.x, sample.position.y, sample.position.z)
            self.wifiOverlayView.addWiFiSample(id: sample.id, position: position, rssi: sample.rssi)
            self.wifiOverlayView.addCoveragePoint(position: position)
            self.updateWifiStatus()
        }
    }

    private func updateControls() {
        let scanning = phase == .scanning
        let ready = phase == .ready
        photoButton.isHidden = !scanning
        photoCountLabel.isHidden = !scanning || photoCaptureManager.photoCount == 0
        wifiToggleButton.isHidden = !scanning
        wifiStatusLabel.isHidden = !scanning
        wifiOverlayView.isHidden = !scanning || !wifiSignalManager.isEnabled
        updateWifiStatus()

        cancelButton?.title = phase == .failed ? L10n.Common.close.localized : L10n.Scan.cancel.localized
        navigationItem.leftBarButtonItem = savedRoom == nil ? cancelButton : nil
        doneButton?.isEnabled = scanning || ready
        doneButton?.title = ready && savedRoom == nil ? L10n.Common.save.localized : L10n.Scan.done.localized
        exportButton?.isHidden = !ready
        exportButton?.alpha = ready ? 1 : 0
    }

    private func showStatus(_ text: String, isError: Bool = false, transient: Bool = false) {
        hideStatusTask?.cancel()
        statusLabel.text = text
        statusBackground.backgroundColor = isError
            ? UIColor.systemRed.withAlphaComponent(0.95)
            : UIColor.black.withAlphaComponent(0.75)
        statusBackground.isHidden = false
        UIAccessibility.post(notification: .announcement, argument: text)
        if transient {
            hideStatusTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(AppConstants.UI.statusLabelAutoHideDelay))
                guard !Task.isCancelled else { return }
                self?.statusBackground.isHidden = true
            }
        }
    }

    // MARK: - Wi-Fi demo

    @objc private func toggleWifi() {
        guard phase == .scanning else { return }
        if wifiSignalManager.isEnabled {
            wifiSignalManager.stopSampling()
            updateControls()
        } else {
            let alert = UIAlertController(
                title: L10n.WiFi.trackingTitle.localized,
                message: L10n.WiFi.trackingMessage.localized,
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: L10n.WiFi.enable.localized, style: .default) { [weak self] _ in
                guard let self, self.phase == .scanning else { return }
                self.wifiSignalManager.startSampling()
                self.updateControls()
            })
            alert.addAction(UIAlertAction(title: L10n.Common.cancel.localized, style: .cancel))
            present(alert, animated: true)
        }
    }

    private func updateWifiStatus() {
        let enabled = wifiSignalManager.isEnabled
        wifiToggleButton.backgroundColor = enabled ? .systemBlue : UIColor.black.withAlphaComponent(0.68)
        wifiToggleButton.setImage(UIImage(systemName: enabled ? "wifi" : "wifi.slash"), for: .normal)
        wifiToggleButton.accessibilityTraits = enabled ? [.button, .selected] : .button
        var text = "wifi.demo".localized
        if enabled, let rssi = wifiSignalManager.currentRSSI {
            text += "\n \(rssi) dBm "
        }
        wifiStatusLabel.text = text
        wifiToggleButton.accessibilityValue = text
    }

    // MARK: - Session management

    private func startSession() {
        guard phase.advance(to: .scanning) else { return }
        let captureView = RoomCaptureView(frame: view.bounds)
        captureView.captureSession.delegate = self
        captureView.delegate = self
        captureView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.insertSubview(captureView, at: 0)
        roomCaptureView = captureView
        if AppSettings.shared.defaultWifiTracking {
            wifiSignalManager.startSampling()
        }
        captureView.captureSession.run(configuration: .init())
        updateControls()
    }

    private func beginProcessing() {
        guard phase.advance(to: .processing) else { return }
        wifiSignalManager.stopSampling()
        updateControls()
        showStatus(L10n.Scan.processing.localized)
    }

    private func endCapture() {
        let needsStop = phase == .scanning
        guard phase.advance(to: .closed) else { return }
        hideStatusTask?.cancel()
        roomCaptureView?.captureSession.delegate = nil
        roomCaptureView?.delegate = nil
        if needsStop {
            roomCaptureView?.captureSession.stop()
        }
        finalResults = nil
        photoCaptureManager.clearPhotos()
        wifiSignalManager.stopSampling()
        wifiSignalManager.clearSamples()
        wifiOverlayView.clear()
    }

    private func closeCapture() {
        endCapture()
        dismiss(animated: true)
    }

    private func failCapture(_ error: RoomCaptureError) {
        guard phase.advance(to: .failed) else { return }
        wifiSignalManager.stopSampling()
        updateControls()
        HapticFeedbackManager.shared.scanError()
        showStatus(AppConstants.Strings.scanningFailed, isError: true)
        showError(error)
    }

    private func showCameraAccessAlert() {
        guard phase.advance(to: .failed) else { return }
        updateControls()
        showStatus(L10n.Help.troubleNotStartingTitle.localized, isError: true)
        let alert = UIAlertController(
            title: L10n.Help.troubleNotStartingTitle.localized,
            message: L10n.Help.troubleNotStartingDesc.localized,
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: L10n.Settings.title.localized, style: .default) { [weak self] _ in
            self?.closeCapture()
            if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
            }
        })
        alert.addAction(UIAlertAction(title: L10n.Common.close.localized, style: .cancel) { [weak self] _ in
            self?.closeCapture()
        })
        present(alert, animated: true)
    }

    // MARK: - RoomCaptureViewDelegate

    nonisolated func captureView(shouldPresent roomDataForProcessing: CapturedRoomData, error: Error?) -> Bool {
        if let error {
            Task { @MainActor [weak self] in self?.failCapture(.sessionFailed(underlying: error)) }
            return false
        }
        return true
    }

    nonisolated func captureView(didPresent processedResult: CapturedRoom, error: Error?) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let error {
                self.failCapture(.processingFailed(underlying: error))
                return
            }
            guard self.phase.advance(to: .ready) else { return }
            self.wifiSignalManager.stopSampling()
            self.finalResults = processedResult
            self.statusBackground.isHidden = true
            self.updateControls()
            HapticFeedbackManager.shared.scanComplete()
            if AppSettings.shared.autoSaveScans {
                self.saveRoom(processedResult, automatic: true)
            }
        }
    }

    // MARK: - RoomCaptureSessionDelegate

    nonisolated func captureSession(_ session: RoomCaptureSession, didUpdate room: CapturedRoom) {
        let totalObjects = room.walls.count + room.doors.count + room.windows.count + room.objects.count
        Task { @MainActor [weak self] in
            guard let self, self.phase == .scanning else { return }
            if totalObjects > self.lastObjectCount {
                HapticFeedbackManager.shared.objectDetected()
                self.lastObjectCount = totalObjects
            }

            guard self.wifiSignalManager.isEnabled,
                  let arSession = self.roomCaptureView?.captureSession.arSession,
                  let frame = arSession.currentFrame, case .normal = frame.camera.trackingState else { return }
            let position = frame.camera.transform.columns.3
            self.wifiSignalManager.updatePosition(SIMD3(position.x, position.y, position.z), timestamp: frame.timestamp)
            self.wifiOverlayView.updateProjection(camera: frame.camera, session: arSession)
        }
    }

    nonisolated func captureSession(_ session: RoomCaptureSession, didStartWith configuration: RoomCaptureSession.Configuration) {
        Task { @MainActor [weak self] in
            guard let self, self.phase == .scanning else { return }
            self.showStatus(AppConstants.Strings.scanningStarted, transient: true)
        }
    }

    nonisolated func captureSession(_ session: RoomCaptureSession, didEndWith data: CapturedRoomData, error: Error?) {
        Task { @MainActor [weak self] in
            if let error {
                self?.failCapture(.sessionFailed(underlying: error))
            } else {
                self?.beginProcessing()
            }
        }
    }

    // MARK: - Actions

    @IBAction func doneScanning(_ sender: UIBarButtonItem) {
        switch phase {
        case .scanning:
            beginProcessing()
            roomCaptureView?.captureSession.stop()
        case .ready:
            if let finalResults, savedRoom == nil {
                saveRoom(finalResults)
            } else {
                closeCapture()
            }
        default:
            break
        }
    }

    @IBAction func cancelScanning(_ sender: UIBarButtonItem) {
        let hasProgress = lastObjectCount > 0 || photoCaptureManager.photoCount > 0
        guard savedRoom == nil, phase == .ready || phase == .processing || (phase == .scanning && hasProgress) else {
            closeCapture()
            return
        }

        let alert = UIAlertController(title: "scan.discardTitle".localized, message: nil, preferredStyle: .alert)
        if let finalResults {
            alert.addAction(UIAlertAction(title: L10n.Common.save.localized, style: .default) { [weak self] _ in
                self?.saveRoom(finalResults)
            })
        }
        alert.addAction(UIAlertAction(title: "scan.discard".localized, style: .destructive) { [weak self] _ in
            self?.closeCapture()
        })
        alert.addAction(UIAlertAction(title: L10n.Common.cancel.localized, style: .cancel))
        present(alert, animated: true)
    }

    @objc private func capturePhoto() {
        guard phase == .scanning, let captureView = roomCaptureView, !captureView.bounds.isEmpty else { return }
        let renderer = UIGraphicsImageRenderer(bounds: captureView.bounds)
        var rendered = false
        let image = renderer.image { _ in
            rendered = captureView.drawHierarchy(in: captureView.bounds, afterScreenUpdates: false)
        }
        guard rendered, photoCaptureManager.addPhoto(image) else {
            showStatus("scan.photoFailed".localized, isError: true, transient: true)
            HapticFeedbackManager.shared.scanError()
            return
        }

        HapticFeedbackManager.shared.objectDetected()
        AudioServicesPlaySystemSound(1108)
        let flashView = UIView(frame: view.bounds)
        flashView.isUserInteractionEnabled = false
        flashView.backgroundColor = .white
        flashView.alpha = 0.5
        view.addSubview(flashView)
        UIView.animate(withDuration: 0.2, animations: {
            flashView.alpha = 0
        }) { _ in
            flashView.removeFromSuperview()
        }

        let count = photoCaptureManager.photoCount
        photoCountLabel.text = " \(count) "
        photoCountLabel.isHidden = false
        photoButton.accessibilityValue = L10n.Scan.photosTaken.localized(count)
        showStatus(L10n.Scan.photoCaptured.localized, transient: true)
    }

    @IBAction func exportResults(_ sender: UIButton) {
        guard phase == .ready, let results = finalResults else { return }
        let saveAction: (() -> Void)? = savedRoom == nil ? { [weak self] in self?.saveRoom(results) } : nil
        exportManager.showExportOptions(
            statistics: ScanStatistics.from(results),
            onFloorPlan: { [weak self] in self?.showFloorPlan() },
            onSave: saveAction,
            onExport: { [weak self] format in
                self?.exportManager.performExport(
                    results: results, format: format,
                    onError: { [weak self] in self?.showError($0) }
                )
            }
        )
    }

    private func saveRoom(_ room: CapturedRoom, automatic: Bool = false) {
        guard phase == .ready, savedRoom == nil else { return }
        do {
            let saved = try RoomStorageManager.shared.saveRoom(
                room, photoManager: photoCaptureManager, wifiManager: wifiSignalManager
            )
            savedRoom = saved
            updateControls()
            let message = automatic ? L10n.Scan.autoSaved.localized : L10n.Scan.roomSaved.localized
            showStatus("\(message)\n\(saved.name)", transient: true)
            if !automatic { HapticFeedbackManager.shared.scanComplete() }
        } catch {
            HapticFeedbackManager.shared.scanError()
            let alert = UIAlertController(
                title: L10n.Scan.Error.saveFailed.localized,
                message: error.localizedDescription,
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: AppConstants.Strings.tryAgainButton, style: .default) { [weak self] _ in
                self?.saveRoom(room)
            })
            alert.addAction(UIAlertAction(title: L10n.Common.cancel.localized, style: .cancel))
            present(alert, animated: true)
        }
    }

    private func showFloorPlan() {
        guard let room = finalResults else { return }
        let floorPlanVC = FloorPlanViewController(room: room, wifiSamples: wifiSignalManager.collectedSamples)
        let navController = UINavigationController(rootViewController: floorPlanVC)
        navController.modalPresentationStyle = .fullScreen
        present(navController, animated: true)
    }

    private func showError(_ error: RoomCaptureError) {
        let message = [error.errorDescription, error.recoverySuggestion].compactMap { $0 }.joined(separator: "\n\n")
        let alert = UIAlertController(title: AppConstants.Strings.errorTitle, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: AppConstants.Strings.okButton, style: .default))

        if case .exportFailed = error {
            alert.addAction(UIAlertAction(title: AppConstants.Strings.tryAgainButton, style: .default) { [weak self] _ in
                if let button = self?.exportButton { self?.exportResults(button) }
            })
        }
        present(alert, animated: true)
    }
}
