/*
See LICENSE folder for this sample's licensing information.

Abstract:
Simulates Wi-Fi coverage along the camera path during room scanning.
*/

import Foundation
import simd

/// Retain the legacy identifiers for decoding old scans. New scans never read network details.
struct WiFiSample: Codable, Sendable {
    let id: UUID
    let timestamp: Date
    let ssid: String?
    let bssid: String?
    let rssi: Int  // Signal strength in dBm (-30 excellent to -90 poor)
    let position: Position
    var isSimulated: Bool?

    struct Position: Codable, Sendable {
        let x: Float
        let y: Float
        let z: Float
    }

    /// Signal quality category
    var signalQuality: SignalQuality {
        switch rssi {
        case -50...0: return .excellent
        case -60..<(-50): return .good
        case -70..<(-60): return .fair
        default: return .poor
        }
    }

    enum SignalQuality: String, Codable {
        case excellent, good, fair, poor

        var color: String {
            switch self {
            case .excellent: return "green"
            case .good: return "yellow"
            case .fair: return "orange"
            case .poor: return "red"
            }
        }
    }
}

/// A demonstration of the existing propagation model. No location or network access.
@MainActor
final class WiFiSignalManager {
    private let model = RFPropagationModel()
    private let samplingInterval: TimeInterval = 2
    private var previousTimestamp: TimeInterval?
    private var virtualRouter: SIMD3<Float>?

    private(set) var isEnabled = false
    private(set) var collectedSamples: [WiFiSample] = []
    var sampleCount: Int { collectedSamples.count }
    var currentRSSI: Int? { collectedSamples.last?.rssi }
    var onSampleCaptured: ((WiFiSample) -> Void)?

    func startSampling() {
        isEnabled = true
    }

    func stopSampling() {
        isEnabled = false
    }

    /// Sample only when a tracked AR frame is available. Pausing the demo does
    /// not reset the virtual router or erase earlier points from this scan.
    func updatePosition(_ position: SIMD3<Float>, timestamp: TimeInterval = ProcessInfo.processInfo.systemUptime) {
        guard isEnabled, timestamp.isFinite, position.x.isFinite,
              position.y.isFinite, position.z.isFinite else { return }
        if let previousTimestamp, timestamp - previousTimestamp < samplingInterval { return }

        // Put a virtual access point one metre above the first tracked position.
        let router = virtualRouter ?? position + SIMD3<Float>(0, 1, 0)
        guard simd_distance(router, position).isFinite else { return }
        virtualRouter = router
        previousTimestamp = timestamp

        let sample = WiFiSample(
            id: UUID(), timestamp: Date(), ssid: nil, bssid: nil,
            rssi: model.predictSignalStrength(routerPosition: router, targetPosition: position),
            position: .init(x: position.x, y: position.y, z: position.z),
            isSimulated: true
        )
        collectedSamples.append(sample)
        onSampleCaptured?(sample)
    }

    func clearSamples() {
        collectedSamples.removeAll()
        virtualRouter = nil
        previousTimestamp = nil
    }
}

// MARK: - WiFi Sample Statistics

extension Array where Element == WiFiSample {

    /// Average signal strength
    var averageRSSI: Int? {
        guard !isEmpty else { return nil }
        let sum = reduce(0) { $0 + $1.rssi }
        return sum / count
    }

    /// Minimum signal strength (weakest)
    var minRSSI: Int? {
        self.min(by: { $0.rssi < $1.rssi })?.rssi
    }

    /// Maximum signal strength (strongest)
    var maxRSSI: Int? {
        self.max(by: { $0.rssi < $1.rssi })?.rssi
    }

    /// Group samples by signal quality
    var qualityDistribution: [WiFiSample.SignalQuality: Int] {
        var distribution: [WiFiSample.SignalQuality: Int] = [:]
        for sample in self {
            distribution[sample.signalQuality, default: 0] += 1
        }
        return distribution
    }

    /// Summary string
    var summary: String {
        guard !isEmpty else { return L10n.WiFi.noData.localized }

        var parts: [String] = []
        parts.append("\(count) samples")

        if let avg = averageRSSI {
            parts.append("avg: \(avg) dBm")
        }
        if let min = minRSSI, let max = maxRSSI {
            parts.append("range: \(min) to \(max) dBm")
        }

        return parts.joined(separator: ", ")
    }
}
