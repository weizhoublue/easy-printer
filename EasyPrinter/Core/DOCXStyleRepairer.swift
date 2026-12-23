import Foundation

nonisolated struct DOCXStyleRepairer: Sendable {
    func repair(sourceURL: URL, workingDirectory: URL) throws -> URL {
        guard sourceURL.pathExtension.lowercased() == "docx" else { return sourceURL }

        let fileManager = FileManager.default
        let unpackedURL = workingDirectory.appendingPathComponent("document", isDirectory: true)
        try fileManager.createDirectory(at: unpackedURL, withIntermediateDirectories: true)
        try runArchiveTool(
            executable: "/usr/bin/unzip",
            arguments: ["-q", "-o", sourceURL.path, "-d", unpackedURL.path],
            currentDirectoryURL: nil
        )

        let wordDirectory = unpackedURL.appendingPathComponent("word", isDirectory: true)
        let stylesURL = wordDirectory.appendingPathComponent("styles.xml")
        let declaredStyleIDs: Set<String>
        if fileManager.fileExists(atPath: stylesURL.path) {
            let styles = try XMLDocument(contentsOf: stylesURL, options: [.nodePreserveWhitespace])
            declaredStyleIDs = Set(try styles.nodes(forXPath: "//*[local-name()='style']").compactMap {
                attribute(named: "styleId", in: $0)
            })
        } else {
            declaredStyleIDs = []
        }

        var changed = false
        let enumerator = fileManager.enumerator(
            at: wordDirectory,
            includingPropertiesForKeys: nil
        )
        let documentURLs = (enumerator?.allObjects as? [URL]) ?? []
        for url in documentURLs where url.pathExtension.lowercased() == "xml" {
            guard url.lastPathComponent != "styles.xml" else { continue }
            guard let document = try? XMLDocument(contentsOf: url, options: [.nodePreserveWhitespace]) else { continue }
            let references = try document.nodes(
                forXPath: "//*[local-name()='pStyle' or local-name()='rStyle']"
            )
            var documentChanged = false
            for reference in references {
                let styleID = attribute(named: "val", in: reference)
                if styleID.map({ !declaredStyleIDs.contains($0) }) ?? true {
                    reference.detach()
                    documentChanged = true
                    changed = true
                }
            }
            if documentChanged {
                try document.xmlData.write(to: url)
            }
        }
        guard changed else {
            return sourceURL
        }

        let repairedURL = workingDirectory
            .appendingPathComponent("repaired", isDirectory: true)
            .appendingPathComponent(sourceURL.lastPathComponent)
        try fileManager.createDirectory(
            at: repairedURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try runArchiveTool(
            executable: "/usr/bin/zip",
            arguments: ["-q", "-r", repairedURL.path, "."],
            currentDirectoryURL: unpackedURL
        )
        return repairedURL
    }

    private func attribute(named name: String, in node: XMLNode) -> String? {
        (node as? XMLElement)?.attributes?.first { $0.localName == name }?.stringValue
    }

    private func runArchiveTool(
        executable: String,
        arguments: [String],
        currentDirectoryURL: URL?
    ) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = currentDirectoryURL
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            throw WordConversionError.invalidInput("无法读取 DOCX 压缩包")
        }
        guard process.terminationStatus == 0 else {
            throw WordConversionError.invalidInput("无法修复 DOCX 样式")
        }
    }
}
