import Foundation
import UIKit
import CoreGraphics
import XCTest
@testable import RoomPlanSimple

final class RoomStorageTests: XCTestCase {
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let fileManager = FileManager.default

    override func setUpWithError() throws {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try fileManager.removeItem(at: directory)
    }

    private func fixture(name: String = "Studio") throws -> SavedRoom {
        let id = UUID()
        let room = SavedRoom(
            id: id, name: name, date: Date(timeIntervalSinceReferenceDate: 123),
            wallCount: 4, doorCount: 1, windowCount: 0, objectCount: 0, floorArea: 12,
            roomWidth: 4, roomHeight: 3, roomDepth: 3, usdzFileName: "\(id).usdz",
            floorPlanFileName: nil, roomType: .unknown, roomTypeConfidence: 0
        )
        try JSONEncoder().encode(room).write(to: directory.appendingPathComponent("\(id).json"))
        try Data(id.uuidString.utf8).write(to: directory.appendingPathComponent(room.usdzFileName))
        return room
    }

    private func addSidecars(to room: SavedRoom) throws {
        let photos = directory.appendingPathComponent("\(room.id)/photos")
        try fileManager.createDirectory(at: photos, withIntermediateDirectories: true)
        try Data("original bytes".utf8).write(to: photos.appendingPathComponent("test.jpeg"))
        try Data("[]".utf8).write(to: directory.appendingPathComponent("\(room.id)_wifi.json"))
        try Data().write(to: directory.appendingPathComponent("\(room.id)_floorplan.png"))
        let wall = FloorPlanElement(rect: CGRect(x: 0, y: 0, width: 4, height: 0.15),
                                    rotation: 0, type: .wall, label: nil)
        let plan = FloorPlanData(elements: [wall], boundingBox: wall.rect, roomDimensions: (4, 3, 3))
        try JSONEncoder().encode(plan).write(to: directory.appendingPathComponent("\(room.id)_floorplan.json"))
    }

    @MainActor
    func testFailedSaveRollsBackAndRetryCannotOverwriteExistingScan() async throws {
        let storage = RoomStorageManager(localDirectory: directory)
        let id = UUID()
        let room = SavedRoom(
            id: id, name: "Office", date: Date(), wallCount: 4, doorCount: 0, windowCount: 0,
            objectCount: 0, floorArea: 12, roomWidth: 4, roomHeight: 3, roomDepth: 3,
            usdzFileName: "\(id).usdz", floorPlanFileName: "\(id)_floorplan.png",
            roomType: .office, roomTypeConfidence: 1
        )
        let wall = FloorPlanElement(rect: CGRect(x: 0, y: 0, width: 4, height: 0.15),
                                    rotation: 0, type: .wall, label: nil)
        let plan = FloorPlanData(elements: [wall], boundingBox: wall.rect, roomDimensions: (4, 3, 3))
        let invalid = WiFiSample(id: UUID(), timestamp: Date(), ssid: nil, bssid: nil, rssi: -55,
                                 position: .init(x: .nan, y: 0, z: 0))
        let model = Data("model".utf8)
        XCTAssertThrowsError(try storage.persistRoom(room, floorPlan: plan, wifiSamples: [invalid]) {
            try model.write(to: $0)
        })
        XCTAssertTrue(try fileManager.contentsOfDirectory(atPath: directory.path).isEmpty)

        try storage.persistRoom(room, floorPlan: plan) { try model.write(to: $0) }
        XCTAssertNotNil(storage.getFloorPlanImage(for: room))
        XCTAssertThrowsError(try storage.persistRoom(room, floorPlan: plan) { _ in XCTFail("Existing model") })
        XCTAssertEqual(try Data(contentsOf: storage.getUsdzURL(for: room)), model)
    }

