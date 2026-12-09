import Foundation

nonisolated struct ConvertedDocumentStore: Sendable {
    let directoryURL: URL

    init() throws {
        let applicationSupport = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        directoryURL = applicationSupport
            .appendingPathComponent("EasyPrinter", isDirectory: true)
            .appendingPathComponent("ConvertedDocuments", isDirectory: true)
    }

    init(directoryURL: URL) {
        self.directoryURL = directoryURL
    }

    func outputURL(for sourceURL: URL) throws -> URL {
        try FileManager.default.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true
        )
        cleanupOldFiles()

        let baseName = sourceURL.deletingPathExtension().lastPathComponent
            .replacingOccurrences(of: "/", with: "_")
        return directoryURL.appendingPathComponent(
            "\(UUID().uuidString)-\(baseName).pdf"
        )
    }

    func cleanupOldFiles() {
        let cutoff = Date().addingTimeInterval(-8 * 24 * 60 * 60)
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.contentModificationDateKey]
        ) else { return }

        for file in files {
            let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate
            if let modified, modified < cutoff {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }
}
