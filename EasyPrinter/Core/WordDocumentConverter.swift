import Foundation

nonisolated enum WordConversionError: Error, LocalizedError, Equatable {
    case converterUnavailable
    case conversionFailed(String)
    case timedOut
    case outputMissing
    case invalidInput(String)

    var errorDescription: String? {
        switch self {
        case .converterUnavailable:
            return "未找到 LibreOffice。请安装 LibreOffice，或将 Word 文档另存为 PDF 后拖入。"
        case .conversionFailed(let detail):
            return "Word 转换为 PDF 失败。\(detail)"
        case .timedOut:
            return "Word 转换为 PDF 超时。"
        case .outputMissing:
            return "Word 转换没有生成 PDF。"
        case .invalidInput(let reason):
            return "Word 文件无效：\(reason)。"
        }
    }
}

nonisolated struct WordDocumentConverter: Sendable {
    static var isAvailable: Bool {
        executableURL != nil
    }

    static var detectedPath: String? {
        executableURL?.path
    }

    private static var executableURL: URL? {
        let candidates = [
            "/Applications/LibreOffice.app/Contents/MacOS/soffice",
            "/opt/homebrew/bin/soffice",
            "/usr/local/bin/soffice"
        ]
        return candidates
            .map { URL(fileURLWithPath: $0) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    static func validate(sourceURL: URL) throws {
        let name = sourceURL.lastPathComponent
        guard !name.hasPrefix("~$") else {
            throw WordConversionError.invalidInput("这是 Office 临时锁文件")
        }

        let fileSize = (try? sourceURL.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        guard fileSize > 0 else {
            throw WordConversionError.invalidInput("文件为空")
        }

        guard let handle = try? FileHandle(forReadingFrom: sourceURL) else {
            throw WordConversionError.invalidInput("无法读取文件")
        }
        defer { try? handle.close() }
        let header = (try? handle.read(upToCount: 16)) ?? Data()

        switch sourceURL.pathExtension.lowercased() {
        case "docx":
            guard header.starts(with: Data([0x50, 0x4B])) else {
                throw WordConversionError.invalidInput("不是有效的 DOCX 压缩包")
            }
        case "doc":
            let oleHeader = Data([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1])
            let rtfHeader = Data("{\\rtf".utf8)
            let prefix = String(data: header, encoding: .ascii)?.lowercased() ?? ""
            let isHTML = prefix.hasPrefix("<html") || prefix.hasPrefix("<!doctype")
            guard header.starts(with: oleHeader) || header.starts(with: rtfHeader) || isHTML else {
                throw WordConversionError.invalidInput("不是有效的 DOC 文件")
            }
        default:
            break
        }
    }

    func convert(sourceURL: URL, outputURL: URL) throws {
        try Self.validate(sourceURL: sourceURL)

        guard let executableURL = Self.executableURL else {
            throw WordConversionError.converterUnavailable
        }

        let fileManager = FileManager.default
        let workingDirectory = fileManager.temporaryDirectory
            .appendingPathComponent("EasyPrinterWord-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: workingDirectory, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: workingDirectory) }

        let profileURL = workingDirectory.appendingPathComponent("profile", isDirectory: true)
        let process = Process()
        process.executableURL = executableURL
        process.arguments = [
            "--headless",
            "--norestore",
            "--invisible",
            "-env:UserInstallation=\(profileURL.absoluteString)",
            "--convert-to", "pdf",
            "--outdir", workingDirectory.path,
            sourceURL.path
        ]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice

        let completion = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in
            completion.signal()
        }

        try process.run()
        if completion.wait(timeout: .now() + 90) == .timedOut {
            process.terminate()
            _ = completion.wait(timeout: .now() + 5)
            throw WordConversionError.timedOut
        }
        guard process.terminationStatus == 0 else {
            throw WordConversionError.conversionFailed("退出码 \(process.terminationStatus)")
        }

        let expectedOutput = workingDirectory
            .appendingPathComponent(sourceURL.deletingPathExtension().lastPathComponent)
            .appendingPathExtension("pdf")
        let generatedOutput: URL
        if fileManager.fileExists(atPath: expectedOutput.path) {
            generatedOutput = expectedOutput
        } else if let fallback = (try? fileManager.contentsOfDirectory(
            at: workingDirectory,
            includingPropertiesForKeys: nil
        ))?.first(where: { $0.pathExtension.lowercased() == "pdf" }) {
            generatedOutput = fallback
        } else {
            throw WordConversionError.outputMissing
        }

        try? fileManager.removeItem(at: outputURL)
        try fileManager.createDirectory(
            at: outputURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try fileManager.moveItem(at: generatedOutput, to: outputURL)
    }
}
