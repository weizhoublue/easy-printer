import CoreGraphics
import CoreText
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

    func testFreeTextAnnotationIsRenderedIntoOutput() throws {
        let sourceURL = try makeAnnotatedPDF()
        let selection = try PageRangeParser.parse("", pageCount: 1)
        let outputURL = temporaryDirectory.appendingPathComponent("annotated.pdf")

        _ = try PDFPreprocessor().preprocess(
            sourceURL: sourceURL,
            selection: selection,
            grayscale: false,
            outputURL: outputURL
        )

        let output = try XCTUnwrap(CGPDFDocument(outputURL as CFURL))
        let bounds = try inkBounds(in: output, pageNumber: 1)
        XCTAssertFalse(bounds.isNull, "Text added as a PDF annotation was dropped")
        XCTAssertLessThan(bounds.minY, 100, "Annotation was drawn at an unexpected position: \(bounds)")
    }

    func testFreeTextAnnotationFollowsRotatedPage() throws {
        let sourceURL = try makeAnnotatedPDF(rotation: 90)
        let selection = try PageRangeParser.parse("", pageCount: 1)
        let outputURL = temporaryDirectory.appendingPathComponent("annotated-rotated.pdf")

        _ = try PDFPreprocessor().preprocess(
            sourceURL: sourceURL,
            selection: selection,
            grayscale: false,
            outputURL: outputURL
        )

        let output = try XCTUnwrap(CGPDFDocument(outputURL as CFURL))
        let bounds = try inkBounds(in: output, pageNumber: 1)
        XCTAssertFalse(bounds.isNull, "Annotation on a rotated page was dropped")
        XCTAssertGreaterThan(bounds.maxX, 150, "Annotation did not follow page rotation: \(bounds)")
    }

    func testGrayscaleRasterizationRespectsAnnotationPrintFlags() throws {
        let sourceURL = try makeAnnotatedPDF(mixedPrintFlags: true)
        let selection = try PageRangeParser.parse("", pageCount: 1)
        let outputURL = temporaryDirectory.appendingPathComponent("annotation-print-flags.pdf")

        _ = try PDFPreprocessor().preprocess(
            sourceURL: sourceURL,
            selection: selection,
            grayscale: true,
            outputURL: outputURL
        )

        let output = try XCTUnwrap(CGPDFDocument(outputURL as CFURL))
        let text = try inkBounds(
            in: output,
            pageNumber: 1,
            region: CGRect(x: 10, y: 20, width: 180, height: 90)
        )
        XCTAssertFalse(text.isNull, "Printable text was dropped during grayscale rasterization")

        let screenOnly = try inkBounds(
            in: output,
            pageNumber: 1,
            region: CGRect(x: 10, y: 130, width: 80, height: 80)
        )
        XCTAssertTrue(screenOnly.isNull, "Screen-only annotation was included in print output: \(screenOnly)")

        let printOnly = try inkBounds(
            in: output,
            pageNumber: 1,
            region: CGRect(x: 110, y: 130, width: 80, height: 80)
        )
        XCTAssertFalse(printOnly.isNull, "Print-only annotation was dropped during grayscale rasterization")
    }

    func testComplexPDFKeepsTextImageTransparencyAndAnnotationTogether() throws {
        let sourceURL = try makeComplexPDF()
        let sourceBytes = try Data(contentsOf: sourceURL)
        let sourceDocument = try XCTUnwrap(CGPDFDocument(sourceURL as CFURL))
        XCTAssertFalse(try inkBounds(
            in: sourceDocument,
            pageNumber: 1,
            region: CGRect(x: 15, y: 180, width: 60, height: 60)
        ).isNull, "The source fixture must contain its embedded image")
        let selection = try PageRangeParser.parse("1", pageCount: 1)

        for grayscale in [false, true] {
            let outputURL = temporaryDirectory.appendingPathComponent("complex-\(grayscale).pdf")
            _ = try PDFPreprocessor().preprocess(
                sourceURL: sourceURL,
                selection: selection,
                grayscale: grayscale,
                outputURL: outputURL
            )

            let document = try XCTUnwrap(PDFDocument(url: outputURL))
            XCTAssertEqual(document.pageCount, 1)
            if !grayscale {
                XCTAssertTrue(document.string?.contains("Complex font 123") == true)
            }
            let output = try XCTUnwrap(CGPDFDocument(outputURL as CFURL))
            XCTAssertFalse(try inkBounds(
                in: output,
                pageNumber: 1,
                region: CGRect(x: 10, y: 0, width: 180, height: 55)
            ).isNull, "Base PDF text was not drawn")
            XCTAssertFalse(try inkBounds(
                in: output,
                pageNumber: 1,
                region: CGRect(x: 15, y: 180, width: 60, height: 60)
            ).isNull, "Embedded image was dropped")
            XCTAssertFalse(try inkBounds(
                in: output,
                pageNumber: 1,
                region: CGRect(x: 10, y: 240, width: 180, height: 55)
            ).isNull, "Printable annotation was dropped")

            let transparentPixel = try centerPixel(in: output)
            if grayscale {
                XCTAssertLessThanOrEqual(abs(transparentPixel.red - transparentPixel.green), 2)
                XCTAssertLessThanOrEqual(abs(transparentPixel.green - transparentPixel.blue), 2)
            } else {
                XCTAssertGreaterThan(transparentPixel.red, 220)
                XCTAssertGreaterThan(transparentPixel.green, 90)
                XCTAssertLessThan(transparentPixel.green, 190)
                XCTAssertGreaterThan(transparentPixel.blue, 90)
                XCTAssertLessThan(transparentPixel.blue, 190)
            }
        }
        XCTAssertEqual(try Data(contentsOf: sourceURL), sourceBytes)
    }

    func testImporterReadsPageCountAndDefaultRange() throws {
        let sourceURL = try makePDF(pageCount: 4)
        let document = try PDFDocumentImporter().importDocument(at: sourceURL)
        XCTAssertEqual(document.pageCount, 4)
        XCTAssertEqual(document.defaultPageRange, "1-4")
        XCTAssertTrue(document.url.lastPathComponent.hasSuffix(".pdf"))
    }

    func testDynamicXFAPDFIsRejectedInsteadOfPrintingPlaceholder() throws {
        let sourceURL = try makeRawPDF(
            catalogEntries: "/AcroForm << /XFA [ ] >> /NeedsRendering true"
        )

        XCTAssertThrowsError(try PDFDocumentImporter().importDocument(at: sourceURL)) { error in
            XCTAssertTrue(error.localizedDescription.contains("XFA"))
        }
        let selection = try PageRangeParser.parse("1", pageCount: 1)
        XCTAssertThrowsError(try PDFPreprocessor().preprocess(
            sourceURL: sourceURL,
            selection: selection,
            grayscale: false,
            outputURL: temporaryDirectory.appendingPathComponent("xfa-output.pdf")
        )) { error in
            XCTAssertTrue(error.localizedDescription.contains("XFA"))
        }
    }

    func testIndirectDynamicXFAPDFIsRejected() throws {
        let sourceURL = try makeRawPDF(
            catalogEntries: "/AcroForm 5 0 R /NeedsRendering true",
            additionalObjects: ["<< /XFA [ ] >>"]
        )

        XCTAssertThrowsError(try PDFDocumentImporter().importDocument(at: sourceURL)) { error in
            XCTAssertTrue(error.localizedDescription.contains("XFA"))
        }
    }

    func testUnreadableAnnotationDocumentBlocksPreprocessing() throws {
        let sourceURL = try makePDF(pageCount: 1)
        let selection = try PageRangeParser.parse("1", pageCount: 1)
        let outputURL = temporaryDirectory.appendingPathComponent("unreadable-annotations.pdf")
        let preprocessor = PDFPreprocessor(annotationDocumentProvider: { _ in nil })

        XCTAssertThrowsError(try preprocessor.preprocess(
            sourceURL: sourceURL,
            selection: selection,
            grayscale: false,
            outputURL: outputURL
        )) { error in
            XCTAssertTrue(error.localizedDescription.contains("无法读取 PDF 批注"))
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: outputURL.path))
    }

    func testNonDynamicAcroFormRemainsSupported() throws {
        let sourceURL = try makeRawPDF(catalogEntries: "/AcroForm << /Fields [ ] >>")
        let imported = try PDFDocumentImporter().importDocument(at: sourceURL)

        XCTAssertEqual(imported.pageCount, 1)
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

    private func makeRawPDF(
        catalogEntries: String,
        additionalObjects: [String] = []
    ) throws -> URL {
        let objects = [
            "<< /Type /Catalog /Pages 2 0 R \(catalogEntries) >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 300] /Contents 4 0 R >>",
            "<< /Length 0 >>\nstream\n\nendstream"
        ] + additionalObjects
        var pdf = "%PDF-1.4\n"
        var offsets = [0]
        for (index, object) in objects.enumerated() {
            offsets.append(pdf.utf8.count)
            pdf += "\(index + 1) 0 obj\n\(object)\nendobj\n"
        }
        let xrefOffset = pdf.utf8.count
        pdf += "xref\n0 \(objects.count + 1)\n"
        pdf += "0000000000 65535 f \n"
        for offset in offsets.dropFirst() {
            pdf += String(format: "%010d 00000 n \n", offset)
        }
        pdf += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\n"
        pdf += "startxref\n\(xrefOffset)\n%%EOF\n"
        let url = temporaryDirectory.appendingPathComponent("raw-\(UUID().uuidString).pdf")
        try Data(pdf.utf8).write(to: url)
        return url
    }

    private func makeComplexPDF() throws -> URL {
        let baseURL = temporaryDirectory.appendingPathComponent("complex-base-\(UUID().uuidString).pdf")
        var pageBox = CGRect(x: 0, y: 0, width: 200, height: 300)
        let context = try XCTUnwrap(CGContext(baseURL as CFURL, mediaBox: &pageBox, nil))
        context.beginPage(mediaBox: &pageBox)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(pageBox)

        context.saveGState()
        let font = CTFontCreateWithName("Helvetica" as CFString, 18, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)
        ]
        let line = CTLineCreateWithAttributedString(
            NSAttributedString(string: "Complex font 123", attributes: attributes)
        )
        context.textPosition = CGPoint(x: 20, y: 265)
        CTLineDraw(line, context)
        context.restoreGState()

        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 0.5))
        context.fill(CGRect(x: 80, y: 130, width: 40, height: 40))
        context.draw(try makeColorImage(), in: CGRect(x: 20, y: 70, width: 45, height: 45))
        context.endPage()
        context.closePDF()
        let baseDocument = try XCTUnwrap(CGPDFDocument(baseURL as CFURL))
        XCTAssertFalse(try inkBounds(
            in: baseDocument,
            pageNumber: 1,
            region: CGRect(x: 15, y: 180, width: 60, height: 60)
        ).isNull, "The Core Graphics fixture lost the embedded image before annotations were added")

        let document = try XCTUnwrap(PDFDocument(url: baseURL))
        let page = try XCTUnwrap(document.page(at: 0))
        let annotation = PDFAnnotation(
            bounds: CGRect(x: 20, y: 20, width: 160, height: 35),
            forType: .freeText,
            withProperties: nil
        )
        annotation.contents = "Review annotation"
        annotation.font = NSFont.systemFont(ofSize: 16)
        annotation.fontColor = .black
        annotation.shouldPrint = true
        page.addAnnotation(annotation)

        let outputURL = temporaryDirectory.appendingPathComponent("complex-\(UUID().uuidString).pdf")
        XCTAssertTrue(document.write(to: outputURL))
        return outputURL
    }

    private func makeAnnotatedPDF(rotation: Int = 0, mixedPrintFlags: Bool = false) throws -> URL {
        let sourceURL = temporaryDirectory.appendingPathComponent("annotation-source-\(UUID().uuidString).pdf")
        var pageBox = CGRect(x: 0, y: 0, width: 200, height: 300)
        let context = try XCTUnwrap(CGContext(sourceURL as CFURL, mediaBox: &pageBox, nil))
        context.beginPage(mediaBox: &pageBox)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(pageBox)
        if mixedPrintFlags {
            context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
            context.fill(CGRect(x: 80, y: 20, width: 40, height: 40))
        }
        context.endPage()
        context.closePDF()

        let document = try XCTUnwrap(PDFDocument(url: sourceURL))
        let page = try XCTUnwrap(document.page(at: 0))
        page.rotation = rotation
        let annotation = PDFAnnotation(
            bounds: CGRect(x: 20, y: 200, width: 160, height: 60),
            forType: .freeText,
            withProperties: nil
        )
        annotation.contents = "Added in Preview"
        annotation.font = NSFont.systemFont(ofSize: 28)
        annotation.fontColor = .black
        annotation.shouldPrint = true
        page.addAnnotation(annotation)

        if mixedPrintFlags {
            let screenOnly = PDFAnnotation(
                bounds: CGRect(x: 20, y: 110, width: 50, height: 50),
                forType: .square,
                withProperties: nil
            )
            screenOnly.color = .black
            screenOnly.interiorColor = .black
            screenOnly.shouldDisplay = true
            screenOnly.shouldPrint = false
            page.addAnnotation(screenOnly)

            let printOnly = PDFAnnotation(
                bounds: CGRect(x: 130, y: 110, width: 50, height: 50),
                forType: .square,
                withProperties: nil
            )
            printOnly.color = .black
            printOnly.interiorColor = .black
            printOnly.shouldDisplay = false
            printOnly.shouldPrint = true
            page.addAnnotation(printOnly)
        }

        let outputURL = temporaryDirectory.appendingPathComponent("annotation-\(UUID().uuidString).pdf")
        XCTAssertTrue(document.write(to: outputURL))
        return outputURL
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
        height: Int = 300,
        region: CGRect? = nil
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
                let point = CGPoint(x: column, y: row)
                if let region, !region.contains(point) { continue }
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
