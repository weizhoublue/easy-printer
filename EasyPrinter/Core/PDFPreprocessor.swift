import CoreGraphics
import Foundation
import PDFKit
import Quartz

struct PDFPreprocessReport: Equatable {
    let sourceURL: URL
    let outputURL: URL
    let sourcePageCount: Int
    let outputPageCount: Int
    let outputByteCount: Int64
    let appliedGrayscale: Bool
    let elapsed: Duration
}

enum PDFPreprocessError: Error, LocalizedError {
    case unreadableDocument
    case pageSelectionRequired
    case missingPage(Int)
    case invalidPageBox(Int)
    case cannotCreateOutput
    case grayscaleFilterUnavailable
    case cannotApplyGrayscaleFilter
    case cannotRasterizeGrayscalePage(Int)
    case annotationDocumentUnreadable

    var errorDescription: String? {
        switch self {
        case .unreadableDocument: return "无法读取待处理的 PDF。"
        case .pageSelectionRequired: return "没有选中任何页面。"
        case .missingPage(let page): return "无法读取 PDF 的第 \(page) 页。"
        case .invalidPageBox(let page): return "PDF 第 \(page) 页的页面尺寸无效。"
        case .cannotCreateOutput: return "无法创建临时 PDF。"
        case .grayscaleFilterUnavailable: return "系统灰度滤镜不可用。"
        case .cannotApplyGrayscaleFilter: return "无法应用系统灰度滤镜。"
        case .cannotRasterizeGrayscalePage(let page): return "无法将 PDF 第 \(page) 页转换为灰度。"
        case .annotationDocumentUnreadable: return "无法读取 PDF 批注，已停止处理以避免丢失批注。"
        }
    }
}

