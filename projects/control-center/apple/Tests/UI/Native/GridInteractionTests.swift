import XCTest

/// Verify dashboard commands against the fixture transport.
@MainActor final class GridInteractionTests: XCTestCase {
    private var lastWriteCount = 0
    private func launch(appID: String? = nil, writes: Bool = true) -> XCUIApplication {
        lastWriteCount = 0
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .landscapeLeft
        let app = XCUIApplication()
        // Controls assertions must not depend on a slow CI gesture racing the
        // idle wake overlay. PanelReturnTests separately exercises idle/wake.
        app.launchArguments = [
            "-hybridFixtures", "-hybridStill", "-hideFixtureTrace", "-notificationHold", "-panel.idleDimming", "NO",
        ]
        if writes { app.launchArguments.append("-hybridControlWrites") }
        if let appID { app.launchArguments += ["-previewApp", appID] }
        app.launch()
        return app
    }
    private func expectWrite(_ procedure: String, in app: XCUIApplication) {
        let trace = app.staticTexts["fixture-control-write"]
        let received = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in
                trace.label.hasSuffix(":" + procedure)
                    && (Int(trace.label.split(separator: ":").first ?? "0") ?? 0) > self.lastWriteCount
            }, object: trace)
        XCTAssertEqual(XCTWaiter.wait(for: [received], timeout: 10), .completed, procedure)
        lastWriteCount = Int(trace.label.split(separator: ":").first ?? "0") ?? lastWriteCount
    }
    func testLightTogglesAndBrightnessReachBackend() {
        let app = launch(appID: "lights")
        defer { app.terminate() }
        for key in ["ceiling", "cabinet", "bedroom", "livingRoom"] {
            let control = app.buttons["controller-toggle-\(key)"]
            XCTAssertTrue(control.waitForExistence(timeout: 15))
            control.tap()
            expectWrite("controls.toggle", in: app)
            XCTAssertTrue(app.descendants(matching: .any)["app-screen-lights"].firstMatch.exists)
        }
        let lamps = app.buttons["controller-toggle-bedroom"]
        if lamps.value as? String == "Off" {
            lamps.tap()
            expectWrite("controls.toggle", in: app)
        }
        let bar = app.descendants(matching: .any)["lamp-brightness"].firstMatch
        XCTAssertTrue(bar.isHittable)
        bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
            .press(forDuration: 0.1, thenDragTo: bar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)))
        expectWrite("controls.setLampBrightness", in: app)
        let temperature = app.descendants(matching: .any)["lamp-temperature"].firstMatch
        XCTAssertTrue(temperature.isHittable)
        temperature.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
            .press(
                forDuration: 0.1, thenDragTo: temperature.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5)))
        expectWrite("controls.setWhiteKelvin", in: app)
    }
    func testWallClimateStepsAndOptions() {
        let app = launch()
        defer { app.terminate() }
        let options = app.buttons["wall-climate-options"]
        XCTAssertTrue(options.waitForExistence(timeout: 15))
        app.buttons["tile-climate-up"].tap()
        expectWrite("climate.setTarget", in: app)
        XCTAssertEqual(options.value as? String, "Cool to 71°, room 73°")
        app.buttons["tile-climate-down"].tap()
        expectWrite("climate.setTarget", in: app)
        XCTAssertEqual(options.value as? String, "Cool to 70°, room 73°")
        options.tap()
        XCTAssertTrue(app.buttons["mode-cool"].isSelected)
        app.buttons["mode-heat"].tap()
        expectWrite("climate.setMode", in: app)
        XCTAssertTrue(app.buttons["mode-heat"].isSelected)
        app.buttons["climate-fan-auto"].tap()
        expectWrite("controls.toggle", in: app)
        XCTAssertTrue(app.buttons["climate-fan-auto"].isSelected)
        app.buttons["mode-off"].tap()
        expectWrite("climate.setMode", in: app)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
        XCTAssertFalse(app.buttons["tile-climate-up"].isEnabled)
        XCTAssertFalse(app.buttons["tile-climate-down"].isEnabled)
        XCTAssertTrue(options.isEnabled)
    }
    func testClimateSetpointAndIndependentFanReachBackend() {
        let app = launch(appID: "climate")
        defer { app.terminate() }
        XCTAssertTrue(app.staticTexts["climate-value"].waitForExistence(timeout: 15), app.debugDescription)
        let slider = app.windows.firstMatch
        slider.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6))
            .press(forDuration: 0.1, thenDragTo: slider.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)))
        expectWrite("climate.setTarget", in: app)
        app.buttons["climate-more"].tap()
        XCTAssertTrue(app.buttons["mode-heat"].exists)
        XCTAssertTrue(app.buttons["mode-cool"].exists)
        XCTAssertTrue(app.buttons["mode-off"].exists)
        XCTAssertFalse(app.buttons["mode-heat_cool"].exists)
        app.buttons["climate-fan-auto"].tap()
        expectWrite("controls.toggle", in: app)
        XCTAssertTrue(app.descendants(matching: .any)["app-screen-climate"].firstMatch.exists)
    }
    func testFailedFanCommandKeepsNativePageWithoutItsOwnBanner() {
        let app = launch(appID: "climate", writes: false)
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["climate-more"].waitForExistence(timeout: 15))
        app.buttons["climate-more"].tap()
        let fan = app.buttons["climate-fan-auto"]
        XCTAssertTrue(fan.waitForExistence(timeout: 15))
        let original = fan.isSelected
        fan.tap()
        let ownBanner = expectation(
            for: NSPredicate(format: "exists == true"), evaluatedWith: app.buttons["notification-banner-fan"])
        ownBanner.isInverted = true
        wait(for: [ownBanner], timeout: 3)
        XCTAssertEqual(fan.isSelected, original)
        XCTAssertTrue(app.buttons["mode-cool"].isSelected)
    }
}
