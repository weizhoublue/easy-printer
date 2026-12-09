import Foundation

nonisolated struct TemporaryPrintStore: Sendable {
    private var fileManager: FileManager { .default }
    private let rootURL: URL
    let batchDirectory: URL

    init(batchID: UUID = UUID()) throws {
        let applicationSupport = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let rootURL = applicationSupport
            .appendingPathComponent("EasyPrinter", isDirectory: true)
            .appendingPathComponent("TemporaryPrintJobs", isDirectory: true)
        try self.init(rootURL: rootURL, batchID: batchID)
    }

    init(rootURL: URL, batchID: UUID = UUID()) throws {
        self.rootURL = rootURL
        batchDirectory = rootURL.appendingPathComponent(batchID.uuidString, isDirectory: true)
        try fileManager.createDirectory(at: batchDirectory, withIntermediateDirectories: true)
        try cleanupExpiredBatches(olderThan: 24 * 60 * 60)
    }

    func outputURL(for sourceURL: URL) -> URL {
        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        return batchDirectory
            .appendingPathComponent("\(UUID().uuidString)-\(baseName)")
            .appendingPathExtension("pdf")
    }

    func cleanupExpiredBatches(olderThan age: TimeInterval, now: Date = Date()) throws {
        guard let children = try? fileManager.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }

        for child in children where child.lastPathComponent != batchDirectory.lastPathComponent {
            let values = try? child.resourceValues(forKeys: [.contentModificationDateKey])
            guard let modified = values?.contentModificationDate,
                  now.timeIntervalSince(modified) > age else { continue }
            try? fileManager.removeItem(at: child)
        }
    }
}
