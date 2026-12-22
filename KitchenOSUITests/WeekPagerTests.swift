//
//  WeekPagerTests.swift
//  KitchenOSUITests
//

import XCTest

/// Paging through the weeks by button and by swipe. Run it on a phone and on an iPad: the pager differs in width.
final class WeekPagerTests: XCTestCase {
    @MainActor
    func testButtonsAndSwipesChangeTheWeek() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-seedSampleData", "-debugTab", "plan"]
        app.launch()
        expect("This week", in: app)

        app.buttons["Next week"].tap()
        expect("Next week", in: app)
        app.buttons["Previous week"].tap()
        expect("This week", in: app)

        let left = app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.3))
        let right = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.3))
        left.press(forDuration: 0.02, thenDragTo: right, withVelocity: .fast, thenHoldForDuration: 0)
        expect("Last week", in: app)
        right.press(forDuration: 0.02, thenDragTo: left, withVelocity: .fast, thenHoldForDuration: 0)
        expect("This week", in: app)

        for _ in 1...3 { app.buttons["Next week"].tap() }
        app.buttons["Back to this week"].tap()
        expect("This week", in: app)
    }

    @MainActor
    private func expect(_ title: String, in app: XCUIApplication) {
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 5), "Expected \(title)")
    }
}
