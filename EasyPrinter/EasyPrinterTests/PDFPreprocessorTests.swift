import CoreGraphics
import PDFKit
import XCTest
@testable import EasyPrinter

final class PDFPreprocessorTests: XCTestCase {
    private var temporaryDirectory: URL!

    override func setUpWithError() throws {
        temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("EasyPrinterTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let temporaryDirectory {
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }
    }

    func testSelectionCreatesSortedDeduplicatedPDFWithoutChangingSource() throws {
        let sourceURL = try makePDF(pageCount: 5)
        let sourceBytes = try Data(contentsOf: sourceURL)
        let selection = try PageRangeParser.parse("5,1-3,2", pageCount: 5)
        let outputURL = temporaryDirectory.appendingPathComponent("selected.pdf")

        let report = try PDFPreprocessor().preprocess(
            sourceURL: sourceURL,
            selection: selection,
            grayscale: false,
            outputURL: outputURL
        )

        let output = try XCTUnwrap(CGPDFDocument(outputURL as CFURL))
        XCTAssertEqual(report.sourcePageCount, 5)
        XCTAssertEqual(report.outputPageCount, 4)
        XCTAssertEqual(output.numberOfPages, 4)
        XCTAssertFalse(report.appliedGrayscale)
        XCTAssertGreaterThan(report.outputByteCount, 0)
        XCTAssertEqual(try Data(contentsOf: sourceURL), sourceBytes)
    }

