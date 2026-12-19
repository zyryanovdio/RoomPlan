/*
See LICENSE folder for this sample's licensing information.

Abstract:
Manages saving and loading of scanned room data for later export.
*/

import Foundation
import UIKit
import RoomPlan
import ModelIO

/// Manages persistent storage of captured room scans
@MainActor
final class RoomStorageManager {

    static let shared = RoomStorageManager(
        localDirectory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SavedRooms", isDirectory: true),
        cloudDirectory: {
            guard AppSettings.shared.iCloudSyncEnabled, AppSettings.shared.isICloudAvailable else { return nil }
            // Use the first container from this build's entitlements.
            return FileManager.default.url(forUbiquityContainerIdentifier: nil)?
                .appendingPathComponent("Documents", isDirectory: true)
        }
    )

    private let fileManager = FileManager.default
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private let localDirectory: URL
    private let cloudDirectory: () -> URL?
    private var savedRoomsDirectory: URL { cloudDirectory() ?? localDirectory }

    init(localDirectory: URL, cloudDirectory: @escaping () -> URL? = { nil }) {
        self.localDirectory = localDirectory
        self.cloudDirectory = cloudDirectory
    }

    /// Pin each operation to one location. All asset names are derived from the
    /// UUID, never from a user-entered room name or a path in a JSON file.
    private struct Files {
        let directory: URL
        let id: UUID

        var metadata: URL { directory.appendingPathComponent("\(id).json") }
        var model: URL { directory.appendingPathComponent("\(id).usdz") }
        var preview: URL { directory.appendingPathComponent("\(id)_floorplan.png") }
        var floorPlan: URL { directory.appendingPathComponent("\(id)_floorplan.json") }
        var wifi: URL { directory.appendingPathComponent("\(id)_wifi.json") }
        var photos: URL { directory.appendingPathComponent(id.uuidString, isDirectory: true) }
        var assets: [URL] { [photos, wifi, floorPlan, preview, model] }
    }

    // MARK: - Public API

    func saveRoom(_ room: CapturedRoom, name: String? = nil, photoManager: PhotoCaptureManager? = nil,
                  wifiManager: WiFiSignalManager? = nil) throws -> SavedRoom {
        let id = UUID()
        let timestamp = Date()
        let roomType = RoomTypeDetector.detectRoomType(from: room)
        let stats = ScanStatistics.from(room)
        let metadata = SavedRoom(
            id: id,
            name: name ?? "\(roomType.roomType.localizedKey.localized) \(formatDate(timestamp))",
            date: timestamp,
            wallCount: stats.wallCount,
            doorCount: stats.doorCount,
            windowCount: stats.windowCount,
            objectCount: stats.objectCount,
            floorArea: stats.floorArea,
            roomWidth: stats.roomWidth,
            roomHeight: stats.roomHeight,
            roomDepth: stats.roomDepth,
            usdzFileName: "\(id).usdz",
            floorPlanFileName: "\(id)_floorplan.png",
            roomType: roomType.roomType,
            roomTypeConfidence: roomType.confidence
        )

        try persistRoom(metadata, floorPlan: FloorPlanData.from(room), photoManager: photoManager,
                        wifiSamples: wifiManager?.collectedSamples ?? []) { url in
            try room.export(to: url, exportOptions: .parametric)
        }
        return metadata
    }

    /// Write a new scan only. Never roll back over another room's existing assets.
    func persistRoom(_ room: SavedRoom, floorPlan: FloorPlanData, photoManager: PhotoCaptureManager? = nil,
                     wifiSamples: [WiFiSample] = [], writeModel: (URL) throws -> Void) throws {
        let files = Files(directory: savedRoomsDirectory, id: room.id)
        guard room.usdzFileName == files.model.lastPathComponent,
              room.floorPlanFileName == files.preview.lastPathComponent else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        try fileManager.createDirectory(at: files.directory, withIntermediateDirectories: true)
        guard !(files.assets + [files.metadata]).contains(where: { fileManager.fileExists(atPath: $0.path) }) else {
            throw CocoaError(.fileWriteFileExists)
        }
        do {
            try writeModel(files.model)
            guard fileManager.fileExists(atPath: files.model.path) else { throw CocoaError(.fileWriteUnknown) }
            try encoder.encode(floorPlan).write(to: files.floorPlan, options: .atomic)
            try saveFloorPlanImage(for: floorPlan, to: files.preview)
            if let photoManager, photoManager.photoCount > 0 {
                _ = try photoManager.copyPhotos(to: files.photos)
            }
            if !wifiSamples.isEmpty {
                try encoder.encode(wifiSamples).write(to: files.wifi, options: .atomic)
            }
            // The metadata file makes the room visible in the library. Publish it last.
            try encoder.encode(room).write(to: files.metadata, options: .atomic)
        } catch {
            for asset in files.assets { try? fileManager.removeItem(at: asset) }
            throw error
        }
    }

