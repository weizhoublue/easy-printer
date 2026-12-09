import Foundation
import XCTest
@testable import EasyPrinter

final class TemporaryPrintStoreTests: XCTestCase {
    func testCleanupDeletesOnlyExpiredHistoricalBatches() throws {
        let rootURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("EasyPrinterStoreTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: rootURL) }

        let currentID = UUID()
        let store = try TemporaryPrintStore(rootURL: rootURL, batchID: currentID)
        let expiredDirectory = rootURL.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let recentDirectory = rootURL.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: expiredDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: recentDirectory, withIntermediateDirectories: true)

        let now = Date()
        let expiredDate = now.addingTimeInterval(-25 * 60 * 60)
        try FileManager.default.setAttributes(
            [.modificationDate: expiredDate],
            ofItemAtPath: expiredDirectory.path
        )

        try store.cleanupExpiredBatches(olderThan: 24 * 60 * 60, now: now)

        XCTAssertFalse(FileManager.default.fileExists(atPath: expiredDirectory.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: recentDirectory.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.batchDirectory.path))
        XCTAssertEqual(store.batchDirectory.lastPathComponent, currentID.uuidString)
    }
}