    func testGrayscaleConversionProducesGrayPixels() throws {
        let sourceURL = try makePDF(pageCount: 1, color: CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        let selection = try PageRangeParser.parse("", pageCount: 1)
        let outputURL = temporaryDirectory.appendingPathComponent("gray.pdf")

        let report = try PDFPreprocessor().preprocess(
            sourceURL: sourceURL,
            selection: selection,
            grayscale: true,
            outputURL: outputURL
        )

        XCTAssertTrue(report.appliedGrayscale)
        let output = try XCTUnwrap(CGPDFDocument(outputURL as CFURL))
        let rgb = try centerPixel(in: output)
        XCTAssertLessThanOrEqual(abs(rgb.red - rgb.green), 2, "Unexpected RGB: \(rgb)")
        XCTAssertLessThanOrEqual(abs(rgb.green - rgb.blue), 2, "Unexpected RGB: \(rgb)")
        XCTAssertLessThanOrEqual(abs(rgb.red - rgb.blue), 2, "Unexpected RGB: \(rgb)")
    }

    func testGrayscaleRasterPagePreservesPageGeometry() throws {
        let sourceURL = try makePDFWithColorImage()
        let selection = try PageRangeParser.parse("1", pageCount: 2)
        let outputURL = temporaryDirectory.appendingPathComponent("gray-geometry.pdf")

        _ = try PDFPreprocessor().preprocess(
            sourceURL: sourceURL,
            selection: selection,
            grayscale: true,
            outputURL: outputURL
        )

        let output = try XCTUnwrap(CGPDFDocument(outputURL as CFURL))
        let bounds = try inkBounds(in: output, pageNumber: 1)
        XCTAssertLessThan(bounds.minX, 60, "Rasterized page was scaled down: \(bounds)")
        XCTAssertGreaterThan(bounds.maxX, 140, "Rasterized page was scaled down: \(bounds)")
        XCTAssertLessThan(bounds.minY, 120, "Rasterized page was scaled down: \(bounds)")
        XCTAssertGreaterThan(bounds.maxY, 180, "Rasterized page was scaled down: \(bounds)")
    }

    func testRotated180VectorPageKeepsContentOrientation() throws {
        let sourceURL = try makeMarkerPDF(rotation: 180)
        let selection = try PageRangeParser.parse("", pageCount: 1)
        let outputURL = temporaryDirectory.appendingPathComponent("rotated-180-content.pdf")

        _ = try PDFPreprocessor().preprocess(
            sourceURL: sourceURL,
            selection: selection,
            grayscale: false,
            outputURL: outputURL
        )

        let output = try XCTUnwrap(CGPDFDocument(outputURL as CFURL))
        let bounds = try inkBounds(in: output, pageNumber: 1)
        XCTAssertGreaterThan(bounds.midX, 100, "180-degree page lost its rotation: \(bounds)")
        XCTAssertGreaterThan(bounds.midY, 120, "180-degree page lost its rotation: \(bounds)")
    }

    func testRotatedVectorPageKeepsItsOrientationBox() throws {
        let sourceURL = try makeRotatedPDF(rotation: 90)
        let selection = try PageRangeParser.parse("", pageCount: 1)
        let outputURL = temporaryDirectory.appendingPathComponent("rotated-vector.pdf")

        _ = try PDFPreprocessor().preprocess(
            sourceURL: sourceURL,
            selection: selection,
            grayscale: false,
            outputURL: outputURL
        )

        let output = try XCTUnwrap(CGPDFDocument(outputURL as CFURL))
        let page = try XCTUnwrap(output.page(at: 1))
        let box = page.getBoxRect(.mediaBox)
        XCTAssertEqual(box.width, 300, accuracy: 0.5)
        XCTAssertEqual(box.height, 200, accuracy: 0.5)
    }

    func testGrayscaleConversionCoversEmbeddedColorImagesOnEveryPage() throws {
        let sourceURL = try makePDFWithColorImage()
        let selection = try PageRangeParser.parse("", pageCount: 2)
        let outputURL = temporaryDirectory.appendingPathComponent("gray-images.pdf")

        _ = try PDFPreprocessor().preprocess(
            sourceURL: sourceURL,
            selection: selection,
            grayscale: true,
            outputURL: outputURL
        )

        let output = try XCTUnwrap(CGPDFDocument(outputURL as CFURL))
        for pageNumber in 1...2 {
            let rgb = try centerPixel(in: output, pageNumber: pageNumber)
            XCTAssertLessThanOrEqual(abs(rgb.red - rgb.green), 2, "Page \(pageNumber) RGB: \(rgb)")
            XCTAssertLessThanOrEqual(abs(rgb.green - rgb.blue), 2, "Page \(pageNumber) RGB: \(rgb)")
            XCTAssertLessThanOrEqual(abs(rgb.red - rgb.blue), 2, "Page \(pageNumber) RGB: \(rgb)")
        }
    }

    func testImporterReadsPageCountAndDefaultRange() throws {
        let sourceURL = try makePDF(pageCount: 4)
        let document = try PDFDocumentImporter().importDocument(at: sourceURL)
        XCTAssertEqual(document.pageCount, 4)
        XCTAssertEqual(document.defaultPageRange, "1-4")
        XCTAssertTrue(document.url.lastPathComponent.hasSuffix(".pdf"))
    }

    func testImporterAcceptsOwnerPasswordOnlyPDFWhenPrintingIsAllowed() throws {
        let sourceURL = try makePasswordPDF(
            userPassword: nil,
            ownerPassword: "owner",
            allowsPrinting: true
        )

        let document = try PDFDocumentImporter().importDocument(at: sourceURL)

        XCTAssertEqual(document.pageCount, 1)
    }

    func testImporterRejectsUserPasswordLockedPDF() throws {
        let sourceURL = try makePasswordPDF(
            userPassword: "user",
            ownerPassword: "owner",
            allowsPrinting: true
        )

        XCTAssertThrowsError(try PDFDocumentImporter().importDocument(at: sourceURL)) { error in
            XCTAssertEqual(error as? PDFImportError, .encrypted)
        }
    }

    func testImporterRejectsOwnerPasswordPDFWhenPrintingIsDenied() throws {
        let sourceURL = try makePasswordPDF(
            userPassword: nil,
            ownerPassword: "owner",
            allowsPrinting: false
        )

        XCTAssertThrowsError(try PDFDocumentImporter().importDocument(at: sourceURL)) { error in
            XCTAssertEqual(error as? PDFImportError, .printingNotAllowed)
        }
    }

    private func makePDF(pageCount: Int, color: CGColor = CGColor(red: 1, green: 0, blue: 0, alpha: 1)) throws -> URL {
        let url = temporaryDirectory.appendingPathComponent("source-\(UUID().uuidString).pdf")
        var pageBox = CGRect(x: 0, y: 0, width: 200, height: 300)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &pageBox, nil))