    private func saveFloorPlanImage(for data: FloorPlanData, to url: URL) throws {
        try FloorPlanView.pngData(for: data).write(to: url, options: .atomic)
    }

    private func readRoom(_ files: Files) throws -> SavedRoom {
        let room = try decoder.decode(SavedRoom.self, from: Data(contentsOf: files.metadata))
        guard room.id == files.id,
              room.usdzFileName == files.model.lastPathComponent,
              room.floorPlanFileName == nil || room.floorPlanFileName == files.preview.lastPathComponent else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return room
    }

    private func rooms(in directory: URL) throws -> [SavedRoom] {
        guard fileManager.fileExists(atPath: directory.path) else { return [] }
        let entries = try fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil,
                                                          options: .skipsHiddenFiles)
        return entries.compactMap { url -> SavedRoom? in
            // Skip Wi-Fi/geometry sidecars and unrelated documents before doing any I/O.
            guard url.pathExtension == "json",
                  let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent) else { return nil }
            return try? readRoom(Files(directory: directory, id: id))
        }.sorted { $0.date > $1.date }
    }

    func getSavedRooms() -> [SavedRoom] {
        (try? rooms(in: savedRoomsDirectory)) ?? []
    }

    func getRoomFileURL(for room: SavedRoom, filename: String) -> URL {
        let files = Files(directory: savedRoomsDirectory, id: room.id)
        return (files.assets + [files.metadata]).first { $0.lastPathComponent == filename } ?? files.model
    }

    func loadWiFiSamples(for room: SavedRoom) -> [WiFiSample] {
        let files = Files(directory: savedRoomsDirectory, id: room.id)
        return (try? decoder.decode([WiFiSample].self, from: Data(contentsOf: files.wifi))) ?? []
    }

    func getUsdzURL(for room: SavedRoom) -> URL {
        Files(directory: savedRoomsDirectory, id: room.id).model
    }

    func getFloorPlanURL(for room: SavedRoom) -> URL? {
        guard room.hasFloorPlan else { return nil }
        let url = Files(directory: savedRoomsDirectory, id: room.id).preview
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    /// Get floor plan image for a saved room
    func getFloorPlanImage(for room: SavedRoom) -> UIImage? {
        guard let url = getFloorPlanURL(for: room),
              let data = try? Data(contentsOf: url) else { return nil }
        return UIImage(data: data)
    }

    private func photoURLs(in files: Files) throws -> [URL] {
        guard fileManager.fileExists(atPath: files.photos.path) else { return [] }
        // Older scans store photos directly in the UUID folder.
        let nested = files.photos.appendingPathComponent("photos", isDirectory: true)
        let source = fileManager.fileExists(atPath: nested.path) ? nested : files.photos
        return try fileManager.contentsOfDirectory(at: source, includingPropertiesForKeys: nil,
                                                   options: .skipsHiddenFiles)
            .filter { ["jpg", "jpeg", "png"].contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    func photoURLs(for room: SavedRoom) -> [URL] {
        let files = Files(directory: savedRoomsDirectory, id: room.id)
        return (try? photoURLs(in: files)) ?? []
    }

    func getPhotos(for room: SavedRoom) -> [UIImage] {
        photoURLs(for: room).compactMap { UIImage(contentsOfFile: $0.path) }
    }

    // MARK: - Model and floor plan export

    func exportToOBJ(for room: SavedRoom) throws -> URL {
        try convertModel(for: room, fileExtension: "obj")
    }

    func exportToSTL(for room: SavedRoom) throws -> URL {
        try convertModel(for: room, fileExtension: "stl")
    }

    private func convertModel(for room: SavedRoom, fileExtension: String) throws -> URL {
        let source = getUsdzURL(for: room)
        guard fileManager.fileExists(atPath: source.path) else { throw CocoaError(.fileReadNoSuchFile) }
        guard MDLAsset.canExportFileExtension(fileExtension) else { throw CocoaError(.fileWriteUnsupportedScheme) }
        let asset = MDLAsset(url: source)
        guard asset.count > 0 else { throw CocoaError(.fileReadCorruptFile) }
        let url = exportURL(for: room, fileExtension: fileExtension)
        try asset.export(to: url)
        return url
    }

    private func exportURL(for room: SavedRoom, fileExtension: String) -> URL {
        fileManager.temporaryDirectory
            .appendingPathComponent("\(room.exportFileName)_\(UUID().uuidString.prefix(8))")
            .appendingPathExtension(fileExtension)
    }

    func loadFloorPlanData(for room: SavedRoom) -> FloorPlanData? {
        let files = Files(directory: savedRoomsDirectory, id: room.id)
        return try? decoder.decode(FloorPlanData.self, from: Data(contentsOf: files.floorPlan))
    }

    func exportToSVG(for room: SavedRoom) throws -> URL {
        try exportFloorPlan(for: room, format: .svg)
    }

    func exportToDXF(for room: SavedRoom) throws -> URL {
        try exportFloorPlan(for: room, format: .dxf)
    }

    private func exportFloorPlan(for room: SavedRoom, format: FloorPlanExporter.ExportFormat) throws -> URL {
        guard let data = loadFloorPlanData(for: room) else { throw RoomCaptureError.noScanData }
        return try FloorPlanExporter.export(data: data, format: format, includeDimensions: true,
                                            wifiSamples: loadWiFiSamples(for: room))
    }

    func exportToIFC(for room: SavedRoom) throws -> URL {
        // Never substitute a fabricated rectangular room for missing scan geometry.
        guard let data = loadFloorPlanData(for: room) else { throw RoomCaptureError.noScanData }
        let url = exportURL(for: room, fileExtension: "ifc")
        try IfcExportBridge.writeIFC(from: data, to: url, roomName: room.name)
        return url
    }

    // MARK: - Editing and deletion

    private func checkedVersion(of room: SavedRoom, in files: Files) throws -> SavedRoom {
        let current = try readRoom(files)
        guard current.lastModified == room.lastModified else { throw CocoaError(.fileWriteFileExists) }
        return current
    }

    func updateRoom(_ room: SavedRoom) throws {
        let files = Files(directory: savedRoomsDirectory, id: room.id)
        var current = try checkedVersion(of: room, in: files)
        let name = room.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { current.name = name }
        current.notes = room.notes
        current.lastModified = Date()
        try encoder.encode(current).write(to: files.metadata, options: .atomic)
    }

    func deleteRoom(_ room: SavedRoom) throws {
        try deleteRoom(room, in: savedRoomsDirectory)
    }

    private func deleteRoom(_ room: SavedRoom, in directory: URL) throws {
        let files = Files(directory: directory, id: room.id)
        _ = try checkedVersion(of: room, in: files)
        // Keep metadata on failure so deletion can be retried. Missing sidecars
        // are normal for older rooms and for scans without photos or Wi-Fi.
        for url in files.assets + [files.metadata] {
            do {
                try fileManager.removeItem(at: url)
            } catch CocoaError.fileNoSuchFile {
                continue
            }
        }
    }

    func deleteAllRooms() throws {
        let directory = savedRoomsDirectory
        for room in try rooms(in: directory) {
            try deleteRoom(room, in: directory)
        }
    }

    // MARK: - Complete room export

    /// The existing share sheet API expects a folder, despite the historical method name.
    func exportRoomAsZIP(for room: SavedRoom) throws -> URL {
        let folder = fileManager.temporaryDirectory
            .appendingPathComponent("\(room.exportFileName)_Complete_\(UUID().uuidString.prefix(8))", isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: false)
        do {
            try exportRoom(room, from: savedRoomsDirectory, to: folder)
            return folder
        } catch {
            try? fileManager.removeItem(at: folder)
            throw error
        }
    }

    func exportMultipleRooms(_ rooms: [SavedRoom], to destination: URL? = nil) throws -> URL {
        guard !rooms.isEmpty else { throw RoomCaptureError.noScanData }
        let directory = savedRoomsDirectory
        let base = destination ?? fileManager.temporaryDirectory
        let name = "RoomPlanExport_\(Int(Date().timeIntervalSince1970))_\(UUID().uuidString.prefix(8))"
        let folder = base.appendingPathComponent(name, isDirectory: true)
        try fileManager.createDirectory(at: base, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: false)
        do {
            for room in rooms {
                let title = room.exportFileName.replacingOccurrences(of: " ", with: "_")
                var target = folder.appendingPathComponent(title, isDirectory: true)
                var suffix = 2
                while fileManager.fileExists(atPath: target.path) {
                    target = folder.appendingPathComponent("\(title)_\(suffix)", isDirectory: true)
                    suffix += 1
                }
                try fileManager.createDirectory(at: target, withIntermediateDirectories: false)
                try exportRoom(room, from: directory, to: target)
            }
            return folder
        } catch {
            try? fileManager.removeItem(at: folder)
            throw error
        }
    }

    private func exportRoom(_ room: SavedRoom, from directory: URL, to folder: URL) throws {
        let files = Files(directory: directory, id: room.id)
        let name = room.exportFileName
        try fileManager.copyItem(at: files.model, to: folder.appendingPathComponent("\(name).usdz"))
        try fileManager.copyItem(at: files.metadata, to: folder.appendingPathComponent("\(name)_metadata.json"))
        if fileManager.fileExists(atPath: files.preview.path) {
            try fileManager.copyItem(at: files.preview, to: folder.appendingPathComponent("\(name)_floorplan.png"))
        }
        var samples: [WiFiSample] = []
        if fileManager.fileExists(atPath: files.wifi.path) {
            try fileManager.copyItem(at: files.wifi, to: folder.appendingPathComponent("\(name)_wifi.json"))
            samples = try decoder.decode([WiFiSample].self, from: Data(contentsOf: files.wifi))
        }
        if fileManager.fileExists(atPath: files.floorPlan.path) {
            try fileManager.copyItem(at: files.floorPlan, to: folder.appendingPathComponent("\(name)_floorplan.json"))
            let data = try decoder.decode(FloorPlanData.self, from: Data(contentsOf: files.floorPlan))
            if FloorPlanExporter.isExportable(data) {
                let svg = FloorPlanExporter.exportToSVG(data: data, wifiSamples: samples)
                try svg.write(to: folder.appendingPathComponent("\(name)_floorplan.svg"), atomically: true, encoding: .utf8)
            }
        }

        // Copy original bytes directly instead of decoding every photo into memory.
        let photos = try photoURLs(in: files)
        if !photos.isEmpty {
            let output = folder.appendingPathComponent("photos", isDirectory: true)
            try fileManager.createDirectory(at: output, withIntermediateDirectories: false)
            for (index, photo) in photos.enumerated() {
                let filename = String(format: "photo_%03d", index + 1) + "." + photo.pathExtension
                try fileManager.copyItem(at: photo, to: output.appendingPathComponent(filename))
            }
        }
    }

    // MARK: - iCloud migration

    func migrateToICloud() throws -> Int {
        guard let destination = cloudDirectory() else { return 0 }
        try fileManager.createDirectory(at: destination, withIntermediateDirectories: true)
        let legacy = destination.appendingPathComponent("SavedRooms", isDirectory: true)
        let oldRooms = try migrateRooms(from: legacy, to: destination)
        return oldRooms + (try migrateRooms(from: localDirectory, to: destination))
    }

    /// Preserve originals. A receipt prevents repeated library openings from
    /// restoring scans that the user subsequently deleted from the cloud.
    private func migrateRooms(from source: URL, to destination: URL) throws -> Int {
        let rooms = try rooms(in: source)
        guard !rooms.isEmpty else { return 0 }
        let receipt = source.appendingPathComponent(".roomplan-migrated.json")
        var migrated = Set<UUID>()
        if fileManager.fileExists(atPath: receipt.path) {
            migrated = try decoder.decode(Set<UUID>.self, from: Data(contentsOf: receipt))
        }
        var count = 0
        for room in rooms where !migrated.contains(room.id) {
            let files = Files(directory: source, id: room.id)
            guard fileManager.fileExists(atPath: files.model.path) else { continue }
            for url in files.assets + [files.metadata] where fileManager.fileExists(atPath: url.path) {
                let target = destination.appendingPathComponent(url.lastPathComponent)
                if !fileManager.fileExists(atPath: target.path) {
                    try fileManager.copyItem(at: url, to: target)
                }
            }
            migrated.insert(room.id)
            count += 1
        }
        if count > 0 {
            try encoder.encode(migrated).write(to: receipt, options: .atomic)
        }
        return count
    }

    private func formatDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }
}

// MARK: - SavedRoom Model

struct SavedRoom: Codable, Identifiable {
    let id: UUID
    var name: String
    let date: Date
    var lastModified: Date
    var notes: String?
    let wallCount: Int
    let doorCount: Int
    let windowCount: Int
    let objectCount: Int
    let floorArea: Float
    let roomWidth: Float
    let roomHeight: Float
    let roomDepth: Float
    let usdzFileName: String
    let floorPlanFileName: String?
    let roomType: RoomTypeDetector.RoomType
    let roomTypeConfidence: Float

    // Support loading older saves without new fields
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        date = try container.decode(Date.self, forKey: .date)
        lastModified = try container.decodeIfPresent(Date.self, forKey: .lastModified) ?? date
        notes = try container.decodeIfPresent(String.self, forKey: .notes)
        wallCount = try container.decode(Int.self, forKey: .wallCount)
        doorCount = try container.decode(Int.self, forKey: .doorCount)
        windowCount = try container.decode(Int.self, forKey: .windowCount)
        objectCount = try container.decode(Int.self, forKey: .objectCount)
        floorArea = try container.decode(Float.self, forKey: .floorArea)
        roomWidth = try container.decodeIfPresent(Float.self, forKey: .roomWidth) ?? 0
        roomHeight = try container.decodeIfPresent(Float.self, forKey: .roomHeight) ?? 0
        roomDepth = try container.decodeIfPresent(Float.self, forKey: .roomDepth) ?? 0
        usdzFileName = try container.decode(String.self, forKey: .usdzFileName)
        floorPlanFileName = try container.decodeIfPresent(String.self, forKey: .floorPlanFileName)
        roomType = try container.decodeIfPresent(RoomTypeDetector.RoomType.self, forKey: .roomType) ?? .unknown
        roomTypeConfidence = try container.decodeIfPresent(Float.self, forKey: .roomTypeConfidence) ?? 0.0
    }

    init(id: UUID, name: String, date: Date, wallCount: Int, doorCount: Int, windowCount: Int,
         objectCount: Int, floorArea: Float, roomWidth: Float, roomHeight: Float, roomDepth: Float,
         usdzFileName: String, floorPlanFileName: String?,
         roomType: RoomTypeDetector.RoomType, roomTypeConfidence: Float, notes: String? = nil) {
        self.id = id
        self.name = name
        self.date = date
        self.lastModified = date
        self.notes = notes
        self.wallCount = wallCount
        self.doorCount = doorCount
        self.windowCount = windowCount
        self.objectCount = objectCount
        self.floorArea = floorArea
        self.roomWidth = roomWidth
        self.roomHeight = roomHeight
        self.roomDepth = roomDepth
        self.usdzFileName = usdzFileName
        self.floorPlanFileName = floorPlanFileName
        self.roomType = roomType
        self.roomTypeConfidence = roomTypeConfidence
    }

    /// A single safe path component, leaving room for suffixes and extensions.
    var exportFileName: String {
        let forbidden = CharacterSet(charactersIn: "/\\:").union(.controlCharacters)
        var result = ""
        for scalar in name.unicodeScalars {
            let part = forbidden.contains(scalar) ? "-" : String(scalar)
            guard result.utf8.count + part.utf8.count <= 120 else { break }
            result += part
        }
        let trimmed = result.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        return trimmed.isEmpty ? "Room" : trimmed
    }

    var summary: String {
        var parts: [String] = []
        if wallCount > 0 { parts.append(L10n.SavedRooms.walls.localized(wallCount)) }
        if doorCount > 0 { parts.append(L10n.SavedRooms.doors.localized(doorCount)) }
        if windowCount > 0 { parts.append(L10n.SavedRooms.windows.localized(windowCount)) }
        if objectCount > 0 { parts.append(L10n.SavedRooms.objects.localized(objectCount)) }
        if floorArea > 0 { parts.append(L10n.SavedRooms.area.localized(floorArea)) }
        return parts.isEmpty ? L10n.Stats.empty.localized : parts.joined(separator: ", ")
    }

    var dimensionsSummary: String {
        if roomWidth > 0 && roomDepth > 0 {
            return L10n.SavedRooms.dimensions.localized(roomWidth, roomDepth)
        }
        return ""
    }

    var formattedDate: String {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    var hasFloorPlan: Bool {
        floorPlanFileName != nil
    }
}
