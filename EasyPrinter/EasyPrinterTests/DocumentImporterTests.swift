import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import XCTest
@testable import EasyPrinter

@MainActor
final class DocumentImporterTests: XCTestCase {
    private var temporaryDirectory: URL!
    private var conversionStore: ConvertedDocumentStore!

    override func setUpWithError() throws {
        temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("EasyPrinterDocumentTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
        conversionStore = ConvertedDocumentStore(
            directoryURL: temporaryDirectory.appendingPathComponent("Converted", isDirectory: true)
        )
    }

    override func tearDownWithError() throws {
        if let temporaryDirectory {
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }
    }

    func testImporterConvertsImageToPDF() throws {
        let imageURL = try makePNG()
        let importer = DocumentImporter(conversionStore: conversionStore)

        let imported = try importer.importDocument(at: imageURL)

        XCTAssertEqual(imported.originalURL, imageURL)
        XCTAssertEqual(imported.pageCount, 1)
        XCTAssertNotEqual(imported.pdfURL, imageURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: imported.pdfURL.path))
        XCTAssertEqual(PDFDocument(url: imported.pdfURL)?.pageCount, 1)
    }

    func testModelStoresConvertedPDFForImage() throws {
        let imageURL = try makePNG()
        let model = BatchPrintViewModel(
            importer: DocumentImporter(conversionStore: conversionStore),
            printSystem: DocumentTestPrintSystem(),
            preparer: DocumentTestPreparer()
        )

        model.addFiles(urls: [imageURL])

        let document = try XCTUnwrap(model.documents.first)
        XCTAssertEqual(document.fileName, imageURL.lastPathComponent)
        XCTAssertEqual(document.pageCount, 1)
        XCTAssertNotNil(document.convertedPDFURL)
        XCTAssertEqual(document.printablePDFURL, document.convertedPDFURL)
    }

    func testInvalidWordInputsAreRejected() throws {
        let importer = DocumentImporter(conversionStore: conversionStore)

        let empty = temporaryDirectory.appendingPathComponent("empty.docx")
        XCTAssertTrue(FileManager.default.createFile(atPath: empty.path, contents: Data()))
        XCTAssertThrowsError(try importer.importDocument(at: empty)) { error in
            XCTAssertEqual(error as? WordConversionError, .invalidInput("文件为空"))
        }

        let lock = temporaryDirectory.appendingPathComponent("~$locked.docx")
        try Data("lock".utf8).write(to: lock)
        XCTAssertThrowsError(try importer.importDocument(at: lock)) { error in
            XCTAssertEqual(error as? WordConversionError, .invalidInput("这是 Office 临时锁文件"))
        }

        let corrupt = temporaryDirectory.appendingPathComponent("corrupt.docx")
        try Data("not a zip".utf8).write(to: corrupt)
        XCTAssertThrowsError(try importer.importDocument(at: corrupt)) { error in
            XCTAssertEqual(error as? WordConversionError, .invalidInput("不是有效的 DOCX 压缩包"))
        }
    }

    func testAnimatedGIFUsesOnlyFirstFrame() throws {
        let gifURL = try makeAnimatedGIF()
        let imported = try DocumentImporter(conversionStore: conversionStore)
            .importDocument(at: gifURL)

        XCTAssertEqual(imported.pageCount, 1)
        XCTAssertEqual(PDFDocument(url: imported.pdfURL)?.pageCount, 1)
    }

    func testClearingDraftRemovesConvertedFile() throws {
        let imageURL = try makePNG()
        let model = BatchPrintViewModel(
            importer: DocumentImporter(conversionStore: conversionStore),
            printSystem: DocumentTestPrintSystem(),
            preparer: DocumentTestPreparer()
        )
        model.addFiles(urls: [imageURL])

        let convertedURL = try XCTUnwrap(model.documents.first?.convertedPDFURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: convertedURL.path))
        model.clearDocuments()

