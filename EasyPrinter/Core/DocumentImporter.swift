import Foundation
import PDFKit

nonisolated struct ImportedDocument: Equatable, Sendable {
    let originalURL: URL
    let pdfURL: URL
    let pageCount: Int

    var defaultPageRange: String {
        pageCount == 1 ? "1" : "1-\(pageCount)"
    }

    var fileName: String { originalURL.lastPathComponent }
}

nonisolated enum DocumentImportError: Error, LocalizedError {
    case unsupported(String)
    case conversionStoreUnavailable
    case convertedPDFUnreadable

    var errorDescription: String? {
        switch self {
        case .unsupported(let extensionName):
            return "不支持 .\(extensionName) 文件。支持 PDF、常见图片和 Word 文档。"
        case .conversionStoreUnavailable:
            return "无法创建文档转换缓存。"
        case .convertedPDFUnreadable:
            return "转换后的 PDF 无法读取。"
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

    func importDocument(at url: URL) throws -> ImportedDocument {
        switch SupportedDocumentTypes.kind(for: url) {
        case .pdf:
            let imported = try pdfImporter.importDocument(at: url)
            return ImportedDocument(
                originalURL: url,
                pdfURL: url,
                pageCount: imported.pageCount
            )
        case .image:
            return try convert(url: url) { sourceURL, outputURL in
                try imageConverter.convert(sourceURL: sourceURL, outputURL: outputURL)
            }
        case .word:
            return try convert(url: url) { sourceURL, outputURL in
                try wordConverter.convert(sourceURL: sourceURL, outputURL: outputURL)
                guard let document = PDFDocument(url: outputURL), document.pageCount > 0 else {
                    throw DocumentImportError.convertedPDFUnreadable
                }
                return document.pageCount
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
