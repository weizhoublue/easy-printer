import Foundation

nonisolated protocol PrintPreparing: Sendable {
    func prepare(document: PrintableDocument, grayscale: Bool) throws -> URL
}

nonisolated enum PrintPreparationError: Error, LocalizedError {
    case sourceFileMissing(String)
    case convertedFileMissing(String)

    var errorDescription: String? {
        switch self {
        case .sourceFileMissing(let name):
            return "原文件“\(name)”已不存在。"
        case .convertedFileMissing(let name):
            return "“\(name)”的转换文件已不存在，请重新添加原文件。"
        }
    }
}

nonisolated final class PDFPrintPreparer: PrintPreparing {
    private let store: TemporaryPrintStore
    private let preprocessor: PDFPreprocessor

    init(store: TemporaryPrintStore? = nil, preprocessor: PDFPreprocessor = PDFPreprocessor()) throws {
        if let store {
            self.store = store
        } else {
            self.store = try TemporaryPrintStore()
        }
        self.preprocessor = preprocessor
    }

    func prepare(document: PrintableDocument, grayscale: Bool) throws -> URL {
        let sourceURL = document.printablePDFURL
        guard FileManager.default.fileExists(atPath: sourceURL.path) else {
            if document.convertedPDFURL != nil {
                throw PrintPreparationError.convertedFileMissing(document.fileName)
            }
            throw PrintPreparationError.sourceFileMissing(document.fileName)
        }

        let selection = try PageRangeParser.parse(document.pageRange, pageCount: document.pageCount)
        let outputURL = store.outputURL(for: document.url)
        _ = try preprocessor.preprocess(
            sourceURL: sourceURL,
            selection: selection,
            grayscale: grayscale,
            outputURL: outputURL
        )
        return outputURL
    }
}
