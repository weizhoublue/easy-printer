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

    func testMultipageTIFFKeepsEveryPageSizeAndColor() throws {
        let tiffURL = try makeMultipageTIFF()

        let imported = try DocumentImporter(conversionStore: conversionStore)
            .importDocument(at: tiffURL)

        XCTAssertEqual(imported.pageCount, 2)
        let output = try XCTUnwrap(PDFDocument(url: imported.pdfURL))
        XCTAssertEqual(output.pageCount, 2)
        XCTAssertEqual(output.page(at: 0)?.bounds(for: .mediaBox).size, CGSize(width: 40, height: 20))
        XCTAssertEqual(output.page(at: 1)?.bounds(for: .mediaBox).size, CGSize(width: 20, height: 60))

        let first = try centerPixel(in: output, pageIndex: 0)
        XCTAssertGreaterThan(first.red, 200)
        XCTAssertLessThan(first.green, 80)
        XCTAssertLessThan(first.blue, 80)
        let second = try centerPixel(in: output, pageIndex: 1)
        XCTAssertLessThan(second.red, 80)
        XCTAssertLessThan(second.green, 80)
        XCTAssertGreaterThan(second.blue, 200)
    }

    func testAnimatedGIFUsesOnlyFirstFrame() throws {
        let gifURL = try makeAnimatedGIF()
        let imported = try DocumentImporter(conversionStore: conversionStore)
            .importDocument(at: gifURL)

        XCTAssertEqual(imported.pageCount, 1)
        XCTAssertEqual(PDFDocument(url: imported.pdfURL)?.pageCount, 1)
    }

    func testMissingSourceImageBlocksPrintingEvenWhenConvertedPDFExists() async throws {
        let printSystem = DocumentTestPrintSystem()
        let model = BatchPrintViewModel(
            importer: DocumentImporter(conversionStore: conversionStore),
            printSystem: printSystem,
            preparer: DocumentTestPreparer()
        )
        let imageURL = try makePNG()
        model.addFiles(urls: [imageURL])
        let convertedURL = try XCTUnwrap(model.documents.first?.convertedPDFURL)
        try FileManager.default.removeItem(at: imageURL)

        model.startPrinting()
        await waitUntil { !model.isPrinting }

        XCTAssertTrue(FileManager.default.fileExists(atPath: convertedURL.path))
        XCTAssertTrue(model.batches.isEmpty)
        guard case .invalid(let message) = model.documents.first?.status else {
            return XCTFail("A missing source must not print an old converted snapshot")
        }
        XCTAssertTrue(message.contains("不存在"))
    }

    func testChangedSourceImageBlocksPrintingUntilItIsImportedAgain() async throws {
        let model = BatchPrintViewModel(
            importer: DocumentImporter(conversionStore: conversionStore),
            printSystem: DocumentTestPrintSystem(),
            preparer: DocumentTestPreparer()
        )
        let imageURL = try makePNG()
        model.addFiles(urls: [imageURL])

        _ = try makePNG(width: 60, height: 30)
        model.startPrinting()
        await waitUntil { !model.isPrinting }

        XCTAssertTrue(model.batches.isEmpty)
        guard case .invalid(let message) = model.documents.first?.status else {
            return XCTFail("A changed source must not print an old converted snapshot")
        }
        XCTAssertTrue(message.contains("发生变化"))

        model.addDroppedItems(urls: [imageURL])
        await waitUntil { !model.isScanningDroppedItems }
        XCTAssertEqual(model.documents.first?.status, .waiting)

        model.startPrinting()
        await waitUntil { !model.isPrinting }
        XCTAssertEqual(model.batches.first?.documents.first?.status, .submitted)
        XCTAssertTrue(model.documents.isEmpty)
    }

    func testMixedDraftWithOneChangedPDFBlocksEveryFile() async throws {
        let printSystem = DocumentTestPrintSystem()
        let model = BatchPrintViewModel(
            importer: DocumentImporter(conversionStore: conversionStore),
            printSystem: printSystem,
            preparer: DocumentTestPreparer()
        )
        let unchangedPDF = try makeBlankPDF(named: "unchanged.pdf")
        let changedPDF = try makeBlankPDF(named: "changed.pdf")
        model.addFiles(urls: [unchangedPDF, changedPDF])
        _ = try makeBlankPDF(named: "changed.pdf", pageCount: 2)

        model.startPrinting()
        await waitUntil { !model.isPrinting }

        XCTAssertTrue(model.batches.isEmpty)
        XCTAssertEqual(model.documents.count, 2)
        XCTAssertEqual(model.documents[0].status, .waiting)
        guard case .invalid = model.documents[1].status else {
            return XCTFail("The changed file must block the entire draft")
        }
    }

    func testStartPrintingDuringImportDoesNotSubmitPartialDraft() async throws {
        let failingCLI = temporaryDirectory.appendingPathComponent("slow-wordcraft")
        try """
        #!/bin/sh
        sleep 1
        exit 3
        """.write(to: failingCLI, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: failingCLI.path)
        let model = BatchPrintViewModel(
            importer: DocumentImporter(
                wordConverter: WordDocumentConverter(wordCraftExecutableURL: failingCLI),
                conversionStore: conversionStore
            ),
            printSystem: DocumentTestPrintSystem(),
            preparer: DocumentTestPreparer()
        )
        model.addFiles(urls: [try makeBlankPDF(named: "existing.pdf")])
        model.addDroppedItems(urls: [try makeMinimalDOCX(application: "WordCraft")])
        XCTAssertTrue(model.isScanningDroppedItems)

        model.startPrinting()

        XCTAssertTrue(model.batches.isEmpty)
        XCTAssertEqual(model.bannerMessage, "正在导入文件，请等待完成后再开始打印。")
        await waitUntil { !model.isScanningDroppedItems }
        XCTAssertEqual(model.documents.count, 2)
    }

    func testPDFImportCreatesByteIdenticalSnapshot() throws {
        let sourceURL = try makeBlankPDF(named: "snapshot.pdf", pageCount: 2)
        let sourceBytes = try Data(contentsOf: sourceURL)

        let imported = try DocumentImporter(conversionStore: conversionStore)
            .importDocument(at: sourceURL)

        XCTAssertNotEqual(imported.pdfURL, sourceURL)
        XCTAssertEqual(try Data(contentsOf: imported.pdfURL), sourceBytes)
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

    func testReimportingContentChangedImageWithSameModificationDateReplacesSnapshot() async throws {
        let imageURL = try makePNG()
        let originalModificationDate = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes(
            [.modificationDate: originalModificationDate],
            ofItemAtPath: imageURL.path
        )
        let model = BatchPrintViewModel(
            importer: DocumentImporter(conversionStore: conversionStore),
            printSystem: DocumentTestPrintSystem(),
            preparer: DocumentTestPreparer()
        )
        model.addDroppedItems(urls: [imageURL])
        await waitUntil { !model.isScanningDroppedItems }

        let originalID = try XCTUnwrap(model.documents.first?.id)
        let originalConvertedURL = try XCTUnwrap(model.documents.first?.convertedPDFURL)
        _ = try makePNG(width: 60, height: 30)
        try FileManager.default.setAttributes(
            [.modificationDate: originalModificationDate],
            ofItemAtPath: imageURL.path
        )
        XCTAssertEqual(Self.modificationDate(of: imageURL), originalModificationDate)

        model.addDroppedItems(urls: [imageURL])
        await waitUntil { !model.isScanningDroppedItems }

        XCTAssertEqual(model.documents.count, 1)
        XCTAssertNotEqual(model.documents.first?.id, originalID)
        XCTAssertNotEqual(model.documents.first?.convertedPDFURL, originalConvertedURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: originalConvertedURL.path))
    }

    func testReimportingChangedImageWithOlderModificationDateRefreshesPDF() async throws {
        let imageURL = try makePNG()
        let model = BatchPrintViewModel(
            importer: DocumentImporter(conversionStore: conversionStore),
            printSystem: DocumentTestPrintSystem(),
            preparer: DocumentTestPreparer()
        )
        model.addDroppedItems(urls: [imageURL])
        await waitUntil { !model.isScanningDroppedItems }
        let originalConvertedURL = try XCTUnwrap(model.documents.first?.convertedPDFURL)
        let sourceModificationDate = try XCTUnwrap(Self.modificationDate(of: imageURL))

        _ = try makePNG(width: 60, height: 30)
        try FileManager.default.setAttributes(
            [.modificationDate: sourceModificationDate.addingTimeInterval(-3600)],
            ofItemAtPath: imageURL.path
        )
        model.addDroppedItems(urls: [imageURL])
        await waitUntil { !model.isScanningDroppedItems }

        XCTAssertNotEqual(model.documents.first?.convertedPDFURL, originalConvertedURL)
        XCTAssertFalse(FileManager.default.fileExists(atPath: originalConvertedURL.path))
    }

    func testReimportingChangedWordWithSameModificationDateRefreshesPDF() async throws {
        guard WordDocumentConverter.isAvailable else {
            throw XCTSkip("LibreOffice is not installed")
        }

        let wordURL = try makeMinimalDOCX(text: "Original half-page letter")
        let originalModificationDate = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes(
            [.modificationDate: originalModificationDate],
            ofItemAtPath: wordURL.path
        )
        let model = BatchPrintViewModel(
            importer: DocumentImporter(conversionStore: conversionStore),
            printSystem: DocumentTestPrintSystem(),
            preparer: DocumentTestPreparer()
        )
        model.addDroppedItems(urls: [wordURL])
        await waitUntil { !model.isScanningDroppedItems }
        let originalConvertedURL = try XCTUnwrap(model.documents.first?.convertedPDFURL)

        _ = try makeMinimalDOCX(text: "Replacement half-page letter")
        try FileManager.default.setAttributes(
            [.modificationDate: originalModificationDate],
            ofItemAtPath: wordURL.path
        )
        XCTAssertEqual(Self.modificationDate(of: wordURL), originalModificationDate)
        model.addDroppedItems(urls: [wordURL])
        await waitUntil { !model.isScanningDroppedItems }

        let convertedURL = try XCTUnwrap(model.documents.first?.convertedPDFURL)
        let output = try XCTUnwrap(PDFDocument(url: convertedURL))
        XCTAssertNotEqual(convertedURL, originalConvertedURL)
        XCTAssertTrue(output.string?.contains("Replacement half-page letter") == true)
    }

    func testLibreOfficeImportRecordsSuccessfulConverterAndWarning() async throws {
        guard WordDocumentConverter.isAvailable else {
            throw XCTSkip("LibreOffice is not installed")
        }
        let model = BatchPrintViewModel(
            importer: DocumentImporter(conversionStore: conversionStore),
            printSystem: DocumentTestPrintSystem(),
            preparer: DocumentTestPreparer()
        )

        model.addFiles(urls: [try makeMinimalDOCX()])

        XCTAssertEqual(model.documents.first?.converterName, "LibreOffice")
        XCTAssertEqual(model.documents.first?.pageCount, 1)
        XCTAssertNotNil(model.documents.first?.conversionWarning)
        guard case .waiting = model.documents.first?.status else {
            return XCTFail("A successful conversion must remain printable")
        }
    }

    func testWordCraftReadinessMatchesDetectedCLI() {
        let detectedPath = WordDocumentConverter.detectedWordCraftPath
        XCTAssertEqual(WordDocumentConverter.isWordCraftAvailable, detectedPath != nil)
        if let detectedPath {
            XCTAssertTrue(FileManager.default.isExecutableFile(atPath: detectedPath))
        }

        let model = BatchPrintViewModel(
            importer: DocumentImporter(conversionStore: conversionStore),
            printSystem: DocumentTestPrintSystem(),
            preparer: DocumentTestPreparer()
        )
        XCTAssertEqual(model.isWordCraftAvailable, WordDocumentConverter.isWordCraftAvailable)

        model.refreshWordConverterStatus()

        XCTAssertEqual(model.isWordCraftAvailable, WordDocumentConverter.isWordCraftAvailable)
    }

    func testWordCraftImportRecordsSuccessfulConverterWithoutWarning() async throws {
        let executable = "/Applications/WordCraft.app/Contents/MacOS/wordcraft-cli"
        guard FileManager.default.isExecutableFile(atPath: executable) else {
            throw XCTSkip("WordCraft is not installed")
        }
        let model = BatchPrintViewModel(
            importer: DocumentImporter(conversionStore: conversionStore),
            printSystem: DocumentTestPrintSystem(),
            preparer: DocumentTestPreparer()
        )

        model.addFiles(urls: [try makeMinimalDOCX(application: "WordCraft")])

        XCTAssertEqual(model.documents.first?.converterName, "WordCraft")
        XCTAssertEqual(model.documents.first?.pageCount, 1)
        XCTAssertNil(model.documents.first?.conversionWarning)
        guard case .waiting = model.documents.first?.status else {
            return XCTFail("A successful conversion must remain printable")
        }
    }

    func testWordCraftDocumentUsesWordCraftPDFConverter() throws {
        let executable = "/Applications/WordCraft.app/Contents/MacOS/wordcraft-cli"
        guard FileManager.default.isExecutableFile(atPath: executable) else {
            throw XCTSkip("WordCraft is not installed")
        }
        let docxURL = try makeMinimalDOCX(application: "WordCraft")
        let outputURL = temporaryDirectory.appendingPathComponent("wordcraft-output.pdf")

        _ = try WordDocumentConverter().convert(sourceURL: docxURL, outputURL: outputURL)

        let output = try XCTUnwrap(PDFDocument(url: outputURL))
        XCTAssertEqual(output.documentAttributes?["Producer"] as? String, "WordCraft")
        XCTAssertGreaterThanOrEqual(output.pageCount, 1)
    }

    func testOriginalEditorFailureBlocksPrintUntilLibreOfficeIsExplicitlyRetried() async throws {
        guard WordDocumentConverter.isAvailable else {
            throw XCTSkip("LibreOffice is not installed")
        }
        let failingCLI = temporaryDirectory.appendingPathComponent("failing-wordcraft")
        try """
        #!/bin/sh
        echo 'unsupported glyph' >&2
        exit 3
        """.write(to: failingCLI, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: failingCLI.path)
        let importer = DocumentImporter(
            wordConverter: WordDocumentConverter(wordCraftExecutableURL: failingCLI),
            conversionStore: conversionStore
        )
        let model = BatchPrintViewModel(
            importer: importer,
            printSystem: DocumentTestPrintSystem(),
            preparer: DocumentTestPreparer()
        )
        let sourceURL = try makeMinimalDOCX(application: "WordCraft")

        model.addFiles(urls: [sourceURL])

        let originalID = try XCTUnwrap(model.documents.first?.id)
        XCTAssertEqual(model.documents.first?.pageCount, 0)
        XCTAssertNil(model.documents.first?.convertedPDFURL)
        XCTAssertEqual(model.documents.first?.canRetryWithLibreOffice, true)
        guard case .invalid(let message) = model.documents.first?.status else {
            return XCTFail("Original editor failure must leave the document invalid")
        }
        XCTAssertTrue(message.contains("WordCraft"))
        XCTAssertTrue(message.contains("unsupported glyph"))
        let isValid = await model.validateDocumentsForPrinting()
        XCTAssertFalse(isValid)

        model.retryWithLibreOffice(id: originalID)
        await waitUntil { !model.isScanningDroppedItems }

        XCTAssertEqual(model.documents.first?.id, originalID)
        XCTAssertEqual(model.documents.first?.canRetryWithLibreOffice, false)
        XCTAssertGreaterThan(model.documents.first?.pageCount ?? 0, 0)
        XCTAssertEqual(model.documents.first?.converterName, "LibreOffice")
        XCTAssertTrue(model.documents.first?.conversionWarning?.contains("LibreOffice") == true)
    }

    func testMissingWordCraftCLIRequiresExplicitLibreOfficeRetry() throws {
        let model = BatchPrintViewModel(
            importer: DocumentImporter(
                wordConverter: WordDocumentConverter(
                    wordCraftExecutableURL: temporaryDirectory.appendingPathComponent("missing-wordcraft")
                ),
                conversionStore: conversionStore
            ),
            printSystem: DocumentTestPrintSystem(),
            preparer: DocumentTestPreparer()
        )

        model.addFiles(urls: [try makeMinimalDOCX(application: "WordCraft")])

        XCTAssertEqual(model.documents.first?.canRetryWithLibreOffice, true)
        XCTAssertNil(model.documents.first?.converterName)
        guard case .invalid(let message) = model.documents.first?.status else {
            return XCTFail("A missing original editor must not silently switch converters")
        }
        XCTAssertTrue(message.contains("WordCraft"))
    }

    func testUnreadableWordCraftOutputCanBeRetriedWithLibreOffice() throws {
        let invalidOutputCLI = temporaryDirectory.appendingPathComponent("invalid-output-wordcraft")
        try """
        #!/bin/sh
        printf 'not a pdf' > "$3"
        """.write(to: invalidOutputCLI, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: invalidOutputCLI.path)
        let model = BatchPrintViewModel(
            importer: DocumentImporter(
                wordConverter: WordDocumentConverter(wordCraftExecutableURL: invalidOutputCLI),
                conversionStore: conversionStore
            ),
            printSystem: DocumentTestPrintSystem(),
            preparer: DocumentTestPreparer()
        )

        model.addFiles(urls: [try makeMinimalDOCX(application: "WordCraft")])

        XCTAssertEqual(model.documents.first?.canRetryWithLibreOffice, true)
        guard case .invalid(let message) = model.documents.first?.status else {
            return XCTFail("An unreadable original-editor PDF must remain recoverable")
        }
        XCTAssertTrue(message.contains("WordCraft"))
    }

    func testDOCXStyleRepairPreservesWhitespaceOnlyRuns() throws {
        let sourceURL = try makeMinimalDOCX(
            paragraphStyleID: "MissingParagraphStyle",
            whitespaceRuns: true
        )
        let originalData = try Data(contentsOf: sourceURL)

        let repairedURL = try DOCXStyleRepairer().repair(
            sourceURL: sourceURL,
            workingDirectory: temporaryDirectory.appendingPathComponent("repair-work", isDirectory: true)
        )
        let xml = try unzipTextEntry("word/document.xml", from: repairedURL)
        XCTAssertTrue(xml.contains("<w:t xml:space=\"preserve\"> </w:t>"))
        XCTAssertTrue(xml.contains("<w:t> </w:t>"))
        XCTAssertFalse(xml.contains("MissingParagraphStyle"))
        XCTAssertEqual(try Data(contentsOf: sourceURL), originalData)
    }

    func testLibreOfficeRepairPreservesOriginalFilenameField() throws {
        guard WordDocumentConverter.isAvailable else {
            throw XCTSkip("LibreOffice is not installed")
        }
        let originalURL = try makeMinimalDOCX(paragraphStyleID: "Missing", filenameField: true)
        let namedURL = temporaryDirectory.appendingPathComponent("Quarterly Report.docx")
        try FileManager.default.moveItem(at: originalURL, to: namedURL)
        let outputURL = temporaryDirectory.appendingPathComponent("filename-field-output.pdf")

        _ = try WordDocumentConverter().convert(
            sourceURL: namedURL,
            outputURL: outputURL,
            useOriginalEditor: false
        )

        let output = try XCTUnwrap(PDFDocument(url: outputURL))
        XCTAssertTrue(output.string?.contains("Quarterly Report.docx") == true)
        XCTAssertFalse(output.string?.contains("source.docx") == true)
        XCTAssertFalse(output.string?.contains("repaired.docx") == true)
    }

    func testWildcardDOCXNameCannotSelectAnotherDocument() throws {
        guard WordDocumentConverter.isAvailable else {
            throw XCTSkip("LibreOffice is not installed")
        }
        let wrongURL = try makeMinimalDOCX(text: "Wrong sibling document", paragraphStyleID: "Missing")
        let siblingURL = temporaryDirectory.appendingPathComponent("Letter v.docx")
        try FileManager.default.moveItem(at: wrongURL, to: siblingURL)
        let intendedURL = try makeMinimalDOCX(text: "Expected document", paragraphStyleID: "Missing")
        let wildcardURL = temporaryDirectory.appendingPathComponent("Letter [v2].docx")
        try FileManager.default.moveItem(at: intendedURL, to: wildcardURL)
        let outputURL = temporaryDirectory.appendingPathComponent("wildcard-output.pdf")

        _ = try WordDocumentConverter().convert(
            sourceURL: wildcardURL,
            outputURL: outputURL,
            useOriginalEditor: false
        )

        let output = try XCTUnwrap(PDFDocument(url: outputURL))
        XCTAssertTrue(output.string?.contains("Expected document") == true)
        XCTAssertFalse(output.string?.contains("Wrong sibling document") == true)
    }

    func testLibreOfficeRepairsDanglingStylesAndKeepsLetterOnOnePage() throws {
        guard WordDocumentConverter.isAvailable else {
            throw XCTSkip("LibreOffice is not installed")
        }
        let paragraphs = (1...25).map { index in
            "Paragraph \(index): This synthetic paragraph checks dangling styles without copying any personal letter content."
        }
        let styles = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
        <w:docDefaults>
        <w:pPrDefault><w:pPr><w:spacing w:after="160" w:line="276" w:lineRule="auto"/></w:pPr></w:pPrDefault>
        <w:rPrDefault><w:rPr><w:sz w:val="24"/></w:rPr></w:rPrDefault>
        </w:docDefaults>
        <w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/></w:style>
        <w:style w:type="character" w:default="1" w:styleId="DefaultParagraphFont"/>
        </w:styles>
        """
        let sourceURL = try makeMinimalDOCX(
            paragraphs: paragraphs,
            paragraphStyleID: "2",
            runStyleID: "5",
            stylesXML: styles,
            margin: 720
        )
        let originalData = try Data(contentsOf: sourceURL)
        let outputURL = temporaryDirectory.appendingPathComponent("repaired-output.pdf")

        let conversion = try WordDocumentConverter(
            wordCraftExecutableURL: temporaryDirectory.appendingPathComponent("missing-wordcraft")
        ).convert(sourceURL: sourceURL, outputURL: outputURL, useOriginalEditor: false)

        XCTAssertEqual(conversion.converterName, "LibreOffice")
        XCTAssertEqual(try Data(contentsOf: sourceURL), originalData)
        let output = try XCTUnwrap(PDFDocument(url: outputURL))
        XCTAssertEqual(output.pageCount, 1)
        XCTAssertTrue(output.string?.contains("Paragraph 25") == true)
        XCTAssertNotNil(conversion.warning)
    }

    func testVisibleTextPixelCheckRejectsBlankPDF() throws {
        let blankURL = try makeBlankPDF(named: "blank.pdf")
        let blank = try XCTUnwrap(PDFDocument(url: blankURL))

        XCTAssertFalse(try containsVisibleText(blank))
    }

    func testLargeImageConversionWarnsAboutDownsampling() throws {
        let imageURL = temporaryDirectory.appendingPathComponent("large.png")
        let image = try makeImage(width: 2401, height: 20)
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(
            imageURL as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
        ))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))

        let imported = try DocumentImporter(conversionStore: conversionStore)
            .importDocument(at: imageURL)

        XCTAssertTrue(imported.conversionWarning?.contains("降采样") == true)
    }

    func testLibreOfficeDrawsChineseCharacters() throws {
        guard WordDocumentConverter.isAvailable else {
            throw XCTSkip("LibreOffice is not installed")
        }
        let sourceURL = try makeMinimalDOCX(text: "中文打印内容必须可见")
        let outputURL = temporaryDirectory.appendingPathComponent("chinese-output.pdf")

        _ = try WordDocumentConverter().convert(
            sourceURL: sourceURL,
            outputURL: outputURL,
            useOriginalEditor: false
        )

        let output = try XCTUnwrap(PDFDocument(url: outputURL))
        XCTAssertTrue(output.string?.contains("中文打印内容必须可见") == true)
        XCTAssertTrue(try containsVisibleText(output))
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

    private func makeMultipageTIFF() throws -> URL {
        let first = try makeImage(width: 40, height: 20, red: 0.95, green: 0.1, blue: 0.1)
        let second = try makeImage(width: 20, height: 60, red: 0.1, green: 0.1, blue: 0.95)
        let url = temporaryDirectory.appendingPathComponent("multiple-pages.tiff")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.tiff.identifier as CFString,
            2,
            nil
        ))
        CGImageDestinationAddImage(destination, first, nil)
        CGImageDestinationAddImage(destination, second, nil)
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

    private func centerPixel(
        in document: PDFDocument,
        pageIndex: Int
    ) throws -> (red: Int, green: Int, blue: Int) {
        let page = try XCTUnwrap(document.page(at: pageIndex))
        let bounds = page.bounds(for: .mediaBox)
        let width = 16
        let height = 16
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: CGFloat(width) / bounds.width, y: CGFloat(height) / bounds.height)
        page.draw(with: .mediaBox, to: context)

        let pixels = try XCTUnwrap(context.data)
        let offset = (height / 2) * context.bytesPerRow + (width / 2) * 4
        return (
            Int(pixels.load(fromByteOffset: offset, as: UInt8.self)),
            Int(pixels.load(fromByteOffset: offset + 1, as: UInt8.self)),
            Int(pixels.load(fromByteOffset: offset + 2, as: UInt8.self))
        )
    }

    private func containsVisibleText(_ document: PDFDocument) throws -> Bool {
        let page = try XCTUnwrap(document.page(at: 0))
        let bounds = page.bounds(for: .mediaBox)
        let context = try XCTUnwrap(CGContext(
            data: nil,
            width: Int(bounds.width),
            height: Int(bounds.height),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: bounds.size))
        page.draw(with: .mediaBox, to: context)

        guard let pixels = context.data else { return false }
        var darkPixels = 0
        for row in 0..<context.height {
            for column in 0..<context.width {
                let offset = row * context.bytesPerRow + column * 4
                let red = pixels.load(fromByteOffset: offset, as: UInt8.self)
                let green = pixels.load(fromByteOffset: offset + 1, as: UInt8.self)
                let blue = pixels.load(fromByteOffset: offset + 2, as: UInt8.self)
                if red < 200 && green < 200 && blue < 200 {
                    darkPixels += 1
                    if darkPixels >= 20 { return true }
                }
            }
        }
        return false
    }

    private func makeBlankPDF(named name: String, pageCount: Int = 1) throws -> URL {
        let url = temporaryDirectory.appendingPathComponent(name)
        var pageBox = CGRect(x: 0, y: 0, width: 200, height: 300)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &pageBox, nil))
        for _ in 0..<pageCount {
            context.beginPage(mediaBox: &pageBox)
            context.endPage()
        }
        context.closePDF()
        return url
    }

    private func unzipTextEntry(_ entry: String, from url: URL) throws -> String {
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-p", url.path, entry]
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return String(decoding: data, as: UTF8.self)
    }

    private static func modificationDate(of url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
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

    private func makeMinimalDOCX(
        text: String = "Hello EasyPrinter",
        application: String = "Microsoft Office Word",
        paragraphs: [String]? = nil,
        paragraphStyleID: String? = nil,
        runStyleID: String? = nil,
        stylesXML: String? = nil,
        margin: Int = 1440,
        whitespaceRuns: Bool = false,
        filenameField: Bool = false
    ) throws -> URL {
        let sourceDirectory = temporaryDirectory.appendingPathComponent("docx-source", isDirectory: true)
        let relationshipsDirectory = sourceDirectory.appendingPathComponent("_rels", isDirectory: true)
        let wordDirectory = sourceDirectory.appendingPathComponent("word", isDirectory: true)
        let wordRelationshipsDirectory = wordDirectory.appendingPathComponent("_rels", isDirectory: true)
        let propertiesDirectory = sourceDirectory.appendingPathComponent("docProps", isDirectory: true)
        try FileManager.default.createDirectory(at: relationshipsDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: wordRelationshipsDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: propertiesDirectory, withIntermediateDirectories: true)

        try """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
        <Default Extension="xml" ContentType="application/xml"/>
        <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
        <Override PartName="/docProps/app.xml" ContentType="application/vnd.openxmlformats-officedocument.extended-properties+xml"/>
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
        <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/extended-properties" Target="docProps/app.xml"/>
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

        let paragraphStyle = paragraphStyleID.map {
            "<w:pStyle w:val=\"\($0)\"/><w:spacing w:after=\"0\"/>"
        } ?? ""
        let runStyle = runStyleID.map { "<w:rStyle w:val=\"\($0)\"/>" } ?? ""
        let body: String
        if filenameField {
            body = """
            <w:p><w:pPr>\(paragraphStyle)</w:pPr><w:r><w:t>File: </w:t></w:r><w:fldSimple w:instr=" FILENAME "><w:r><w:t>placeholder.docx</w:t></w:r></w:fldSimple></w:p>
            """
        } else if whitespaceRuns {
            body = """
            <w:p><w:pPr>\(paragraphStyle)</w:pPr><w:r><w:t>Hello</w:t></w:r><w:r><w:t xml:space="preserve"> </w:t></w:r><w:r><w:t>World</w:t></w:r></w:p>
            <w:p><w:r><w:t>Total 1</w:t></w:r><w:r><w:t> </w:t></w:r><w:r><w:t>000</w:t></w:r></w:p>
            """
        } else {
            body = (paragraphs ?? [text]).map {
                "<w:p><w:pPr>\(paragraphStyle)</w:pPr><w:r><w:rPr>\(runStyle)</w:rPr><w:t>\($0)</w:t></w:r></w:p>"
            }.joined()
        }

        try """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
        <w:body>
        \(body)
        <w:sectPr>
        <w:pgSz w:w="12240" w:h="15840"/>
        <w:pgMar w:top="\(margin)" w:right="\(margin)" w:bottom="\(margin)" w:left="\(margin)"/>
        </w:sectPr>
        </w:body>
        </w:document>
        """.write(
            to: wordDirectory.appendingPathComponent("document.xml"),
            atomically: true,
            encoding: .utf8
        )

        try """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <Properties xmlns="http://schemas.openxmlformats.org/officeDocument/2006/extended-properties">
        <Application>\(application)</Application>
        </Properties>
        """.write(
            to: propertiesDirectory.appendingPathComponent("app.xml"),
            atomically: true,
            encoding: .utf8
        )

        try (stylesXML ?? """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
        <w:style w:type="paragraph" w:default="1" w:styleId="Normal"><w:name w:val="Normal"/></w:style>
        <w:style w:type="character" w:default="1" w:styleId="DefaultParagraphFont"/>
        </w:styles>
        """).write(
            to: wordDirectory.appendingPathComponent("styles.xml"),
            atomically: true,
            encoding: .utf8
        )

        let docxURL = temporaryDirectory.appendingPathComponent("sample.docx")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.currentDirectoryURL = sourceDirectory
        process.arguments = [
            "-q", "-r", docxURL.path,
            "[Content_Types].xml", "_rels", "word", "docProps"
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