        XCTAssertTrue(model.documents.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: convertedURL.path))
    }

    func testInvalidWordCanBeRecoveredAfterSourceIsFixed() async throws {
        guard WordDocumentConverter.isAvailable else {
            throw XCTSkip("LibreOffice is not installed")
        }

        let target = temporaryDirectory.appendingPathComponent("recover.docx")
        try Data("not a word file".utf8).write(to: target)
        let model = BatchPrintViewModel(
            importer: DocumentImporter(conversionStore: conversionStore),
            printSystem: DocumentTestPrintSystem(),
            preparer: DocumentTestPreparer()
        )

        model.addDroppedItems(urls: [target])
        await waitUntil { !model.isScanningDroppedItems }
        guard case .invalid = model.documents.first?.status else {
            return XCTFail("Expected the corrupt Word file to be invalid")
        }

        let validDOCX = try makeMinimalDOCX()
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.copyItem(at: validDOCX, to: target)
        try? await Task.sleep(for: .milliseconds(200))

        model.addDroppedItems(urls: [target])
        await waitUntil { !model.isScanningDroppedItems }

        XCTAssertEqual(model.documents.count, 1)
        XCTAssertEqual(model.documents.first?.status, .waiting)
        XCTAssertGreaterThanOrEqual(model.documents.first?.pageCount ?? 0, 1)
    }

    func testDuplicateDropDoesNotReconvertUnchangedImage() async throws {
        let imageURL = try makePNG()
        let model = BatchPrintViewModel(
            importer: DocumentImporter(conversionStore: conversionStore),
            printSystem: DocumentTestPrintSystem(),
            preparer: DocumentTestPreparer()
        )
        model.addDroppedItems(urls: [imageURL])
        await waitUntil { !model.isScanningDroppedItems }

        let originalID = try XCTUnwrap(model.documents.first?.id)
        let convertedURL = try XCTUnwrap(model.documents.first?.convertedPDFURL)

        model.addDroppedItems(urls: [imageURL])
        await waitUntil { !model.isScanningDroppedItems }

        XCTAssertEqual(model.documents.count, 1)
        XCTAssertEqual(model.documents.first?.id, originalID)
        XCTAssertEqual(model.documents.first?.convertedPDFURL, convertedURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: convertedURL.path))
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: conversionStore.directoryURL.path).count,
            1
        )
    }

    func testReimportingModifiedImageReplacesConvertedSnapshot() async throws {
        let imageURL = try makePNG()
        let model = BatchPrintViewModel(
            importer: DocumentImporter(conversionStore: conversionStore),
            printSystem: DocumentTestPrintSystem(),
            preparer: DocumentTestPreparer()
        )
        model.addDroppedItems(urls: [imageURL])
        await waitUntil { !model.isScanningDroppedItems }

        let originalID = try XCTUnwrap(model.documents.first?.id)
        let originalConvertedURL = try XCTUnwrap(model.documents.first?.convertedPDFURL)

        try? await Task.sleep(for: .milliseconds(200))
        _ = try makePNG(width: 60, height: 30)
        model.addDroppedItems(urls: [imageURL])
        await waitUntil { !model.isScanningDroppedItems }

        XCTAssertEqual(model.documents.count, 1)
        XCTAssertNotEqual(model.documents.first?.id, originalID)
        XCTAssertNotEqual(model.documents.first?.convertedPDFURL, originalConvertedURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: originalConvertedURL.path))
    }

    func testImporterConvertsMinimalDOCXToPDF() throws {
        guard WordDocumentConverter.isAvailable else {
            throw XCTSkip("LibreOffice is not installed")
        }
        let docxURL = try makeMinimalDOCX()
        let importer = DocumentImporter(conversionStore: conversionStore)

        let imported = try importer.importDocument(at: docxURL)

        XCTAssertEqual(imported.originalURL, docxURL)
        XCTAssertGreaterThanOrEqual(imported.pageCount, 1)
        XCTAssertNotEqual(imported.pdfURL, docxURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: imported.pdfURL.path))
        XCTAssertGreaterThanOrEqual(PDFDocument(url: imported.pdfURL)?.pageCount ?? 0, 1)
    }

    private func makePNG(width: Int = 40, height: Int = 20) throws -> URL {
        let image = try makeImage(width: width, height: height)
        let url = temporaryDirectory.appendingPathComponent("sample.png")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
        ))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    private func makeAnimatedGIF() throws -> URL {
        let first = try makeImage(width: 40, height: 20, red: 0.9, green: 0.1, blue: 0.2)
        let second = try makeImage(width: 40, height: 20, red: 0.1, green: 0.8, blue: 0.2)
        let url = temporaryDirectory.appendingPathComponent("animated.gif")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.gif.identifier as CFString,
            2,
            nil
        ))
        CGImageDestinationAddImage(destination, first, nil)
        CGImageDestinationAddImage(destination, second, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    private func makeImage(
        width: Int,
        height: Int,
        red: CGFloat = 0.1,
        green: CGFloat = 0.6,
        blue: CGFloat = 0.9
    ) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.setFillColor(CGColor(red: red, green: green, blue: blue, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }

    private func waitUntil(
        timeout: TimeInterval = 5,
        condition: @escaping @MainActor () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(condition(), "Timed out waiting for document import")
    }

    private func makeMinimalDOCX() throws -> URL {
        let sourceDirectory = temporaryDirectory.appendingPathComponent("docx-source", isDirectory: true)
        let relationshipsDirectory = sourceDirectory.appendingPathComponent("_rels", isDirectory: true)
        let wordDirectory = sourceDirectory.appendingPathComponent("word", isDirectory: true)
        let wordRelationshipsDirectory = wordDirectory.appendingPathComponent("_rels", isDirectory: true)
        try FileManager.default.createDirectory(at: relationshipsDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: wordRelationshipsDirectory, withIntermediateDirectories: true)

        try """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
        <Default Extension="xml" ContentType="application/xml"/>
        <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
        </Types>
        """.write(
            to: sourceDirectory.appendingPathComponent("[Content_Types].xml"),
            atomically: true,
            encoding: .utf8
        )

        try """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
        <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
        </Relationships>
        """.write(
            to: relationshipsDirectory.appendingPathComponent(".rels"),
            atomically: true,
            encoding: .utf8
        )

        try """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"/>
        """.write(
            to: wordRelationshipsDirectory.appendingPathComponent("document.xml.rels"),
            atomically: true,
            encoding: .utf8
        )

        try """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
        <w:body>
        <w:p><w:r><w:t>Hello EasyPrinter</w:t></w:r></w:p>
        <w:sectPr>
        <w:pgSz w:w="12240" w:h="15840"/>
        <w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440"/>
        </w:sectPr>
        </w:body>
        </w:document>
        """.write(
            to: wordDirectory.appendingPathComponent("document.xml"),
            atomically: true,
            encoding: .utf8
        )

        let docxURL = temporaryDirectory.appendingPathComponent("sample.docx")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.currentDirectoryURL = sourceDirectory
        process.arguments = [
            "-q", "-r", docxURL.path,
            "[Content_Types].xml", "_rels", "word"
        ]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return docxURL
    }
}

nonisolated private final class DocumentTestPrintSystem: PrintSystem, @unchecked Sendable {
    func listPrinters() throws -> [SystemPrinter] {
        [SystemPrinter(id: "test-printer", name: "Test Printer", isDefault: true, state: .idle, papers: [])]
    }

    func advancedOptions(for printerID: String) throws -> [PrinterAdvancedOption] { [] }

    func submitPDF(at url: URL, settings: BatchPrintSettings, trackingName: String) throws { }
}

nonisolated private final class DocumentTestPreparer: PrintPreparing, @unchecked Sendable {
    func prepare(document: PrintableDocument, grayscale: Bool) throws -> URL {
        document.printablePDFURL
    }
}
