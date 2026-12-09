import XCTest
@testable import EasyPrinter

final class PageRangeTests: XCTestCase {
    func testBlankRangeSelectsAllPages() throws {
        XCTAssertEqual(try PageRangeParser.parse("", pageCount: 3).pages, [1, 2, 3])
        XCTAssertEqual(try PageRangeParser.parse("   ", pageCount: 2).pages, [1, 2])
    }

    func testRangesAreSortedDeduplicatedAndNormalized() throws {
        let selection = try PageRangeParser.parse("5,1-3,2， 4-5", pageCount: 5)
        XCTAssertEqual(selection.pages, [1, 2, 3, 4, 5])
        XCTAssertEqual(selection.displayString, "1-5")
    }

    func testDisplayStringCompactsOnlyConsecutivePages() throws {
        let selection = try PageRangeParser.parse("1-3,5,8-10", pageCount: 10)
        XCTAssertEqual(selection.displayString, "1-3,5,8-10")
    }

    func testWhitespaceAroundRangeBoundariesIsAccepted() throws {
        XCTAssertEqual(try PageRangeParser.parse(" 1 - 3 , 5 ", pageCount: 5).pages, [1, 2, 3, 5])
    }

    func testReversedRangeIsRejected() {
        XCTAssertThrowsError(try PageRangeParser.parse("5-3", pageCount: 5)) {
            XCTAssertEqual($0 as? PageRangeError, .invalidRange("5-3"))
        }
    }

    func testOutOfBoundsPageReportsDocumentPageCount() {
        XCTAssertThrowsError(try PageRangeParser.parse("1,6", pageCount: 5)) {
            XCTAssertEqual($0 as? PageRangeError, .pageOutOfBounds(6, pageCount: 5))
        }
    }

    func testZeroNegativeAndNonNumericPagesAreRejected() {
        for input in ["0", "-1", "one", "1.5"] {
            XCTAssertThrowsError(try PageRangeParser.parse(input, pageCount: 5), "Expected '\(input)' to fail")
        }
    }

    func testEmptyComponentsAndMalformedRangesAreRejected() {
        for input in ["1,,2", ",1", "1,", "1-2-3", "1-"] {
            XCTAssertThrowsError(try PageRangeParser.parse(input, pageCount: 5), "Expected '\(input)' to fail")
        }
    }

    func testEmptyDocumentIsRejected() {
        XCTAssertThrowsError(try PageRangeParser.parse("", pageCount: 0)) {
            XCTAssertEqual($0 as? PageRangeError, .documentHasNoPages)
        }
    }
}
