import XCTest

@MainActor
final class RoomPlanSimpleUITests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
        app.launchArguments = ["-AppleLanguages", "(ru)", "-AppleLocale", "ru_RU"]
        app.launch()
    }

    private func tap(_ id: String) {
        let button = app.buttons[id]
        XCTAssertTrue(button.waitForExistence(timeout: 10), id)
        button.tap()
    }

    private func capture(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testExampleAndExport() {
        capture("HomeRU")
        tap("home.example")
        XCTAssertTrue(app.descendants(matching: .any)["viewer.model"].waitForExistence(timeout: 15))
        tap("viewer.reset")
        capture("Model")
        let modes = app.segmentedControls["viewer.modes"]
        modes.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.descendants(matching: .any)["viewer.plan"].waitForExistence(timeout: 5))
        capture("Plan")
        tap("viewer.details")
        tap("details.close")
        tap("viewer.export")
        let svg = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'SVG'")).firstMatch
        XCTAssertTrue(svg.waitForExistence(timeout: 5))
        capture("Export")
        svg.tap()
        XCTAssertTrue(app.otherElements["ActivityListView"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.alerts.count, 0)
    }

    func testLibrarySettingsAndGuide() {
        tap("home.library")
        tap("library.close")
        tap("home.settings")
        XCTAssertTrue(app.switches.firstMatch.waitForExistence(timeout: 5))
        capture("Settings")
        app.cells["settings.language"].tap()
        app.buttons["English"].tap()
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        app.cells["settings.language"].tap()
        app.buttons["System Default"].tap()
        XCTAssertTrue(app.navigationBars["Настройки"].waitForExistence(timeout: 5))
        tap("settings.done")
        tap("home.help")
        app.cells["help.scanning"].tap()
        XCTAssertTrue(app.staticTexts["help.scanning.content"].waitForExistence(timeout: 5))
        capture("Guide")
        tap("help.done")
        XCTAssertTrue(app.buttons["home.example"].waitForExistence(timeout: 5))
        #if targetEnvironment(simulator)
        XCTAssertFalse(app.buttons["home.scan"].exists)
        #endif
    }
}
