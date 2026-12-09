import Foundation
import UniformTypeIdentifiers

nonisolated enum SupportedDocumentKind: Sendable {
    case pdf
    case image
    case word
}

nonisolated enum SupportedDocumentTypes {
    static let pdfExtensions: Set<String> = ["pdf"]
    static let imageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "heic", "heif", "tif", "tiff", "bmp", "gif", "webp"
    ]
    static let wordExtensions: Set<String> = ["doc", "docx"]

    static var allExtensions: Set<String> {
        pdfExtensions.union(imageExtensions).union(wordExtensions)
    }

    static var contentTypes: [UTType] {
        var types: [UTType] = [.pdf]
        for extensionName in allExtensions.sorted() {
            if let type = UTType(filenameExtension: extensionName),
               !types.contains(type) {
                types.append(type)
            }
        }
        return types
    }

    static func kind(for url: URL) -> SupportedDocumentKind? {
        let extensionName = url.pathExtension.lowercased()
        if pdfExtensions.contains(extensionName) { return .pdf }
        if imageExtensions.contains(extensionName) { return .image }
        if wordExtensions.contains(extensionName) { return .word }
        return nil
    }
}
