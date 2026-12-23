import Foundation
import PDFKit

nonisolated struct ImportedDocument: Equatable, Sendable {
    let originalURL: URL
    let pdfURL: URL
    let pageCount: Int
    var converterName: String? = nil
    var conversionWarning: String? = nil

    var defaultPageRange: String {
        pageCount == 1 ? "1" : "1-\(pageCount)"
    }

    var fileName: String { originalURL.lastPathComponent }
}

nonisolated enum DocumentImportError: Error, LocalizedError {
    case unsupported(String)
    case conversionStoreUnavailable
    case convertedPDFUnreadable
    case sourceChangedDuringImport

    var errorDescription: String? {
        switch self {
        case .unsupported(let extensionName):
            return "不支持 .\(extensionName) 文件。支持 PDF、常见图片和 Word 文档。"
        case .conversionStoreUnavailable:
            return "无法创建文档转换缓存。"
        case .convertedPDFUnreadable:
            return "转换后的 PDF 无法读取。"
        case .sourceChangedDuringImport:
            return "文件在添加过程中发生变化，请重新添加。"
        }
    }
}

nonisolated struct DocumentImporter: Sendable {
    private let pdfImporter: PDFDocumentImporter
    private let imageConverter: ImageDocumentConverter
    private let wordConverter: WordDocumentConverter
    private let conversionStore: ConvertedDocumentStore?

    init(
        pdfImporter: PDFDocumentImporter = PDFDocumentImporter(),
        imageConverter: ImageDocumentConverter = ImageDocumentConverter(),
        wordConverter: WordDocumentConverter = WordDocumentConverter(),
        conversionStore: ConvertedDocumentStore? = nil
    ) {
        self.pdfImporter = pdfImporter
        self.imageConverter = imageConverter
        self.wordConverter = wordConverter
        self.conversionStore = conversionStore ?? (try? ConvertedDocumentStore())
    }

    func cleanupOldConversions() {
        conversionStore?.cleanupOldFiles()
    }

    func importDocument(
        at url: URL,
        useOriginalWordEditor: Bool = true
    ) throws -> ImportedDocument {
        switch SupportedDocumentTypes.kind(for: url) {
        case .pdf:
            let imported = try pdfImporter.importDocument(at: url)
            return try convert(url: url) { sourceURL, outputURL in
                try FileManager.default.copyItem(at: sourceURL, to: outputURL)
                try FileManager.default.setAttributes(
                    [.modificationDate: Date()],
                    ofItemAtPath: outputURL.path
                )
                return imported.pageCount
            }
        case .image:
            var conversionWarning: String?
            var imported = try convert(url: url) { sourceURL, outputURL in
                let conversion = try imageConverter.convert(sourceURL: sourceURL, outputURL: outputURL)
                conversionWarning = conversion.warning
                return conversion.pageCount
            }
            imported.conversionWarning = conversionWarning
            return imported
        case .word:
            var converterName: String?
            var conversionWarning: String?
            do {
                var imported = try convert(url: url) { sourceURL, outputURL in
                    let conversion = try wordConverter.convert(
                        sourceURL: sourceURL,
                        outputURL: outputURL,
                        useOriginalEditor: useOriginalWordEditor
                    )
                    converterName = conversion.converterName
                    conversionWarning = conversion.warning
                    guard let document = PDFDocument(url: outputURL), document.pageCount > 0 else {
                        throw DocumentImportError.convertedPDFUnreadable
                    }
                    return document.pageCount
                }
                imported.converterName = converterName
                imported.conversionWarning = conversionWarning
                return imported
            } catch let error as DocumentImportError {
                if useOriginalWordEditor,
                   converterName == "WordCraft",
                   case .convertedPDFUnreadable = error {
                    throw WordConversionError.originalEditorFailed(
                        editor: "WordCraft",
                        reason: error.localizedDescription
                    )
                }
                throw error
            }
        case nil:
            throw DocumentImportError.unsupported(url.pathExtension.lowercased())
        }
    }

    private func convert(
        url: URL,
        conversion: (URL, URL) throws -> Int
    ) throws -> ImportedDocument {
        guard let conversionStore else {
            throw DocumentImportError.conversionStoreUnavailable
        }

        let outputURL = try conversionStore.outputURL(for: url)
        do {
            let pageCount = try conversion(url, outputURL)
            guard pageCount > 0 else {
                throw DocumentImportError.convertedPDFUnreadable
            }
            return ImportedDocument(
                originalURL: url,
                pdfURL: outputURL,
                pageCount: pageCount
            )
        } catch {
            try? FileManager.default.removeItem(at: outputURL)
            throw error
        }
    }
}