        for _ in 0..<pageCount {
            context.beginPage(mediaBox: &pageBox)
            context.setFillColor(color)
            context.fill(pageBox)
            context.endPage()
        }
        context.closePDF()
        return url
    }

    private func makePDFWithColorImage() throws -> URL {
        let image = try makeColorImage()
        let url = temporaryDirectory.appendingPathComponent("source-image-\(UUID().uuidString).pdf")
        var pageBox = CGRect(x: 0, y: 0, width: 200, height: 300)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &pageBox, nil))

        context.beginPage(mediaBox: &pageBox)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(pageBox)
        context.draw(image, in: CGRect(x: 40, y: 100, width: 120, height: 100))
        context.endPage()

        context.beginPage(mediaBox: &pageBox)
        context.setFillColor(CGColor(red: 0, green: 0.8, blue: 0.3, alpha: 1))
        context.fill(pageBox)
        context.endPage()
        context.closePDF()
        return url
    }

    private func makePasswordPDF(
        userPassword: String?,
        ownerPassword: String?,
        allowsPrinting: Bool
    ) throws -> URL {
        let url = temporaryDirectory.appendingPathComponent("password-\(UUID().uuidString).pdf")
        var pageBox = CGRect(x: 0, y: 0, width: 200, height: 300)
        var info: [CFString: Any] = [kCGPDFContextAllowsPrinting: allowsPrinting]
        if let userPassword {
            info[kCGPDFContextUserPassword] = userPassword
        }
        if let ownerPassword {
            info[kCGPDFContextOwnerPassword] = ownerPassword
        }
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &pageBox, info as CFDictionary))
        context.beginPage(mediaBox: &pageBox)
        context.endPage()
        context.closePDF()
        return url
    }

    private func makeMarkerPDF(rotation: Int) throws -> URL {
        let sourceURL = temporaryDirectory.appendingPathComponent("marker-\(UUID().uuidString).pdf")
        var pageBox = CGRect(x: 0, y: 0, width: 200, height: 300)
        let context = try XCTUnwrap(CGContext(sourceURL as CFURL, mediaBox: &pageBox, nil))
        context.beginPage(mediaBox: &pageBox)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(pageBox)
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 20, y: 220, width: 40, height: 40))
        context.endPage()
        context.closePDF()

        let document = try XCTUnwrap(PDFDocument(url: sourceURL))
        document.page(at: 0)?.rotation = rotation
        let outputURL = temporaryDirectory.appendingPathComponent("marker-rotated-\(rotation).pdf")
        XCTAssertTrue(document.write(to: outputURL))
        return outputURL
    }

    private func makeRotatedPDF(rotation: Int) throws -> URL {
        let sourceURL = try makePDF(pageCount: 1)
        let document = try XCTUnwrap(PDFDocument(url: sourceURL))
        document.page(at: 0)?.rotation = rotation
        let outputURL = temporaryDirectory.appendingPathComponent("rotated-\(rotation).pdf")
        XCTAssertTrue(document.write(to: outputURL))
        return outputURL
    }

    private func inkBounds(
        in document: CGPDFDocument,
        pageNumber: Int,
        width: Int = 200,
        height: Int = 300
    ) throws -> CGRect {
        let page = try XCTUnwrap(document.page(at: pageNumber))
        let pageBox = page.getBoxRect(.cropBox)
        let bytesPerRow = width * 4
        let pixels = UnsafeMutablePointer<UInt8>.allocate(capacity: bytesPerRow * height)
        defer { pixels.deallocate() }
        let context = try XCTUnwrap(CGContext(
            data: pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: CGFloat(width) / pageBox.width, y: CGFloat(height) / pageBox.height)
        context.drawPDFPage(page)

        var minX = width
        var minY = height
        var maxX = -1
        var maxY = -1
        for row in 0..<height {
            for column in 0..<width {
                let offset = row * bytesPerRow + column * 4
                if pixels[offset] < 250 || pixels[offset + 1] < 250 || pixels[offset + 2] < 250 {
                    minX = min(minX, column)
                    minY = min(minY, row)
                    maxX = max(maxX, column)
                    maxY = max(maxY, row)
                }
            }
        }
        guard maxX >= minX, maxY >= minY else { return .null }
        return CGRect(
            x: minX,
            y: minY,
            width: maxX - minX + 1,
            height: maxY - minY + 1
        )
    }

    private func makeColorImage() throws -> CGImage {
        let width = 20
        let height = 20
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: 0.9, green: 0.1, blue: 0.2, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }

    private func centerPixel(
        in document: CGPDFDocument,
        pageNumber: Int = 1
    ) throws -> (red: Int, green: Int, blue: Int) {
        let page = try XCTUnwrap(document.page(at: pageNumber))
        let width = 16
        let height = 16
        let bytesPerRow = width * 4
        let pixels = UnsafeMutablePointer<UInt8>.allocate(capacity: width * height * 4)
        defer { pixels.deallocate() }

        let context = try XCTUnwrap(CGContext(
            data: pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))

        let pageBox = page.getBoxRect(.cropBox)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: CGFloat(width) / pageBox.width, y: CGFloat(height) / pageBox.height)
        context.drawPDFPage(page)

        let offset = ((height / 2) * bytesPerRow) + ((width / 2) * 4)
        return (Int(pixels[offset]), Int(pixels[offset + 1]), Int(pixels[offset + 2]))
    }
}
