import Foundation

nonisolated enum WordConversionError: Error, LocalizedError, Equatable {
    case converterUnavailable
    case conversionFailed(String)
    case originalEditorFailed(editor: String, reason: String)
    case timedOut
    case outputMissing
    case invalidInput(String)

    var errorDescription: String? {
        switch self {
        case .converterUnavailable:
            return "未找到 LibreOffice，无法转换该 Word 文档。请先在应用中安装。"
        case .conversionFailed(let detail):
            return "Word 转换为 PDF 失败。\(detail)"
        case .originalEditorFailed(let editor, let reason):
            return "\(editor) 转换失败：\(reason)。该文件尚未生成可打印 PDF；可改用 LibreOffice 重试，排版可能不同。"
        case .timedOut:
            return "Word 转换为 PDF 超时。"
        case .outputMissing:
            return "Word 转换没有生成 PDF。"
        case .invalidInput(let reason):
            return "Word 文件无效：\(reason)。"
        }
    }

    var canRetryWithLibreOffice: Bool {
        if case .originalEditorFailed = self { return true }
        return false
    }
}

nonisolated struct WordConversionResult: Equatable, Sendable {
    let converterName: String
    let warning: String?
}

nonisolated struct WordDocumentConverter: Sendable {
    static var isAvailable: Bool {
        defaultLibreOfficeExecutableURL != nil
    }

    static var detectedPath: String? {
        defaultLibreOfficeExecutableURL?.path
    }

    static var isWordCraftAvailable: Bool {
        defaultWordCraftExecutableURL != nil
    }

    static var detectedWordCraftPath: String? {
        defaultWordCraftExecutableURL?.path
    }

    private static var defaultLibreOfficeExecutableURL: URL? {
        let candidates = [
            "/Applications/LibreOffice.app/Contents/MacOS/soffice",
            "/opt/homebrew/bin/soffice",
            "/usr/local/bin/soffice"
        ]
        return candidates
            .map { URL(fileURLWithPath: $0) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    private static var defaultWordCraftExecutableURL: URL? {
        let url = URL(
            fileURLWithPath: "/Applications/WordCraft.app/Contents/MacOS/wordcraft-cli"
        )
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    private let libreOfficeExecutableURL: URL?
    private let wordCraftExecutableURL: URL?

    init(
        libreOfficeExecutableURL: URL? = nil,
        wordCraftExecutableURL: URL? = nil
    ) {
        self.libreOfficeExecutableURL = libreOfficeExecutableURL ?? Self.defaultLibreOfficeExecutableURL
        self.wordCraftExecutableURL = wordCraftExecutableURL ?? Self.defaultWordCraftExecutableURL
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

    func convert(
        sourceURL: URL,
        outputURL: URL,
        useOriginalEditor: Bool = true
    ) throws -> WordConversionResult {
        try Self.validate(sourceURL: sourceURL)

        let fileManager = FileManager.default
        let workingDirectory = fileManager.temporaryDirectory
            .appendingPathComponent("EasyPrinterWord-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: workingDirectory, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: workingDirectory) }
        let safeSourceURL = workingDirectory.appendingPathComponent(sourceURL.lastPathComponent)
        try fileManager.copyItem(at: sourceURL, to: safeSourceURL)

        let originalEditor = useOriginalEditor ? Self.detectOriginalEditor(at: safeSourceURL) : nil
        if originalEditor == .wordCraft {
            guard let wordCraftExecutableURL,
                  fileManager.isExecutableFile(atPath: wordCraftExecutableURL.path) else {
                throw WordConversionError.originalEditorFailed(
                    editor: "WordCraft",
                    reason: "未找到 WordCraft CLI"
                )
            }
            do {
                try Self.convertWithWordCraft(
                    executableURL: wordCraftExecutableURL,
                    sourceURL: safeSourceURL,
                    outputURL: outputURL
                )
                return WordConversionResult(converterName: "WordCraft", warning: nil)
            } catch {
                throw WordConversionError.originalEditorFailed(
                    editor: "WordCraft",
                    reason: error.localizedDescription
                )
            }
        }

        guard let executableURL = libreOfficeExecutableURL,
              fileManager.isExecutableFile(atPath: executableURL.path) else {
            throw WordConversionError.converterUnavailable
        }
        let conversionSourceURL = try DOCXStyleRepairer().repair(
            sourceURL: safeSourceURL,
            workingDirectory: workingDirectory
        )

        try Self.convertWithLibreOffice(
            executableURL: executableURL,
            sourceURL: conversionSourceURL,
            outputURL: outputURL,
            workingDirectory: workingDirectory
        )
        return WordConversionResult(
            converterName: "LibreOffice",
            warning: "当前使用 LibreOffice 转换，字体和分页可能与原编辑器不同，请核对页数。"
        )
    }

    private enum OriginalEditor {
        case wordCraft
    }

    private static func detectOriginalEditor(at sourceURL: URL) -> OriginalEditor? {
        guard sourceURL.pathExtension.lowercased() == "docx" else { return nil }
        guard let result = try? runProcess(
            executableURL: URL(fileURLWithPath: "/usr/bin/unzip"),
            arguments: ["-p", sourceURL.path, "docProps/app.xml", "docProps/core.xml"],
            currentDirectoryURL: nil
        ) else { return nil }
        let hasApplication = result.output.contains("<Application>WordCraft</Application>")
        let hasLastEditor = result.output.contains(">WordCraft User<")
        return hasApplication || hasLastEditor ? .wordCraft : nil
    }

    private static func convertWithWordCraft(
        executableURL: URL,
        sourceURL: URL,
        outputURL: URL
    ) throws {
        let fileManager = FileManager.default
        try? fileManager.removeItem(at: outputURL)
        try fileManager.createDirectory(
            at: outputURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let result = try runProcess(
            executableURL: executableURL,
            arguments: ["convert", sourceURL.path, outputURL.path, "--strict"],
            currentDirectoryURL: nil
        )
        guard result.status == 0 else {
            let detail = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
            throw WordConversionError.conversionFailed(
                detail.isEmpty ? "WordCraft 退出码 \(result.status)" : detail
            )
        }
        guard fileManager.fileExists(atPath: outputURL.path) else {
            throw WordConversionError.outputMissing
        }
    }

    private static func convertWithLibreOffice(
        executableURL: URL,
        sourceURL: URL,
        outputURL: URL,
        workingDirectory: URL
    ) throws {
        let profileURL = workingDirectory.appendingPathComponent("profile", isDirectory: true)
        let result = try runProcess(
            executableURL: executableURL,
            arguments: [
                "--norestore",
                "--invisible",
                "-env:UserInstallation=\(profileURL.absoluteString)",
                "--convert-to", "pdf",
                "--outdir", workingDirectory.path,
                sourceURL.path
            ],
            currentDirectoryURL: nil
        )
        guard result.status == 0 else {
            throw WordConversionError.conversionFailed("LibreOffice 退出码 \(result.status)")
        }

        let expectedOutput = workingDirectory
            .appendingPathComponent(sourceURL.deletingPathExtension().lastPathComponent)
            .appendingPathExtension("pdf")
        let generatedOutput: URL
        if FileManager.default.fileExists(atPath: expectedOutput.path) {
            generatedOutput = expectedOutput
        } else if let fallback = (try? FileManager.default.contentsOfDirectory(
            at: workingDirectory,
            includingPropertiesForKeys: nil
        ))?.first(where: { $0.pathExtension.lowercased() == "pdf" }) {
            generatedOutput = fallback
        } else {
            throw WordConversionError.outputMissing
        }

        try? FileManager.default.removeItem(at: outputURL)
        try FileManager.default.createDirectory(
            at: outputURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try FileManager.default.moveItem(at: generatedOutput, to: outputURL)
    }

    private static func runProcess(
        executableURL: URL,
        arguments: [String],
        currentDirectoryURL: URL?
    ) throws -> (status: Int32, output: String) {
        let process = Process()
        let output = Pipe()
        process.executableURL = executableURL
        process.arguments = arguments
        process.currentDirectoryURL = currentDirectoryURL
        process.standardOutput = output
        process.standardError = output

        let completion = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in completion.signal() }
        try process.run()

        let outputCompletion = DispatchSemaphore(value: 0)
        var data = Data()
        DispatchQueue.global().async {
            data = output.fileHandleForReading.readDataToEndOfFile()
            outputCompletion.signal()
        }
        if completion.wait(timeout: .now() + 90) == .timedOut {
            process.terminate()
            _ = completion.wait(timeout: .now() + 5)
            throw WordConversionError.timedOut
        }
        _ = outputCompletion.wait(timeout: .now() + 5)
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}