nonisolated struct PDFPreprocessor: Sendable {
    private let annotationDocumentProvider: @Sendable (URL) -> PDFDocument?
    private var fileManager: FileManager { .default }

    init(annotationDocumentProvider: @escaping @Sendable (URL) -> PDFDocument? = { PDFDocument(url: $0) }) {
        self.annotationDocumentProvider = annotationDocumentProvider
    }

    func preprocess(
        sourceURL: URL,
        selection: PageSelection,
        grayscale: Bool,
        outputURL: URL
    ) throws -> PDFPreprocessReport {
        let started = ContinuousClock.now
        guard let source = CGPDFDocument(sourceURL as CFURL) else {
            throw PDFPreprocessError.unreadableDocument
        }
        try PDFContentValidator.validate(source)
        guard !selection.pages.isEmpty else {
            throw PDFPreprocessError.pageSelectionRequired
        }
        guard let annotationDocument = annotationDocumentProvider(sourceURL) else {
            throw PDFPreprocessError.annotationDocumentUnreadable
        }

        try fileManager.createDirectory(
            at: outputURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        if fileManager.fileExists(atPath: outputURL.path) {
            try fileManager.removeItem(at: outputURL)
        }

        guard let context = CGContext(outputURL as CFURL, mediaBox: nil, nil) else {
            throw PDFPreprocessError.cannotCreateOutput
        }
        var succeeded = false
        var isContextClosed = false
        defer {
            if !isContextClosed {
                context.closePDF()
            }
            if !succeeded {
                try? fileManager.removeItem(at: outputURL)
            }
        }

        if grayscale {
            let filterURL = URL(fileURLWithPath: "/System/Library/Filters/Gray Tone.qfilter")
            guard let filter = QuartzFilter(url: filterURL) else {
                throw PDFPreprocessError.grayscaleFilterUnavailable
            }
            guard filter.apply(to: context) else {
                throw PDFPreprocessError.cannotApplyGrayscaleFilter
            }
        }

        for pageNumber in selection.pages {
            guard let page = source.page(at: pageNumber) else {
                throw PDFPreprocessError.missingPage(pageNumber)
            }
            let pageBox = page.getBoxRect(.cropBox)
            guard pageBox.width > 0, pageBox.height > 0 else {
                throw PDFPreprocessError.invalidPageBox(pageNumber)
            }

            let outputBox = displayedBox(for: page, pageBox: pageBox)
            let pdfPage = annotationDocument.page(at: pageNumber - 1)
            // 位图上下文按显示标记绘制，打印时需要与 Print flag 保持一致。
            pdfPage?.annotations.forEach { $0.shouldDisplay = $0.shouldPrint }
            if grayscale,
               let grayscaleImage = try grayscaleImageIfNeeded(
                   for: page,
                   pdfPage: pdfPage,
                   pageNumber: pageNumber,
                   pageBox: pageBox
               ) {
                var mediaBox = outputBox
                context.beginPage(mediaBox: &mediaBox)
                context.draw(grayscaleImage, in: outputBox)
                context.endPage()
            } else {
                var mediaBox = outputBox
                context.beginPage(mediaBox: &mediaBox)
                draw(page, pdfPage: pdfPage, in: context, target: outputBox)
                context.endPage()
            }
        }

        context.closePDF()
        isContextClosed = true
        succeeded = true
        let attributes = try fileManager.attributesOfItem(atPath: outputURL.path)
        let byteCount = (attributes[.size] as? NSNumber)?.int64Value ?? 0

        return PDFPreprocessReport(
            sourceURL: sourceURL,
            outputURL: outputURL,
            sourcePageCount: source.numberOfPages,
            outputPageCount: selection.pages.count,
            outputByteCount: byteCount,
            appliedGrayscale: grayscale,
            elapsed: ContinuousClock.now - started
        )
    }

    private let colorProbeDPI: CGFloat = 72
    private let colorRasterDPI: CGFloat = 300
    private let maxRasterPixels: CGFloat = 40_000_000

    private func grayscaleImageIfNeeded(
        for page: CGPDFPage,
        pdfPage: PDFPage?,
        pageNumber: Int,
        pageBox: CGRect
    ) throws -> CGImage? {
        guard pageContainsSignificantColor(page, pdfPage: pdfPage, pageBox: pageBox) else {
            return nil
        }

        let target = displayedBox(for: page, pageBox: pageBox)
        let preferredScale = colorRasterDPI / 72
        let area = max(target.width * target.height, 1)
        let scale = min(preferredScale, sqrt(maxRasterPixels / area))
        let width = max(1, Int((target.width * scale).rounded()))
        let height = max(1, Int((target.height * scale).rounded()))

        guard let context = bitmapContext(width: width, height: height, grayscale: true) else {
            throw PDFPreprocessError.cannotRasterizeGrayscalePage(pageNumber)
        }
        draw(page, pdfPage: pdfPage, in: context, target: target, scale: scale)

        guard let image = context.makeImage() else {
            throw PDFPreprocessError.cannotRasterizeGrayscalePage(pageNumber)
        }
        return image
    }

    private func pageContainsSignificantColor(_ page: CGPDFPage, pdfPage: PDFPage?, pageBox: CGRect) -> Bool {
        let target = displayedBox(for: page, pageBox: pageBox)
        let scale = colorProbeDPI / 72
        let width = max(1, Int((target.width * scale).rounded()))
        let height = max(1, Int((target.height * scale).rounded()))

        guard let context = bitmapContext(width: width, height: height, grayscale: false),
              let data = context.data else {
            return true
        }
        draw(page, pdfPage: pdfPage, in: context, target: target, scale: scale)

        let bytesPerRow = context.bytesPerRow
        let pixels = data.bindMemory(to: UInt8.self, capacity: bytesPerRow * height)
        for row in 0..<height {
            let rowOffset = row * bytesPerRow
            for column in 0..<width {
                let offset = rowOffset + column * 4
                let red = Int(pixels[offset])
                let green = Int(pixels[offset + 1])
                let blue = Int(pixels[offset + 2])
                let difference = max(red, green, blue) - min(red, green, blue)
                if difference > 12 {
                    return true
                }
            }
        }
        return false
    }

    private func displayedBox(for page: CGPDFPage, pageBox: CGRect) -> CGRect {
        if abs(page.rotationAngle) % 180 == 90 {
            return CGRect(x: 0, y: 0, width: pageBox.height, height: pageBox.width)
        }
        return CGRect(origin: .zero, size: pageBox.size)
    }

    private func bitmapContext(width: Int, height: Int, grayscale: Bool) -> CGContext? {
        let colorSpace = grayscale
            ? CGColorSpaceCreateDeviceGray()
            : CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = grayscale
            ? CGImageAlphaInfo.none.rawValue
            : CGImageAlphaInfo.premultipliedLast.rawValue

        return CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: bitmapInfo
        )
    }

    private func draw(
        _ page: CGPDFPage,
        pdfPage: PDFPage?,
        in context: CGContext,
        target: CGRect,
        scale: CGFloat = 1
    ) {
        context.saveGState()
        context.scaleBy(x: scale, y: scale)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(target)
        if let pdfPage, pdfPage.annotations.contains(where: { $0.shouldPrint }) {
            // drawPDFPage 不包含批注；PDFKit 会绘制批注并自行处理页面旋转。
            pdfPage.draw(with: .cropBox, to: context)
        } else {
            context.concatenate(
                page.getDrawingTransform(
                    .cropBox,
                    rect: target,
                    rotate: 0,
                    preserveAspectRatio: true
                )
            )
            context.drawPDFPage(page)
        }
        context.restoreGState()
    }
}