    @MainActor
    func testDeleteRemovesAllAssetsAndToleratesMissingSidecars() async throws {
        let storage = RoomStorageManager(localDirectory: directory)
        let room = try fixture()
        let other = try fixture()
        try addSidecars(to: room)
        try storage.deleteRoom(room)
        XCTAssertEqual(storage.getSavedRooms().map(\.id), [other.id])
        XCTAssertEqual(try fileManager.contentsOfDirectory(atPath: directory.path).count, 2)
        try storage.deleteAllRooms()
        XCTAssertTrue(try fileManager.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    @MainActor
    func testLibraryRejectsMisplacedMetadataAndForeignPaths() async throws {
        let storage = RoomStorageManager(localDirectory: directory)
        let room = try fixture()
        let data = try JSONEncoder().encode(room)
        try data.write(to: directory.appendingPathComponent("\(UUID()).json"))
        try data.write(to: directory.appendingPathComponent("\(room.id)_wifi.json"))
        XCTAssertEqual(storage.getSavedRooms().map(\.id), [room.id])

        let malformed = String(decoding: data, as: UTF8.self)
            .replacingOccurrences(of: room.usdzFileName, with: "another.usdz")
        try Data(malformed.utf8).write(to: directory.appendingPathComponent("\(room.id).json"))
        XCTAssertTrue(storage.getSavedRooms().isEmpty)
    }

    @MainActor
    func testStaleEditCannotOverwriteNewerMetadataOrRecreateDeletedRoom() async throws {
        let storage = RoomStorageManager(localDirectory: directory)
        let original = try fixture()
        var edited = original
        edited.name = "  Кухня  "
        edited.notes = "Keep this"
        try storage.updateRoom(edited)
        XCTAssertThrowsError(try storage.updateRoom(original))
        XCTAssertThrowsError(try storage.deleteRoom(original))
        let latest = try XCTUnwrap(storage.getSavedRooms().first)
        XCTAssertEqual(latest.name, "Кухня")
        XCTAssertEqual(latest.notes, "Keep this")
        try storage.deleteRoom(latest)
        XCTAssertThrowsError(try storage.updateRoom(latest))
        XCTAssertTrue(storage.getSavedRooms().isEmpty)
    }

    @MainActor
    func testBatchExportKeepsDuplicateNamesSeparateAndIncludesOriginalFiles() async throws {
        let storage = RoomStorageManager(localDirectory: directory)
        let name = "../Комната: " + String(repeating: "😃", count: 100)
        let rooms = [try fixture(name: name), try fixture(name: name)]
        for room in rooms { try addSidecars(to: room) }
        let folder = try storage.exportMultipleRooms(rooms, to: directory)
        let folders = try fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        XCTAssertEqual(folders.count, 2)
        let stem = rooms[0].exportFileName
        XCTAssertFalse(stem.contains("/"))
        XCTAssertFalse(stem.contains(":"))
        XCTAssertLessThanOrEqual(stem.utf8.count, 120)
        var models = Set<String>()
        for output in folders {
            let model = try String(contentsOf: output.appendingPathComponent("\(stem).usdz"), encoding: .utf8)
            models.insert(model)
            let files = try fileManager.contentsOfDirectory(atPath: output.path)
            for suffix in ["_metadata.json", "_floorplan.png", "_floorplan.json", "_floorplan.svg", "_wifi.json"] {
                XCTAssertTrue(files.contains(stem + suffix))
            }
            let photo = try Data(contentsOf: output.appendingPathComponent("photos/photo_001.jpeg"))
            XCTAssertEqual(photo, Data("original bytes".utf8))
        }
        XCTAssertEqual(models, Set(rooms.map { $0.id.uuidString }))
    }

    @MainActor
    func testFailedExportCleansUpOnlyItsOwnOutput() async throws {
        let storage = RoomStorageManager(localDirectory: directory)
        let room = try fixture()
        let missing = try fixture()
        let destination = directory.appendingPathComponent("Exports")
        let first = try storage.exportMultipleRooms([room], to: destination)
        try fileManager.removeItem(at: storage.getUsdzURL(for: missing))
        XCTAssertThrowsError(try storage.exportMultipleRooms([room, missing], to: destination))
        XCTAssertEqual(try fileManager.contentsOfDirectory(atPath: destination.path), [first.lastPathComponent])
    }

    @MainActor
    func testMetadataAloneCannotProduceInventedGeometry() async throws {
        let storage = RoomStorageManager(localDirectory: directory)
        let room = try fixture()
        XCTAssertThrowsError(try storage.exportToIFC(for: room))
        XCTAssertThrowsError(try storage.exportToSVG(for: room))
        XCTAssertThrowsError(try storage.exportToDXF(for: room))
    }

    @MainActor
    func testMigrationPreservesOriginalsWithoutRestoringDeletedCloudRooms() async throws {
        let cloud = directory.appendingPathComponent("Cloud")
        let storage = RoomStorageManager(localDirectory: directory, cloudDirectory: { cloud })
        let room = try fixture()
        try addSidecars(to: room)
        try Data().write(to: directory.appendingPathComponent("unrelated.json"))
        XCTAssertEqual(try storage.migrateToICloud(), 1)
        XCTAssertFalse(fileManager.fileExists(atPath: cloud.appendingPathComponent("unrelated.json").path))
        XCTAssertEqual(storage.getSavedRooms().map(\.id), [room.id])
        XCTAssertNotNil(storage.loadFloorPlanData(for: room))
        try storage.deleteRoom(room)
        XCTAssertEqual(try storage.migrateToICloud(), 0)
        XCTAssertTrue(storage.getSavedRooms().isEmpty)
        let original = RoomStorageManager(localDirectory: directory)
        XCTAssertEqual(original.getSavedRooms().map(\.id), [room.id])
    }

    @MainActor
    func testLibrarySearchesNotesAndMaintainsSelectionAcrossFilters() throws {
        var study = try fixture(name: "Study")
        _ = try fixture(name: "Kitchen")
        let store = RoomStorageManager(localDirectory: directory)
        study.notes = "Oak bookcase"
        try store.updateRoom(study)
        let library = SavedRoomsViewController(storage: store)
        library.loadViewIfNeeded()
        library.viewWillAppear(false)
        let search = try XCTUnwrap(library.navigationItem.searchController)
        let table = try XCTUnwrap(library.tableView)
        let first = IndexPath(row: 0, section: 0)
        XCTAssertEqual(table.numberOfRows(inSection: 0), 2)
        search.searchBar.text = " BOOKCASE "
        library.updateSearchResults(for: search)
        XCTAssertEqual(table.numberOfRows(inSection: 0), 1)
        library.setEditing(true, animated: false)
        library.tableView(table, didSelectRowAt: first)
        search.searchBar.text = "Kitchen"
        library.updateSearchResults(for: search)
        XCTAssertNil(table.indexPathsForSelectedRows)
        search.searchBar.text = "Study"
        library.updateSearchResults(for: search)
        XCTAssertEqual(table.indexPathsForSelectedRows, [first])
        search.searchBar.text = "NoSuchRoom"
        library.updateSearchResults(for: search)
        XCTAssertEqual(table.numberOfRows(inSection: 0), 0)
    }
}
