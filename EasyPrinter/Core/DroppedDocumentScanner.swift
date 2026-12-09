import Foundation

nonisolated struct DroppedDocumentScanResult: Equatable, Sendable {
    let files: [URL]
    let skippedUnsupportedCount: Int
    let errors: [String]
    let scannedDirectoryCount: Int
}

nonisolated struct DroppedDocumentScanner: Sendable {
    static var supportedExtensions: Set<String> { SupportedDocumentTypes.allExtensions }

    func scan(urls: [URL]) -> DroppedDocumentScanResult {
        let fileManager = FileManager.default
        var files: [URL] = []
        var seenPaths = Set<String>()
        var skippedUnsupportedCount = 0
        var errors: [String] = []
        var scannedDirectoryCount = 0

        func appendFile(_ url: URL) {
            let path = url.standardizedFileURL.resolvingSymlinksInPath().path
            guard seenPaths.insert(path).inserted else { return }
            files.append(url)
        }

        for url in urls {
            let values = try? url.resourceValues(forKeys: [
                .isDirectoryKey,
                .isPackageKey,
                .isSymbolicLinkKey
            ])

            if values?.isSymbolicLink == true {
                continue
            }

            guard values?.isDirectory == true else {
                // Keep directly dropped file URLs so the importer can report
                // unsupported or unreadable files on the files page.
                appendFile(url)
                continue
            }

            guard values?.isPackage != true else {
                continue
            }

            scannedDirectoryCount += 1
            guard let enumerator = fileManager.enumerator(
                at: url,
                includingPropertiesForKeys: [
                    .isDirectoryKey,
                    .isRegularFileKey,
                    .isSymbolicLinkKey
                ],
                options: [.skipsHiddenFiles, .skipsPackageDescendants],
                errorHandler: { failingURL, error in
                    errors.append("\(failingURL.lastPathComponent)：\(error.localizedDescription)")
                    return true
                }
            ) else {
                errors.append("\(url.lastPathComponent)：无法读取目录")
                continue
            }

            var discovered: [URL] = []
            for case let item as URL in enumerator {
                let itemValues = try? item.resourceValues(forKeys: [
                    .isRegularFileKey,
                    .isSymbolicLinkKey
                ])
                guard itemValues?.isSymbolicLink != true,
                      itemValues?.isRegularFile == true else { continue }

                guard !item.lastPathComponent.hasPrefix("~$") else {
                    skippedUnsupportedCount += 1
                    continue
                }

                if Self.supportedExtensions.contains(item.pathExtension.lowercased()) {
                    discovered.append(item)
                } else {
                    skippedUnsupportedCount += 1
                }
            }

            discovered.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            discovered.forEach(appendFile)
        }

        return DroppedDocumentScanResult(
            files: files,
            skippedUnsupportedCount: skippedUnsupportedCount,
            errors: errors,
            scannedDirectoryCount: scannedDirectoryCount
        )
    }
}
