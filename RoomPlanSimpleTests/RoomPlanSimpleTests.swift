import XCTest
import SceneKit
@testable import RoomPlanSimple

final class RoomPlanSimpleTests: XCTestCase {
    @MainActor
    func testExampleOpensAndExportsOutsideTheLibrary() throws {
        let (room, store) = try ExampleRoom.prepare()
        defer { try? store.deleteRoom(room) }
        XCTAssertFalse(RoomStorageManager.shared.getSavedRooms().contains { $0.id == room.id })
        let model = store.getUsdzURL(for: room)
        let scene = try SCNScene(url: model)
        XCTAssertFalse(scene.rootNode.childNodes.isEmpty)
        XCTAssertNotNil(store.getFloorPlanImage(for: room))
        let plan = try XCTUnwrap(store.loadFloorPlanData(for: room))
        XCTAssertEqual(plan.boundingBox.width * plan.boundingBox.height, CGFloat(room.floorArea))
        let formats: [(String, (SavedRoom) throws -> URL)] = [
            ("obj", store.exportToOBJ), ("stl", store.exportToSTL),
            ("svg", store.exportToSVG), ("dxf", store.exportToDXF), ("ifc", store.exportToIFC)
        ]
        for (ext, export) in formats {
            let url = try export(room)
            defer { try? FileManager.default.removeItem(at: url) }
            XCTAssertEqual(url.pathExtension, ext)
            let data = try Data(contentsOf: url)
            XCTAssertGreaterThan(data.count, 100, "Empty \(ext)")
            if ext == "obj" {
                let text = String(decoding: data, as: UTF8.self)
                XCTAssertTrue(text.contains("v "))
                XCTAssertTrue(text.contains("f "))
            }
        }
    }

    func testSupportedLanguagesContainTheSameKeysAndFormatArguments() throws {
        func table(_ language: String) throws -> [String: String] {
            let url = try XCTUnwrap(Bundle.main.url(forResource: "Localizable", withExtension: "strings",
                                                   subdirectory: nil, localization: language))
            XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, "\(language).lproj")
            return try PropertyListDecoder().decode([String: String].self, from: Data(contentsOf: url))
        }
        let original = try table("en")
        let pattern = try NSRegularExpression(pattern: #"%(?:\d+\$)?(?:\.\d+)?(?:lld|ld|d|f|@)"#)
        func placeholders(_ string: String) -> [String] {
            pattern.matches(in: string, range: NSRange(string.startIndex..., in: string)).map {
                (string as NSString).substring(with: $0.range)
            }.sorted()
        }
        for language in AppSettings.AppLanguage.allCases where language != .system {
            let strings = try table(language.rawValue)
            XCTAssertEqual(strings.keys.sorted(), original.keys.sorted(), language.rawValue)
            for (key, format) in original {
                let value = try XCTUnwrap(strings[key])
                XCTAssertFalse(value.isEmpty, key)
                XCTAssertEqual(placeholders(format), placeholders(value), "\(language) · \(key)")
            }
        }
    }
}
