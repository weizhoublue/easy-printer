import Foundation

nonisolated struct BatchHistoryStore: Sendable {
    let fileURL: URL

    init() throws {
        let applicationSupport = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        fileURL = applicationSupport
            .appendingPathComponent("EasyPrinter", isDirectory: true)
            .appendingPathComponent("BatchHistory", isDirectory: true)
            .appendingPathComponent("batches.json")
    }

    init(fileURL: URL) {
        self.fileURL = fileURL
    }

    func load() throws -> [PrintBatch] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        let data = try Data(contentsOf: fileURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([PrintBatch].self, from: data)
    }

    func save(_ batches: [PrintBatch]) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(batches)
        try data.write(to: fileURL, options: .atomic)
    }
}
