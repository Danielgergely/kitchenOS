//
//  PromoTourTests.swift
//  KitchenOSUITests
//
//  Walks through the app with sample data while `simctl io recordVideo` films it. Skipped unless
//  TEST_RUNNER_PROMO_PHOTOS points at the sample photo folder. Prints "MARK <name> <epoch>" for the cut.
//

import XCTest

final class PromoTourTests: XCTestCase {
    private var app: XCUIApplication!

    @MainActor
    func testTour() throws {
        guard let photos = ProcessInfo.processInfo.environment["PROMO_PHOTOS"] else { throw XCTSkip("Only for recording") }
        continueAfterFailure = true
        app = XCUIApplication()
        app.launchArguments = ["-AppleLocale", "en_GB", "-seedSampleData", "-samplePhotos", photos, "-debugTab", "today"]
        app.launch()
        pause(3)

        mark("today"); pause(1.5)
        app.swipeUp(velocity: .slow); pause(1.5)

        tab("Plan"); pause(1.5)
        // Neighbouring weeks are loaded too, so pick the one on screen.
        let slots = app.buttons.matching(identifier: "Add Lunch, Saturday")
        _ = slots.firstMatch.waitForExistence(timeout: 4)
        if let slot = slots.allElementsBoundByIndex.first(where: \.isHittable) { tap(slot) }; pause(1.5)
        mark("pick")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.87)).tap(); pause(2)

        tab("Shopping"); pause(1.2)
        for item in ["Spinach", "Tomato", "Lemon"] { tapRow(item); pause(0.4) }
        pause(1)

        tab("Pantry"); pause(1.5)
        app.swipeUp(velocity: .slow); pause(1.2)

        tab("Recipes"); pause(1.2)
        app.swipeUp(velocity: .slow); pause(0.6)
        app.swipeDown(velocity: .slow); pause(0.6)
        tapRow("Chickpea Coconut Curry"); pause(1)
        app.swipeUp(velocity: .slow); pause(1.5)
        tap(app.buttons["Cook"].firstMatch); pause(1.5)
        tap(app.buttons["Next"].firstMatch); pause(1.5)
        tap(app.buttons["Next"].firstMatch); pause(4)
        mark("end")
    }

    private func tab(_ name: String) {
        mark(name)
        tap(app.tabBars.buttons[name].firstMatch)
    }

    private func tap(_ element: XCUIElement) {
        guard element.waitForExistence(timeout: 4) else { print("MISSING \(element)"); return }
        mark("tap")
        element.tap()
    }

    private func tapRow(_ title: String) {
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", title))
        _ = rows.firstMatch.waitForExistence(timeout: 4)
        guard let row = rows.allElementsBoundByIndex.last(where: \.isHittable) else { print("MISSING \(title)"); return }
        tap(row)
    }

    private func pause(_ seconds: TimeInterval) { Thread.sleep(forTimeInterval: seconds) }
    private func mark(_ name: String) { print("MARK \(name) \(Date().timeIntervalSince1970)") }
}
