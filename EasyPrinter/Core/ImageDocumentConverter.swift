import CoreGraphics
import Foundation
import ImageIO

nonisolated enum ImageConversionError: Error, LocalizedError {
    case unreadableImage
    case noPages
    case cannotCreatePDF
    case cannotRenderPage(Int)

    var errorDescription: String? {
        switch self {
        case .unreadableImage: return "无法读取图片文件。"
        case .noPages: return "图片文件中没有可打印的页面。"
        case .cannotCreatePDF: return "无法为图片创建临时 PDF。"
        case .cannotRenderPage(let page): return "无法渲染图片的第 \(page) 页。"
        }
    }
}

nonisolated struct ImageConversionResult: Equatable, Sendable {
    let pageCount: Int
    let warning: String?
}

nonisolated struct ImageDocumentConverter: Sendable {
    private static let maxImagePixelSize = 2400

    func convert(sourceURL: URL, outputURL: URL) throws -> ImageConversionResult {
        guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil) else {
            throw ImageConversionError.unreadableImage
        }

        let sourceFrameCount = CGImageSourceGetCount(source)
        guard sourceFrameCount > 0 else {
            throw ImageConversionError.noPages
        }

        let extensionName = sourceURL.pathExtension.lowercased()
        let pageCount = (extensionName == "tif" || extensionName == "tiff")
            ? sourceFrameCount
            : 1

        let fileManager = FileManager.default
        try? fileManager.removeItem(at: outputURL)
        guard let context = CGContext(outputURL as CFURL, mediaBox: nil, nil) else {
            throw ImageConversionError.cannotCreatePDF
        }

        var closed = false
        var succeeded = false
        defer {
            if !closed {
                context.closePDF()
            }
            if !succeeded {
                try? fileManager.removeItem(at: outputURL)
            }
        }

        var didDownsample = false
        for index in 0..<pageCount {
            guard let convertedPage = orientedImage(from: source, at: index) else {
                throw ImageConversionError.cannotRenderPage(index + 1)
            }
            let pageImage = convertedPage.image
            didDownsample = didDownsample || convertedPage.wasDownsampled

            let width = CGFloat(max(1, pageImage.width))
            let height = CGFloat(max(1, pageImage.height))
            var pageBox = CGRect(x: 0, y: 0, width: width, height: height)
            context.beginPage(mediaBox: &pageBox)
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(pageBox)
            context.draw(pageImage, in: pageBox)
            context.endPage()
        }

        context.closePDF()
        closed = true
        succeeded = true
        return ImageConversionResult(
            pageCount: pageCount,
            warning: didDownsample
                ? "图片原始尺寸超过 \(Self.maxImagePixelSize) 像素，已降采样，细小文字或线条可能不够清晰。"
                : nil
        )
    }

    private func orientedImage(
        from source: CGImageSource,
        at index: Int
    ) -> (image: CGImage, wasDownsampled: Bool)? {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        let width = (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let height = (properties?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        let maxPixelSize = min(max(width, height), Self.maxImagePixelSize)
        guard maxPixelSize > 0 else { return nil }

        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary) else {
            return nil
        }
        return (image, max(width, height) > Self.maxImagePixelSize)
    }
}
