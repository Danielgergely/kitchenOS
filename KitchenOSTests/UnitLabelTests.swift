import XCTest
@testable import KitchenOS

final class UnitLabelTests: XCTestCase {
    func testCountedUnitsPluralize() {
        XCTAssertEqual(Unit.piece.quantity(1), "1 piece")
        XCTAssertEqual(Unit.piece.quantity(4), "4 pieces")
        XCTAssertEqual(Unit.pack.quantity(2), "2 packs")
        XCTAssertEqual(Unit.g.quantity(250), "250 g")
    }

    func testUseByText() {
        let now = Date()
        let day = { (n: Int) in Calendar.current.date(byAdding: .day, value: n, to: now)! }
        XCTAssertEqual(UseByText.text(day(-1), now: now), "Expired")
        XCTAssertEqual(UseByText.text(now, now: now), "Today")
        XCTAssertEqual(UseByText.text(day(1), now: now), "Tomorrow")
        XCTAssertEqual(UseByText.text(day(5), now: now), "5 days")
    }
}
