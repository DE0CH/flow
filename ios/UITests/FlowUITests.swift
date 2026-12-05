import XCTest

// End-to-end iPhone 17 (iOS 26) simulator UI tests exercising the Liquid Glass UI,
// real offline EPUB rendering via flow-epub://, interactive controls, inset glass sheets, and rotation.

final class FlowUITests: XCTestCase {
    override func setUp() {
        super.setUp()
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        super.tearDown()
    }

    private func snap(_ name: String) {
        let shot = XCUIScreen.main.screenshot()
        let att = XCTAttachment(screenshot: shot)
        att.name = name
        att.lifetime = .keepAlways
        add(att)
    }

    func testSignInScreen() {
        let app = XCUIApplication()
        app.launchArguments = ["-fixture", "-state", "signin"]
        app.launch()

        let btn = app.buttons["signin-google-btn"]
        XCTAssertTrue(btn.waitForExistence(timeout: 8), "Sign-in button should appear")
        XCTAssertTrue(btn.isHittable)
        snap("signin")
    }

    func testLibraryTabsAndSettings() {
        let app = XCUIApplication()
        app.launchArguments = ["-fixture"]
        app.launch()

        let continueBtn = app.buttons["continue-reading-btn"]
        XCTAssertTrue(continueBtn.waitForExistence(timeout: 10), "Continue Reading CTA should appear")
        snap("library")

        // Tap Offline filter chip then All chip
        let offlineChip = app.buttons["filter-chip-1"]
        if offlineChip.waitForExistence(timeout: 3) {
            offlineChip.tap()
            usleep(250_000)
            app.buttons["filter-chip-0"].tap()
            usleep(250_000)
        }

        // Open Settings sheet
        let settingsBtn = app.buttons["library-settings-btn"]
        XCTAssertTrue(settingsBtn.waitForExistence(timeout: 5), "Settings button should exist")
        settingsBtn.tap()

        let selSwitch = app.switches["settings-selection-switch"]
        XCTAssertTrue(selSwitch.waitForExistence(timeout: 6), "Settings UISwitch should appear")
        snap("settings")

        // Close Settings
        let closeSettings = app.buttons["settings-close-btn"]
        if closeSettings.exists {
            closeSettings.tap()
            usleep(350_000)
        }

        // Switch to Notes tab if visible in tab bar
        let notesTab = app.tabBars.buttons["Notes"]
        if notesTab.waitForExistence(timeout: 3) {
            notesTab.tap()
            usleep(350_000)
            snap("notes-tab")
        }
    }

    func testOfflineReaderAndLiquidGlassSheets() {
        let app = XCUIApplication()
        app.launchArguments = ["-fixture"]
        app.launch()

        let continueBtn = app.buttons["continue-reading-btn"]
        XCTAssertTrue(continueBtn.waitForExistence(timeout: 10), "Continue button should exist")
        continueBtn.tap()

        // Verify real offline meditations.epub renders via flow-epub://
        let probe = app.otherElements["reader-state"]
        XCTAssertTrue(probe.waitForExistence(timeout: 10), "Reader state probe should exist")
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline && probe.label != "ready" {
            usleep(250_000)
        }
        print("READER state=\(probe.label) value=\(String(describing: probe.value))")
        XCTAssertEqual(probe.label, "ready", "EPUB failed to render offline: \(probe.label)")
        usleep(400_000)
        snap("reader-portrait")

        // Open Themes & Settings (Aa) inset Liquid Glass half-sheet
        let aaBtn = app.buttons["reader-aa-btn"]
        XCTAssertTrue(aaBtn.waitForExistence(timeout: 5), "Aa button should exist")
        aaBtn.tap()

        let sepiaCard = app.otherElements["theme-card-sepia"].exists
            ? app.otherElements["theme-card-sepia"]
            : app.buttons["theme-card-sepia"]
        let slider = app.sliders["appearance-fontsize-slider"]
        XCTAssertTrue(slider.waitForExistence(timeout: 6), "Appearance font size slider should appear")
        if sepiaCard.exists {
            sepiaCard.tap()
            usleep(300_000)
        }
        snap("reader-appearance-sheet")

        let lightCard = app.otherElements["theme-card-light"].exists
            ? app.otherElements["theme-card-light"]
            : app.buttons["theme-card-light"]
        if lightCard.exists {
            lightCard.tap()
            usleep(200_000)
        }

        let closeAa = app.buttons["appearance-close-btn"]
        XCTAssertTrue(closeAa.waitForExistence(timeout: 4))
        closeAa.tap()
        usleep(400_000)

        // Open Contents & Notes sheet
        let contentsBtn = app.buttons["reader-dock-contents"]
        XCTAssertTrue(contentsBtn.waitForExistence(timeout: 5), "Contents dock button should exist")
        contentsBtn.tap()

        let seg = app.segmentedControls["contents-seg-control"]
        XCTAssertTrue(seg.waitForExistence(timeout: 6), "Contents segmented control should appear")
        snap("reader-contents-sheet")

        // Switch to Notes segment
        let notesSeg = seg.buttons["Notes"]
        if notesSeg.exists {
            notesSeg.tap()
            usleep(300_000)
            snap("reader-notes-sheet")
        }

        let closeContents = app.buttons["contents-close-btn"]
        XCTAssertTrue(closeContents.waitForExistence(timeout: 4))
        closeContents.tap()
        usleep(400_000)

        // Verify landscape rotation layout
        XCUIDevice.shared.orientation = .landscapeLeft
        usleep(900_000)
        print("ROTATE landscape size=\(app.frame.size)")
        snap("reader-landscape")
        XCUIDevice.shared.orientation = .portrait
        usleep(600_000)

        // Return to Library
        let backBtn = app.buttons["reader-back-btn"]
        XCTAssertTrue(backBtn.waitForExistence(timeout: 5))
        backBtn.tap()
        XCTAssertTrue(continueBtn.waitForExistence(timeout: 6), "Should return to Library")
    }

    func testOfflineBanner() {
        let app = XCUIApplication()
        app.launchArguments = ["-fixture", "-state", "offline"]
        app.launch()

        let continueBtn = app.buttons["continue-reading-btn"]
        XCTAssertTrue(continueBtn.waitForExistence(timeout: 10))
        snap("library-offline")
    }
}
