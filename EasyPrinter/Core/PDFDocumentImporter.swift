import Foundation
import PDFKit

struct ImportedPDF: Equatable {
    let url: URL
    let pageCount: Int
    let defaultPageRange: String

    var fileName: String { url.lastPathComponent }
}

enum PDFImportError: Error, LocalizedError, Equatable {
    case notPDF
    case unreadable
    case encrypted
    case noPages
    case printingNotAllowed

    var errorDescription: String? {
        switch self {
        case .notPDF: return "首版仅支持 PDF 文件。"
        case .unreadable: return "无法读取或解析该 PDF。"
        case .encrypted: return "该 PDF 被密码锁定，请先解除密码保护。"
        case .noPages: return "该 PDF 没有页面。"
        case .printingNotAllowed: return "该 PDF 的权限设置不允许打印。"
        }
    }
}

nonisolated struct PDFDocumentImporter: Sendable {
    func importDocument(at url: URL) throws -> ImportedPDF {
        guard url.pathExtension.lowercased() == "pdf" else {
            throw PDFImportError.notPDF
        }
        guard let document = PDFDocument(url: url) else {
            throw PDFImportError.unreadable
        }
        guard !document.isLocked else {
            throw PDFImportError.encrypted
        }
        guard document.pageCount > 0 else {
            throw PDFImportError.noPages
        }
        guard document.allowsPrinting else {
            throw PDFImportError.printingNotAllowed
        }

        return ImportedPDF(
            url: url,
            pageCount: document.pageCount,
            defaultPageRange: document.pageCount == 1 ? "1" : "1-\(document.pageCount)"
        )
    }
}
