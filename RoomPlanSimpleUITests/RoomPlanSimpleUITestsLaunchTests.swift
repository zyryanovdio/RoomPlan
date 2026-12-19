import XCTest

final class RoomPlanSimpleUITestsLaunchTests: XCTestCase {
    @MainActor
    func testHomeWithLongTranslations() {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        app.launch()
        let example = app.buttons["home.example"]
        XCTAssertTrue(example.waitForExistence(timeout: 10))
        XCTAssertTrue(example.label.contains("Beispielraum"))
        XCTAssertTrue(app.buttons["home.settings"].isHittable)
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = "Home"
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
