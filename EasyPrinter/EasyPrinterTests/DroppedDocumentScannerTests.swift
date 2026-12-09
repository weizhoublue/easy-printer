import Foundation
import XCTest
@testable import EasyPrinter

final class DroppedDocumentScannerTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("EasyPrinterScannerTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root {
            try? FileManager.default.removeItem(at: root)
        }
    }

    func testScanFindsNestedPDFsAndSkipsUnsupportedOrHiddenFiles() throws {
        let nested = root.appendingPathComponent("nested", isDirectory: true)
        let deep = nested.appendingPathComponent("deep", isDirectory: true)
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)

        try writeFile(root.appendingPathComponent("outer.pdf"))
        try writeFile(nested.appendingPathComponent("inner.pdf"))
        try writeFile(deep.appendingPathComponent("deepest.pdf"))
        try writeFile(root.appendingPathComponent("notes.txt"))
        try writeFile(root.appendingPathComponent(".hidden.pdf"))

        let result = DroppedDocumentScanner().scan(urls: [root])

        XCTAssertEqual(result.scannedDirectoryCount, 1)
        XCTAssertEqual(result.errors, [])
        XCTAssertEqual(result.skippedUnsupportedCount, 1)
        XCTAssertEqual(
            result.files.map(\.lastPathComponent),
            ["deepest.pdf", "inner.pdf", "outer.pdf"]
        )
    }

    func testScanKeepsDirectFilesAndDeduplicatesOverlappingInputs() throws {
        let nested = root.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        let outer = root.appendingPathComponent("outer.pdf")
        try writeFile(outer)
        try writeFile(nested.appendingPathComponent("inner.pdf"))
        let unsupported = root.appendingPathComponent("notes.txt")
        try writeFile(unsupported)

        let result = DroppedDocumentScanner().scan(urls: [root, outer, unsupported])

        XCTAssertEqual(result.files.count, 3)
        XCTAssertEqual(Set(result.files.map(\.lastPathComponent)), ["outer.pdf", "inner.pdf", "notes.txt"])
    }

    func testScanSkipsSymbolicLinks() throws {
        let real = root.appendingPathComponent("real", isDirectory: true)
        let link = root.appendingPathComponent("link", isDirectory: true)
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try writeFile(real.appendingPathComponent("inside.pdf"))
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)

        let result = DroppedDocumentScanner().scan(urls: [link])

        XCTAssertTrue(result.files.isEmpty)
    }

    func testScanReportsNoFilesForEmptyDirectory() throws {
        let empty = root.appendingPathComponent("empty", isDirectory: true)
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)

        let result = DroppedDocumentScanner().scan(urls: [empty])

        XCTAssertTrue(result.files.isEmpty)
        XCTAssertEqual(result.skippedUnsupportedCount, 0)
        XCTAssertEqual(result.errors, [])
    }

    private func writeFile(_ url: URL) throws {
        try Data("test".utf8).write(to: url)
    }
}
