import Foundation

nonisolated protocol PrintPreparing: Sendable {
    func prepare(document: PrintableDocument, grayscale: Bool) throws -> URL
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
        let selection = try PageRangeParser.parse(document.pageRange, pageCount: document.pageCount)
        let outputURL = store.outputURL(for: document.url)
        _ = try preprocessor.preprocess(
            sourceURL: document.url,
            selection: selection,
            grayscale: grayscale,
            outputURL: outputURL
        )
        return outputURL
    }
}
