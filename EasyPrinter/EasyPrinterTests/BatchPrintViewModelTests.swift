import CoreGraphics
import SwiftUI
import XCTest
@testable import EasyPrinter

@MainActor
final class BatchPrintViewModelTests: XCTestCase {
    private var temporaryDirectory: URL!

    override func setUpWithError() throws {
        temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("EasyPrinterBatchTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let temporaryDirectory {
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }
    }

    func testOneFailureDoesNotStopFollowingDocumentsAndRetryOnlyResubmitsFailure() async throws {
        let printSystem = PrintSystemStub()
        printSystem.failingFileName = "failure.pdf"
        let preparer = PrintPreparerStub()
        let model = makeModel(printSystem: printSystem, preparer: preparer)
        model.addFiles(urls: [
            try makePDF(named: "first.pdf"),
            try makePDF(named: "failure.pdf"),
            try makePDF(named: "last.pdf")
        ])

        model.startPrinting()
        await waitUntil { !model.isPrinting }

        XCTAssertEqual(model.summary, .init(submitted: 2, failed: 1, cancelled: 0))
        XCTAssertEqual(printSystem.submittedFileNames, ["first.pdf", "last.pdf"])
        XCTAssertEqual(preparer.grayscaleValues, [true, true, true])

        printSystem.failingFileName = nil
        model.retryFailedDocuments()
        await waitUntil { !model.isPrinting }

        XCTAssertEqual(model.summary, .init(submitted: 3, failed: 0, cancelled: 0))
        XCTAssertEqual(printSystem.submittedFileNames, ["first.pdf", "last.pdf", "failure.pdf"])
    }

    func testRetryFiltersAdvancedOptionsWithCurrentDriverOptions() async throws {
        let printSystem = PrintSystemStub(advancedOptions: [
            makeAdvancedOption(keyword: "InputSlot", values: ["1Tray", "2Tray"])
        ])
        printSystem.failingFileName = "retry.pdf"
        let model = makeModel(printSystem: printSystem, preparer: PrintPreparerStub())
        model.settings.advancedOptions = ["InputSlot": "2Tray"]
        model.addFiles(urls: [try makePDF(named: "retry.pdf")])
        model.startPrinting()
        await waitUntil { !model.isPrinting }

        printSystem.failingFileName = nil
        printSystem.advancedOptions = [
            makeAdvancedOption(keyword: "MediaType", values: ["Plain"])
        ]
        model.retryFailedDocuments()
        await waitUntil { !model.isPrinting }

        XCTAssertEqual(printSystem.submittedFileNames, ["retry.pdf"])
        XCTAssertEqual(printSystem.submittedSettings.map(\.advancedOptions), [[:]])
        XCTAssertEqual(model.batches.first?.settings.advancedOptions, [:])
    }

    func testRetryPreservesFailedDocumentAndSettingsWhenAdvancedOptionsCannotBeRead() async throws {
        let printSystem = PrintSystemStub(advancedOptions: [
            makeAdvancedOption(keyword: "InputSlot", values: ["1Tray", "2Tray"])
        ])
        printSystem.failingFileName = "retry.pdf"
        let model = makeModel(printSystem: printSystem, preparer: PrintPreparerStub())
        model.settings.advancedOptions = ["InputSlot": "2Tray"]
        model.addFiles(urls: [try makePDF(named: "retry.pdf")])
        model.startPrinting()
        await waitUntil { !model.isPrinting }

        printSystem.failingFileName = nil
        printSystem.advancedOptionsReadError = PrintSystemError.operationFailed("读取 PPD", status: -1)
        model.retryFailedDocuments()

        XCTAssertFalse(model.isPrinting)
        XCTAssertTrue(printSystem.submittedFileNames.isEmpty)
        XCTAssertEqual(model.batches.first?.settings.advancedOptions, ["InputSlot": "2Tray"])
        XCTAssertEqual(model.batches.first?.documents.first?.status, .failed("模拟提交失败（系统错误码 -1）。"))
        XCTAssertEqual(model.bannerMessage?.hasPrefix("无法刷新高级打印机选项"), true)
    }

    func testDraftCanBeEditedWhilePreviousBatchIsSubmitting() async throws {
        let model = makeModel(
            printSystem: PrintSystemStub(),
            preparer: PrintPreparerStub(delay: 0.3)
        )
        model.addFiles(urls: [try makePDF(named: "submitting.pdf")])
        model.startPrinting()
        await waitUntil { model.batches.count == 1 }

        model.addFiles(urls: [try makePDF(named: "draft.pdf")])
        XCTAssertEqual(model.documents.count, 1)
        model.clearDocuments()
        XCTAssertTrue(model.documents.isEmpty)

        model.addFiles(urls: [try makePDF(named: "draft-again.pdf")])
        if case .files = model.step { } else {
            XCTFail("Draft should remain editable on the combined page while another batch submits")
        }

        model.startPrinting()
        XCTAssertEqual(model.bannerMessage, "当前批次正在提交，请等待完成后再开始新批次。")

        await waitUntil { !model.isPrinting }
    }

    func testPrintSettingsChangedDuringValidationDoNotChangeSubmittedBatch() async throws {
        let printSystem = PrintSystemStub()
        let model = makeModel(printSystem: printSystem, preparer: PrintPreparerStub())
        model.settings.copies = 1
        model.addFiles(urls: [try makePDF(named: "settings-snapshot.pdf")])

        model.startPrinting()
        model.settings.copies = 3
        await waitUntil { !model.isPrinting }

        XCTAssertEqual(model.batches.first?.settings.copies, 1)
        XCTAssertEqual(printSystem.submittedSettings.map(\.copies), [1])
        XCTAssertEqual(model.settings.copies, 3)
    }

    func testDraftAddedDuringPrintValidationRemainsForNextBatch() async throws {
        let printSystem = PrintSystemStub()
        let model = makeModel(
            printSystem: printSystem,
            preparer: PrintPreparerStub(delay: 0.1)
        )
        model.addFiles(urls: [try makePDF(named: "submitted.pdf")])

        model.startPrinting()
        model.addFiles(urls: [try makePDF(named: "next-draft.pdf")])
        await waitUntil { !model.isPrinting }

        XCTAssertEqual(model.batches.flatMap(\.documents).map(\.fileName), ["submitted.pdf"])
        XCTAssertEqual(model.documents.map(\.fileName), ["next-draft.pdf"])
        XCTAssertEqual(printSystem.submittedFileNames, ["submitted.pdf"])
    }

    func testCancelMarksOnlyDocumentsNotYetSubmittedAsCancelled() async throws {
        let printSystem = PrintSystemStub()
        let preparer = PrintPreparerStub(delay: 0.15)
        let model = makeModel(printSystem: printSystem, preparer: preparer)
        model.addFiles(urls: [
            try makePDF(named: "first.pdf"),
            try makePDF(named: "second.pdf"),
            try makePDF(named: "third.pdf")
        ])

        model.startPrinting()
        await waitUntil { model.summary.submitted == 1 }
        model.cancelRemaining()
        await waitUntil { !model.isPrinting }

        XCTAssertEqual(model.summary, .init(submitted: 1, failed: 0, cancelled: 2))
        XCTAssertEqual(printSystem.submittedFileNames, ["first.pdf"])
    }

    func testStartAndEndPagesDefaultToAllPagesAndRemainAfterValidation() async throws {
        let model = makeModel(printSystem: PrintSystemStub(), preparer: PrintPreparerStub())
        model.addFiles(urls: [try makePDF(named: "document.pdf", pageCount: 3)])
        let document = try XCTUnwrap(model.documents.first)

        XCTAssertEqual(document.pageCount, 3)
        XCTAssertEqual(document.startPage, 1)
        XCTAssertEqual(document.endPage, 3)
        XCTAssertEqual(document.pageRange, "1-3")

        let binding = try XCTUnwrap(model.binding(for: document.id))
        binding.wrappedValue.startPage = 2
        binding.wrappedValue.endPage = 3
        let isValid = await model.validateDocumentsForPrinting()
        XCTAssertTrue(isValid)

        if case .files = model.step { } else {
            XCTFail("Validation should remain on the combined files and settings page")
        }
        XCTAssertEqual(model.documents[0].startPage, 2)
        XCTAssertEqual(model.documents[0].endPage, 3)
        XCTAssertEqual(model.documents[0].pageRange, "2-3")
    }

    func testMultipleOldPDFSnapshotsSurviveImportAndAllSubmit() async throws {
        let printSystem = PrintSystemStub()
        let model = makeModel(printSystem: printSystem, preparer: PrintPreparerStub())
        let oldDate = Date().addingTimeInterval(-30 * 24 * 60 * 60)
        let urls = try ["old-first.pdf", "old-second.pdf", "old-third.pdf"].map { name in
            let url = try makePDF(named: name)
            try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: url.path)
            return url
        }

        model.addFiles(urls: urls)
        XCTAssertEqual(model.documents.count, 3)
        for document in model.documents {
            let snapshotURL = try XCTUnwrap(document.convertedPDFURL)
            XCTAssertTrue(FileManager.default.fileExists(atPath: snapshotURL.path))
            let modifiedAt = try XCTUnwrap(
                snapshotURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            )
            XCTAssertGreaterThan(modifiedAt.timeIntervalSinceNow, -60)
        }

        model.startPrinting()
        await waitUntil { !model.isPrinting }

        XCTAssertEqual(printSystem.submittedFileNames, urls.map(\.lastPathComponent))
        XCTAssertEqual(model.batches.first?.documents.map(\.status), [.submitted, .submitted, .submitted])
    }

    func testCorrectedPageRangeIsIncludedOnNextPrintAttempt() async throws {
        let printSystem = PrintSystemStub()
        let model = makeModel(printSystem: printSystem, preparer: PrintPreparerStub())
        model.addFiles(urls: [
            try makePDF(named: "valid.pdf", pageCount: 2),
            try makePDF(named: "corrected.pdf", pageCount: 2)
        ])
        let correctedID = try XCTUnwrap(model.documents.last?.id)
        model.binding(for: correctedID)?.wrappedValue.startPage = 2
        model.binding(for: correctedID)?.wrappedValue.endPage = 1

        model.startPrinting()
        await waitUntil { !model.isPrinting }
        XCTAssertTrue(model.batches.isEmpty)
        model.binding(for: correctedID)?.wrappedValue.endPage = 2
        model.binding(for: correctedID)?.wrappedValue.startPage = 1

        model.startPrinting()
        await waitUntil { !model.isPrinting }

        XCTAssertEqual(printSystem.submittedFileNames, ["valid.pdf", "corrected.pdf"])
        XCTAssertEqual(model.batches.first?.documents.map(\.status), [.submitted, .submitted])
        XCTAssertTrue(model.documents.isEmpty)
    }

    func testRemovedDocumentDuringValidationDoesNotCreateFailedBatchEntry() async throws {
        let printSystem = PrintSystemStub()
        let model = makeModel(printSystem: printSystem, preparer: PrintPreparerStub())
        model.addFiles(urls: [
            try makePDF(named: "keep.pdf"),
            try makePDF(named: "removed.pdf")
        ])
        let removedID = try XCTUnwrap(model.documents.last?.id)

        model.startPrinting()
        model.removeDocument(id: removedID)
        await waitUntil { !model.isPrinting }

        XCTAssertEqual(printSystem.submittedFileNames, ["keep.pdf"])
        XCTAssertEqual(model.batches.flatMap(\.documents).map(\.fileName), ["keep.pdf"])
        XCTAssertEqual(model.batches.first?.documents.first?.status, .submitted)
    }

    func testChangedPDFWithSameModificationDateBlocksPrintSubmission() async throws {
        let printSystem = PrintSystemStub()
        let model = makeModel(printSystem: printSystem, preparer: PrintPreparerStub())
        let pdf = try makePDF(named: "changed-before-print.pdf", pageCount: 1)
        let originalDate = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: originalDate], ofItemAtPath: pdf.path)
        model.addFiles(urls: [pdf])
        let originalHash = try XCTUnwrap(model.documents.first?.sourceContentHash)

        _ = try makePDF(named: "changed-before-print.pdf", pageCount: 2)
        try FileManager.default.setAttributes([.modificationDate: originalDate], ofItemAtPath: pdf.path)
        model.startPrinting()
        await waitUntil { !model.isPrinting }

        XCTAssertTrue(model.batches.isEmpty)
        XCTAssertTrue(printSystem.submittedFileNames.isEmpty)
        XCTAssertEqual(model.documents.first?.sourceContentHash, originalHash)
        XCTAssertEqual(model.documents.first?.pageCount, 1)
        guard case .invalid(let message) = model.documents.first?.status else {
            return XCTFail("A changed source PDF must not be submitted with stale page metadata")
        }
        XCTAssertTrue(message.contains("发生变化"))
    }

    func testDroppingReplacementPDFRefreshesPageCountAndFingerprint() async throws {
        let model = makeModel(printSystem: PrintSystemStub(), preparer: PrintPreparerStub())
        let pdf = try makePDF(named: "replacement.pdf", pageCount: 1)
        model.addDroppedItems(urls: [pdf])
        await waitUntil { !model.isScanningDroppedItems }
        let originalHash = try XCTUnwrap(model.documents.first?.sourceContentHash)

        _ = try makePDF(named: "replacement.pdf", pageCount: 3)
        model.addDroppedItems(urls: [pdf])
        await waitUntil { !model.isScanningDroppedItems }

        XCTAssertEqual(model.documents.count, 1)
        XCTAssertEqual(model.documents.first?.pageCount, 3)
        XCTAssertEqual(model.documents.first?.endPage, 3)
        XCTAssertNotEqual(model.documents.first?.sourceContentHash, originalHash)
        XCTAssertEqual(model.documents.first?.status, .waiting)
    }

    func testDroppingFilesOnHomeOpensPageSetup() throws {
        let model = makeModel(printSystem: PrintSystemStub(), preparer: PrintPreparerStub())
        guard case .home = model.step else {
            return XCTFail("The app should start on the batch home")
        }

        model.addFiles(urls: [try makePDF(named: "dropped.pdf", pageCount: 2)])

        guard case .files = model.step else {
            return XCTFail("Dropping PDFs on the home should open page setup")
        }
        XCTAssertEqual(model.documents.count, 1)
        XCTAssertEqual(model.documents.first?.startPage, 1)
        XCTAssertEqual(model.documents.first?.endPage, 2)

        model.showHome()
        model.resumeDraft()
        guard case .files = model.step else {
            return XCTFail("A pending draft should be resumable from the home")
        }

        model.showHome()
        model.discardDraft()
        XCTAssertTrue(model.documents.isEmpty)
        guard case .home = model.step else {
            return XCTFail("Discarding a draft should keep the app on the home")
        }
    }

    func testDroppingFilesWithoutAvailablePrinterShowsAlertAndStaysOnHome() async throws {
        let model = makeModel(
            printSystem: PrintSystemStub(printers: []),
            preparer: PrintPreparerStub()
        )

        model.addDroppedItems(urls: [try makePDF(named: "no-printer.pdf")])
        await waitUntil { !model.isScanningDroppedItems }

        XCTAssertEqual(model.bannerMessage, "当前没有可用的打印机，请先添加或启用打印机。")
        XCTAssertTrue(model.documents.isEmpty)
        XCTAssertFalse(model.isScanningDroppedItems)
        guard case .home = model.step else {
            return XCTFail("Dropping files without an available printer should stay on the home page")
        }
    }

    func testAddingSameFileAcrossDropsDoesNotDuplicate() throws {
        let model = makeModel(printSystem: PrintSystemStub(), preparer: PrintPreparerStub())
        let pdf = try makePDF(named: "same-file.pdf")

        model.addFiles(urls: [pdf])
        model.addFiles(urls: [pdf])

        XCTAssertEqual(model.documents.count, 1)
        XCTAssertEqual(model.documents.first?.fileName, "same-file.pdf")
    }

    func testDroppingExistingFileReturnsToDraftWithoutAlert() async throws {
        let model = makeModel(printSystem: PrintSystemStub(), preparer: PrintPreparerStub())
        let pdf = try makePDF(named: "existing-draft.pdf")
        model.addDroppedItems(urls: [pdf])
        await waitUntil { !model.isScanningDroppedItems }
        let originalDocuments = model.documents
        model.showHome()

        model.addDroppedItems(urls: [pdf])
        await waitUntil { !model.isScanningDroppedItems }

        XCTAssertEqual(model.documents, originalDocuments)
        XCTAssertNil(model.bannerMessage)
        if case .files = model.step { } else {
            XCTFail("Dropping an existing file should reopen its current draft")
        }
    }

    func testDroppingDocumentWithInvalidPageRangePreservesDraft() async throws {
        let model = makeModel(printSystem: PrintSystemStub(), preparer: PrintPreparerStub())
        let pdf = try makePDF(named: "invalid-range-draft.pdf")
        model.addDroppedItems(urls: [pdf])
        await waitUntil { !model.isScanningDroppedItems }
        let documentID = try XCTUnwrap(model.documents.first?.id)
        model.binding(for: documentID)?.wrappedValue.endPage = 0
        model.binding(for: documentID)?.wrappedValue.outputOverrides = DocumentOutputOverrides(
            colorMode: .blackAndWhite,
            copies: 3,
            duplexMode: .doubleSidedLongEdge,
            paperID: "custom-paper",
            orientation: .landscape
        )
        let isValid = await model.validateDocumentsForPrinting()
        XCTAssertFalse(isValid)
        model.showHome()

        model.addDroppedItems(urls: [pdf])
        await waitUntil { !model.isScanningDroppedItems }

        let document = try XCTUnwrap(model.documents.first)
        XCTAssertEqual(model.documents.count, 1)
        XCTAssertEqual(document.id, documentID)
        XCTAssertEqual(document.endPage, 0)
        XCTAssertEqual(document.outputOverrides?.copies, 3)
        XCTAssertEqual(document.outputOverrides?.paperID, "custom-paper")
        if case .files = model.step { } else {
            XCTFail("Dropping an existing file should reopen its current draft")
        }
    }

    func testDroppingDirectoryImportsNestedPDFs() async throws {
        let folder = temporaryDirectory.appendingPathComponent("batch-folder", isDirectory: true)
        let nested = folder.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)

        let outerSource = try makePDF(named: "outer-source.pdf", pageCount: 2)
        let innerSource = try makePDF(named: "inner-source.pdf")
        try FileManager.default.moveItem(
            at: outerSource,
            to: folder.appendingPathComponent("outer.pdf")
        )
        try FileManager.default.moveItem(
            at: innerSource,
            to: nested.appendingPathComponent("inner.pdf")
        )
        try Data("not a pdf".utf8).write(to: folder.appendingPathComponent("notes.txt"))

        let model = makeModel(printSystem: PrintSystemStub(), preparer: PrintPreparerStub())
        model.addDroppedItems(urls: [folder])
        await waitUntil { !model.isScanningDroppedItems }

        XCTAssertEqual(model.documents.count, 2)
        XCTAssertEqual(Set(model.documents.map(\.fileName)), ["outer.pdf", "inner.pdf"])
        XCTAssertEqual(model.documents.first(where: { $0.fileName == "outer.pdf" })?.pageCount, 2)
        guard case .files = model.step else {
            return XCTFail("A scanned directory should open the files page")
        }
    }

    func testDroppingEmptyDirectoryShowsMessageAndStaysOnHome() async throws {
        let folder = temporaryDirectory.appendingPathComponent("empty-folder", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let model = makeModel(printSystem: PrintSystemStub(), preparer: PrintPreparerStub())
        model.addDroppedItems(urls: [folder])
        await waitUntil { !model.isScanningDroppedItems }

        XCTAssertTrue(model.documents.isEmpty)
        XCTAssertEqual(model.bannerMessage, "未在拖入的目录中找到支持的文件。")
        guard case .home = model.step else {
            return XCTFail("An empty scan should stay on the current home page")
        }
    }

    func testDocumentBindingStaysSafeAfterClearingFiles() throws {
        let model = makeModel(printSystem: PrintSystemStub(), preparer: PrintPreparerStub())
        model.addFiles(urls: [try makePDF(named: "clear-binding.pdf")])
        let id = try XCTUnwrap(model.documents.first?.id)
        let binding = try XCTUnwrap(model.binding(for: id))

        XCTAssertEqual(binding.wrappedValue.id, id)
        model.clearDocuments()
        XCTAssertTrue(model.documents.isEmpty)

        var staleValue = binding.wrappedValue
        staleValue.startPage = 1
        binding.wrappedValue = staleValue
        XCTAssertTrue(model.documents.isEmpty)
    }

    func testEndPageBeyondTotalBlocksPrintSubmission() async throws {
        let printSystem = PrintSystemStub()
        let model = makeModel(printSystem: printSystem, preparer: PrintPreparerStub())
        model.addFiles(urls: [try makePDF(named: "document.pdf", pageCount: 2)])
        let document = try XCTUnwrap(model.documents.first)
        let binding = try XCTUnwrap(model.binding(for: document.id))
        binding.wrappedValue.endPage = 3

        model.startPrinting()
        await waitUntil { !model.isPrinting }

        if case .files = model.step { } else {
            XCTFail("An end page beyond the PDF total must remain on the combined page")
        }
        guard case .invalid(let message) = model.documents[0].status else {
            return XCTFail("Expected an invalid document status")
        }
        XCTAssertTrue(message.contains("1-2"))
        XCTAssertTrue(printSystem.submittedFileNames.isEmpty)
        XCTAssertTrue(model.batches.isEmpty)
    }

    func testInvalidPageRangeBlocksPrintSubmission() async throws {
        let printSystem = PrintSystemStub()
        let model = makeModel(printSystem: printSystem, preparer: PrintPreparerStub())
        model.addFiles(urls: [try makePDF(named: "document.pdf")])
        guard let id = model.documents.first?.id, let binding = model.binding(for: id) else {
            return XCTFail("Missing imported document")
        }
        binding.wrappedValue.startPage = 5
        binding.wrappedValue.endPage = 3

        model.startPrinting()
        await waitUntil { !model.isPrinting }

        if case .files = model.step { } else {
            XCTFail("Invalid ranges must remain on the combined page")
        }
        guard case .invalid = model.documents[0].status else {
            return XCTFail("Expected an invalid document status")
        }
        XCTAssertTrue(printSystem.submittedFileNames.isEmpty)
        XCTAssertTrue(model.batches.isEmpty)
    }

    func testLegacyPartialOverridesKeepTheirResolutionAndDocumentsWithoutOverridesUseBatchDefaults() throws {
        let overridden = PrintableDocument(
            url: URL(fileURLWithPath: "/tmp/override.pdf"),
            pageCount: 1,
            startPage: 1,
            endPage: 1,
            status: .waiting,
            outputOverrides: DocumentOutputOverrides(colorMode: .color)
        )
        var defaults = BatchPrintSettings(
            colorMode: .blackAndWhite,
            copies: 1,
            duplexMode: .singleSided,
            paperID: "iso-a4",
            orientation: .automatic
        )

        var resolved = overridden.resolvedSettings(using: defaults)
        XCTAssertEqual(resolved.colorMode, .color)
        XCTAssertEqual(resolved.copies, 1)
        XCTAssertEqual(resolved.duplexMode, .singleSided)
        XCTAssertEqual(resolved.paperID, "iso-a4")
        XCTAssertEqual(resolved.orientation, .automatic)

        defaults.copies = 3
        defaults.duplexMode = .doubleSidedLongEdge
        resolved = overridden.resolvedSettings(using: defaults)
        XCTAssertEqual(resolved.colorMode, .color)
        XCTAssertEqual(resolved.copies, 3)
        XCTAssertEqual(resolved.duplexMode, .doubleSidedLongEdge)

        var restored = overridden
        restored.outputOverrides = nil
        XCTAssertEqual(restored.resolvedSettings(using: defaults), defaults)

        let decodedOverride = try JSONDecoder().decode(
            PrintableDocument.self,
            from: JSONEncoder().encode(overridden)
        )
        XCTAssertEqual(decodedOverride.outputOverrides, overridden.outputOverrides)
        XCTAssertEqual(decodedOverride.resolvedSettings(using: defaults).colorMode, .color)

        let legacyDocument = PrintableDocument(
            url: URL(fileURLWithPath: "/tmp/legacy.pdf"),
            pageCount: 1,
            startPage: 1,
            endPage: 1,
            status: .waiting
        )
        let decodedLegacy = try JSONDecoder().decode(
            PrintableDocument.self,
            from: JSONEncoder().encode(legacyDocument)
        )
        XCTAssertNil(decodedLegacy.outputOverrides)
        XCTAssertEqual(decodedLegacy.resolvedSettings(using: defaults), defaults)
    }

    func testCustomOutputToggleCopiesAndFreezesAllBatchDefaultsUntilDisabled() {
        var document = PrintableDocument(
            url: URL(fileURLWithPath: "/tmp/custom.pdf"),
            pageCount: 8,
            startPage: 2,
            endPage: 6,
            status: .waiting
        )
        let initialDefaults = BatchPrintSettings(
            colorMode: .blackAndWhite,
            copies: 1,
            duplexMode: .singleSided,
            paperID: "iso-a4",
            orientation: .automatic
        )

        document.setCustomOutputEnabled(true, using: initialDefaults)
        let changedDefaults = BatchPrintSettings(
            colorMode: .color,
            copies: 4,
            duplexMode: .doubleSidedLongEdge,
            paperID: "iso-a3",
            orientation: .landscape
        )
        XCTAssertEqual(document.resolvedSettings(using: changedDefaults).colorMode, .blackAndWhite)
        XCTAssertEqual(document.resolvedSettings(using: changedDefaults).copies, 1)
        XCTAssertEqual(document.resolvedSettings(using: changedDefaults).duplexMode, .singleSided)
        XCTAssertEqual(document.resolvedSettings(using: changedDefaults).paperID, "iso-a4")
        XCTAssertEqual(document.resolvedSettings(using: changedDefaults).orientation, .automatic)
        XCTAssertEqual(document.startPage, 2)
        XCTAssertEqual(document.endPage, 6)

        document.setCustomOutputEnabled(false, using: initialDefaults)
        XCTAssertNil(document.outputOverrides)
        XCTAssertEqual(document.resolvedSettings(using: changedDefaults), changedDefaults)
        XCTAssertEqual(document.startPage, 2)
        XCTAssertEqual(document.endPage, 6)
    }

    func testEachDocumentSubmitsItsOwnResolvedSettingsInListOrder() async throws {
        let printSystem = PrintSystemStub()
        let preparer = PrintPreparerStub()
        let model = makeModel(printSystem: printSystem, preparer: preparer)
        model.settings = BatchPrintSettings(
            printerID: "test-printer",
            colorMode: .blackAndWhite,
            copies: 2,
            duplexMode: .doubleSidedLongEdge,
            paperID: "iso-a4",
            orientation: .automatic,
            advancedOptions: ["InputSlot": "2Tray"]
        )
        model.addFiles(urls: [
            try makePDF(named: "first.pdf"),
            try makePDF(named: "second.pdf")
        ])
        let firstID = try XCTUnwrap(model.documents.first?.id)
        let secondID = try XCTUnwrap(model.documents.last?.id)
        model.binding(for: firstID)?.wrappedValue.outputOverrides = DocumentOutputOverrides(
            colorMode: .color,
            copies: 3,
            duplexMode: .singleSided,
            paperID: "iso-a3",
            orientation: .landscape
        )
        model.binding(for: secondID)?.wrappedValue.setCustomOutputEnabled(false, using: model.settings)

        model.startPrinting()
        await waitUntil { !model.isPrinting }

        XCTAssertEqual(printSystem.submittedFileNames, ["first.pdf", "second.pdf"])
        XCTAssertEqual(preparer.grayscaleValues, [false, true])
        let submittedSettings = printSystem.submittedSettings
        XCTAssertEqual(submittedSettings.count, 2)
        XCTAssertEqual(submittedSettings[0].colorMode, .color)
        XCTAssertEqual(submittedSettings[0].copies, 3)
        XCTAssertEqual(submittedSettings[0].duplexMode, .singleSided)
        XCTAssertEqual(submittedSettings[0].paperID, "iso-a3")
        XCTAssertEqual(submittedSettings[0].orientation, .landscape)
        XCTAssertEqual(submittedSettings[1].colorMode, .blackAndWhite)
        XCTAssertEqual(submittedSettings[1].copies, 2)
        XCTAssertEqual(submittedSettings[1].duplexMode, .doubleSidedLongEdge)
        XCTAssertEqual(submittedSettings[1].paperID, "iso-a4")
        XCTAssertEqual(submittedSettings[1].orientation, .automatic)
        XCTAssertEqual(submittedSettings.map(\.printerID), ["test-printer", "test-printer"])
        XCTAssertEqual(submittedSettings.map(\.advancedOptions), [["InputSlot": "2Tray"], ["InputSlot": "2Tray"]])
        let batch = try XCTUnwrap(model.batches.first)
        XCTAssertEqual(batch.settings, model.settings)
        XCTAssertNotNil(batch.documents[0].outputOverrides)
        XCTAssertNil(batch.documents[1].outputOverrides)
    }

    func testSubmittedBatchesRemainIndependentlyOnHomeAndCanBeDeleted() async throws {
        let printSystem = PrintSystemStub()
        let model = makeModel(printSystem: printSystem, preparer: PrintPreparerStub())

        model.addFiles(urls: [try makePDF(named: "first.pdf")])
        model.startPrinting()
        await waitUntil { !model.isPrinting }
        let firstBatchID = try XCTUnwrap(model.batches.first?.id)
        model.addFiles(urls: [try makePDF(named: "second.pdf")])
        model.startPrinting()
        await waitUntil { !model.isPrinting }

        if case .home = model.step { } else {
            XCTFail("Submitting a batch should return to the batch history home")
        }
        XCTAssertEqual(model.batches.count, 2)
        XCTAssertEqual(Set(model.batches.flatMap(\.documents).map(\.fileName)), ["first.pdf", "second.pdf"])
        XCTAssertEqual(Set(printSystem.recordedTrackingNames).count, 2)

        let submissionCount = printSystem.submittedFileNames.count
        model.deleteBatch(id: firstBatchID)

        XCTAssertEqual(model.batches.count, 1)
        XCTAssertEqual(model.batches.first?.documents.first?.fileName, "second.pdf")
        XCTAssertEqual(printSystem.submittedFileNames.count, submissionCount)
    }

    func testReprintCreatesNewBatchWithOriginalRangesAndOutputSettings() async throws {
        let printSystem = PrintSystemStub(advancedOptions: [
            makeAdvancedOption(keyword: "InputSlot", values: ["1Tray", "2Tray"])
        ])
        let preparer = PrintPreparerStub()
        let model = makeModel(printSystem: printSystem, preparer: preparer)
        model.settings = BatchPrintSettings(
            printerID: "test-printer",
            colorMode: .blackAndWhite,
            copies: 2,
            duplexMode: .doubleSidedLongEdge,
            paperID: "iso-a4",
            orientation: .automatic,
            advancedOptions: ["InputSlot": "2Tray"]
        )
        let expectedSettings = model.settings
        model.addFiles(urls: [try makePDF(named: "reprint.pdf", pageCount: 2)])
        let documentID = try XCTUnwrap(model.documents.first?.id)
        model.binding(for: documentID)?.wrappedValue.startPage = 2
        model.binding(for: documentID)?.wrappedValue.endPage = 2
        model.binding(for: documentID)?.wrappedValue.outputOverrides = DocumentOutputOverrides(
            colorMode: .color,
            copies: 3,
            duplexMode: .singleSided,
            paperID: "iso-a4",
            orientation: .landscape
        )
        model.startPrinting()
        await waitUntil { !model.isPrinting }
        let originalID = try XCTUnwrap(model.batches.first?.id)
        let originalTrackingName = try XCTUnwrap(model.batches.first?.documents.first?.trackingName)

        model.reprintBatch(batchID: originalID)
        await waitUntil { !model.isPrinting }

        XCTAssertEqual(model.batches.count, 2)
        let reprint = try XCTUnwrap(model.batches.first)
        let original = try XCTUnwrap(model.batches.first { $0.id == originalID })
        XCTAssertNotEqual(reprint.id, originalID)
        XCTAssertEqual(reprint.settings, expectedSettings)
        XCTAssertEqual(reprint.documents.first?.startPage, 2)
        XCTAssertEqual(reprint.documents.first?.endPage, 2)
        XCTAssertEqual(reprint.documents.first?.outputOverrides, original.documents.first?.outputOverrides)
        XCTAssertEqual(reprint.documents.first?.status, .submitted)
        XCTAssertEqual(original.documents.first?.status, .submitted)
        XCTAssertEqual(original.documents.first?.trackingName, originalTrackingName)
        XCTAssertNotEqual(reprint.documents.first?.trackingName, originalTrackingName)
        XCTAssertEqual(printSystem.submittedFileNames, ["reprint.pdf", "reprint.pdf"])
        XCTAssertEqual(preparer.grayscaleValues, [false, false])
    }

    func testReprintChangedPDFUsesSubmittedSnapshot() async throws {
        let printSystem = PrintSystemStub()
        let preparer = PrintPreparerStub()
        let model = makeModel(printSystem: printSystem, preparer: preparer)
        let sourceURL = try makePDF(named: "changed-reprint.pdf", pageCount: 2)
        model.addFiles(urls: [sourceURL])
        model.startPrinting()
        await waitUntil { !model.isPrinting }
        let originalID = try XCTUnwrap(model.batches.first?.id)
        let originalBytes = try XCTUnwrap(preparer.preparedData.first)
        _ = try makePDF(named: "changed-reprint.pdf", pageCount: 5)

        model.reprintBatch(batchID: originalID)
        await waitUntil { !model.isPrinting }

        XCTAssertEqual(preparer.preparedData.count, 2)
        XCTAssertEqual(preparer.preparedData.last, originalBytes)
        XCTAssertEqual(printSystem.submittedFileNames, ["changed-reprint.pdf", "changed-reprint.pdf"])
    }

    func testRetryChangedPDFUsesSubmittedSnapshot() async throws {
        let printSystem = PrintSystemStub()
        printSystem.failingFileName = "changed-retry.pdf"
        let preparer = PrintPreparerStub()
        let model = makeModel(printSystem: printSystem, preparer: preparer)
        let sourceURL = try makePDF(named: "changed-retry.pdf", pageCount: 2)
        model.addFiles(urls: [sourceURL])
        model.startPrinting()
        await waitUntil { !model.isPrinting }
        let originalBytes = try XCTUnwrap(preparer.preparedData.first)
        _ = try makePDF(named: "changed-retry.pdf", pageCount: 5)
        printSystem.failingFileName = nil

        model.retryFailedDocuments()
        await waitUntil { !model.isPrinting }

        XCTAssertEqual(preparer.preparedData.count, 2)
        XCTAssertEqual(preparer.preparedData.last, originalBytes)
        XCTAssertEqual(model.batches.first?.documents.first?.status, .submitted)
    }

    func testReprintMissingSourceDoesNotCreateBatchOrSubmit() async throws {
        let printSystem = PrintSystemStub()
        let model = makeModel(printSystem: printSystem, preparer: PrintPreparerStub())
        let sourceURL = try makePDF(named: "missing-reprint.pdf")
        model.addFiles(urls: [sourceURL])
        model.startPrinting()
        await waitUntil { !model.isPrinting }
        let originalID = try XCTUnwrap(model.batches.first?.id)
        try FileManager.default.removeItem(at: sourceURL)
        let submissionCount = printSystem.submittedFileNames.count

        model.reprintBatch(batchID: originalID)

        XCTAssertFalse(model.isPrinting)
        XCTAssertEqual(model.batches.count, 1)
        XCTAssertEqual(printSystem.submittedFileNames.count, submissionCount)
        XCTAssertEqual(model.bannerMessage, "无法重新打印，以下文件不存在或已移动：missing-reprint.pdf。请重新添加文件。")
    }

    func testLegacyPDFWithoutSnapshotCannotBeRetriedOrReprinted() async throws {
        let sourceURL = try makePDF(named: "legacy.pdf")
        let document = PrintableDocument(
            url: sourceURL,
            pageCount: 1,
            startPage: 1,
            endPage: 1,
            status: .failed("旧任务失败")
        )
        let batchID = UUID()
        let store = BatchHistoryStore(fileURL: temporaryDirectory.appendingPathComponent("legacy.json"))
        try store.save([
            PrintBatch(
                id: batchID,
                printerName: "Test Printer",
                settings: BatchPrintSettings(printerID: "test-printer"),
                documents: [document]
            )
        ])
        let printSystem = PrintSystemStub()
        let model = makeModel(
            printSystem: printSystem,
            preparer: PrintPreparerStub(),
            historyStore: store
        )

        model.retryFailedDocuments(batchID: batchID)
        XCTAssertTrue(model.bannerMessage?.contains("没有批次快照") == true)
        model.reprintBatch(batchID: batchID)

        XCTAssertFalse(model.isPrinting)
        XCTAssertEqual(model.batches.count, 1)
        XCTAssertTrue(printSystem.submittedFileNames.isEmpty)
        XCTAssertTrue(model.bannerMessage?.contains("没有批次快照") == true)
    }

    func testReprintCopiesConvertedPDFSoDeletingOldBatchKeepsNewSource() async throws {
        let originalURL = temporaryDirectory.appendingPathComponent("reprint.docx")
        let convertedURL = temporaryDirectory.appendingPathComponent("old-reprint.pdf")
        try Data("original".utf8).write(to: originalURL)
        try Data("converted".utf8).write(to: convertedURL)
        let document = PrintableDocument(
            url: originalURL,
            pageCount: 1,
            startPage: 1,
            endPage: 1,
            status: .submitted,
            trackingName: "old-tracking",
            jobID: 7,
            queueState: .completed,
            trackingStartedAt: Date(),
            convertedPDFURL: convertedURL
        )
        let originalID = UUID()
        let store = BatchHistoryStore(fileURL: temporaryDirectory.appendingPathComponent("reprint.json"))
        try store.save([
            PrintBatch(
                id: originalID,
                printerName: "Test Printer",
                settings: BatchPrintSettings(printerID: "test-printer"),
                documents: [document]
            )
        ])
        let printSystem = PrintSystemStub()
        let model = makeModel(
            printSystem: printSystem,
            preparer: PrintPreparerStub(),
            historyStore: store
        )

        model.reprintBatch(batchID: originalID)
        await waitUntil { !model.isPrinting }

        let newConvertedURL = try XCTUnwrap(model.batches.first?.documents.first?.convertedPDFURL)
        XCTAssertNotEqual(newConvertedURL, convertedURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: convertedURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: newConvertedURL.path))

        model.deleteBatch(id: originalID)

        XCTAssertFalse(FileManager.default.fileExists(atPath: convertedURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: newConvertedURL.path))
        XCTAssertEqual(printSystem.submittedFileNames, ["reprint.docx"])
    }

    func testQueueTrackingStoresJobIDAndTerminalState() async throws {
        let tracker = PrintJobTrackerStub(state: .completed, jobID: 42)
        let model = makeModel(
            printSystem: PrintSystemStub(),
            preparer: PrintPreparerStub(),
            jobTracker: tracker
        )
        model.addFiles(urls: [try makePDF(named: "tracked.pdf")])

        model.startPrinting()
        await waitUntil { !model.isPrinting }
        await waitUntil {
            let document = model.batches.first?.documents.first
            return document?.jobID == 42 && document?.queueState == .completed
        }

        let document = try XCTUnwrap(model.batches.first?.documents.first)
        XCTAssertEqual(document.jobID, 42)
        XCTAssertEqual(document.queueState, .completed)
        XCTAssertFalse(model.hasJobsToRefresh)
    }

    func testHistoryPersistsAcrossLaunchesAndDeletionStopsOnlyTracking() throws {
        let historyURL = temporaryDirectory.appendingPathComponent("batches.json")
        let store = BatchHistoryStore(fileURL: historyURL)
        let batchID = UUID()
        let active = PrintableDocument(
            url: temporaryDirectory.appendingPathComponent("active.pdf"),
            pageCount: 2,
            startPage: 1,
            endPage: 2,
            status: .submitted,
            trackingName: "unique-tracking-name",
            queueState: .pending,
            trackingStartedAt: Date()
        )
        let unfinished = PrintableDocument(
            url: temporaryDirectory.appendingPathComponent("unfinished.pdf"),
            pageCount: 1,
            startPage: 1,
            endPage: 1,
            status: .submitting
        )
        let batch = PrintBatch(
            id: batchID,
            createdAt: Date().addingTimeInterval(-60),
            printerName: "Test Printer",
            settings: BatchPrintSettings(),
            documents: [active, unfinished]
        )
        try store.save([batch])

        let restored = makeModel(
            printSystem: PrintSystemStub(),
            preparer: PrintPreparerStub(),
            historyStore: store
        )
        if case .home = restored.step { } else {
            XCTFail("The app should open on batch history")
        }
        XCTAssertEqual(restored.batches.first?.documents.first?.queueState, .pending)
        XCTAssertEqual(restored.batches.first?.documents.last?.status, .cancelled)
        let restoredCreatedAt = try XCTUnwrap(try store.load().first?.createdAt)
        XCTAssertEqual(restoredCreatedAt.timeIntervalSince1970, batch.createdAt.timeIntervalSince1970, accuracy: 1)

        restored.deleteBatch(id: batchID)
        let afterDeletion = makeModel(
            printSystem: PrintSystemStub(),
            preparer: PrintPreparerStub(),
            historyStore: store
        )
        XCTAssertTrue(afterDeletion.batches.isEmpty)
    }

    func testClearBatchHistoryPersistsAndOnlyDeletesConvertedFiles() throws {
        let originalURL = temporaryDirectory.appendingPathComponent("original.docx")
        let convertedURL = temporaryDirectory.appendingPathComponent("converted.pdf")
        try Data("original".utf8).write(to: originalURL)
        try Data("converted".utf8).write(to: convertedURL)
        let store = BatchHistoryStore(fileURL: temporaryDirectory.appendingPathComponent("clear-history.json"))
        try store.save([
            PrintBatch(
                printerName: "Test Printer",
                settings: BatchPrintSettings(printerID: "test-printer"),
                documents: [
                    PrintableDocument(
                        url: originalURL,
                        pageCount: 1,
                        startPage: 1,
                        endPage: 1,
                        status: .submitted,
                        convertedPDFURL: convertedURL
                    )
                ]
            )
        ])
        let model = makeModel(
            printSystem: PrintSystemStub(),
            preparer: PrintPreparerStub(),
            historyStore: store
        )

        model.clearBatchHistory()

        XCTAssertTrue(model.batches.isEmpty)
        XCTAssertTrue(try store.load().isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: originalURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: convertedURL.path))
    }

    func testHistoryPrunesBatchesOlderThanRetentionWindow() throws {
        let store = BatchHistoryStore(fileURL: temporaryDirectory.appendingPathComponent("retention.json"))
        let oldBatch = PrintBatch(
            createdAt: Date().addingTimeInterval(-8 * 24 * 60 * 60),
            printerName: "Old Printer",
            settings: BatchPrintSettings(),
            documents: []
        )
        let recentBatch = PrintBatch(
            createdAt: Date().addingTimeInterval(-24 * 60 * 60),
            printerName: "Recent Printer",
            settings: BatchPrintSettings(),
            documents: []
        )
        try store.save([oldBatch, recentBatch])

        let model = makeModel(
            printSystem: PrintSystemStub(),
            preparer: PrintPreparerStub(),
            historyStore: store
        )

        XCTAssertEqual(model.batches.map(\.printerName), ["Recent Printer"])
        XCTAssertEqual(try store.load().map(\.printerName), ["Recent Printer"])
    }

    func testBatchSelectedPageCountSumsRangesWithoutMultiplyingCopies() {
        let documents = [
            PrintableDocument(
                url: URL(fileURLWithPath: "/tmp/range.pdf"),
                pageCount: 5,
                startPage: 1,
                endPage: 2,
                status: .waiting
            ),
            PrintableDocument(
                url: URL(fileURLWithPath: "/tmp/single.pdf"),
                pageCount: 10,
                startPage: 4,
                endPage: 4,
                status: .waiting
            ),
            PrintableDocument(
                url: URL(fileURLWithPath: "/tmp/invalid.pdf"),
                pageCount: 0,
                startPage: 1,
                endPage: 0,
                status: .invalid("不可打印")
            )
        ]
        let batch = PrintBatch(
            printerName: "Test",
            settings: BatchPrintSettings(copies: 3),
            documents: documents
        )

        XCTAssertEqual(batch.documents.count, 3)
        XCTAssertEqual(batch.selectedPageCount, 3)
        XCTAssertEqual(batch.totalCopies, 6)
        XCTAssertEqual(batch.settings.copies, 3)
    }

    func testBatchIsFinishedOnlyWhenNoSubmissionsOrQueueStatesRemainActive() {
        let model = makeModel(printSystem: PrintSystemStub(), preparer: PrintPreparerStub())
        let pendingDocument = PrintableDocument(
            url: URL(fileURLWithPath: "/tmp/pending.pdf"),
            pageCount: 1,
            startPage: 1,
            endPage: 1,
            status: .submitted,
            queueState: .pending
        )
        let completedDocument = PrintableDocument(
            url: URL(fileURLWithPath: "/tmp/completed.pdf"),
            pageCount: 1,
            startPage: 1,
            endPage: 1,
            status: .submitted,
            queueState: .completed
        )
        let untrackedDocument = PrintableDocument(
            url: URL(fileURLWithPath: "/tmp/untracked.pdf"),
            pageCount: 1,
            startPage: 1,
            endPage: 1,
            status: .submitted,
            queueState: .unavailable("找不到任务")
        )

        let activeBatch = PrintBatch(
            printerName: "Test",
            settings: BatchPrintSettings(),
            documents: [pendingDocument]
        )
        let finishedBatch = PrintBatch(
            printerName: "Test",
            settings: BatchPrintSettings(),
            documents: [completedDocument]
        )
        let untrackedBatch = PrintBatch(
            printerName: "Test",
            settings: BatchPrintSettings(),
            documents: [untrackedDocument]
        )

        XCTAssertFalse(model.isBatchFinished(activeBatch))
        XCTAssertTrue(model.isBatchFinished(finishedBatch))
        XCTAssertFalse(model.isBatchFinished(untrackedBatch))
    }

    func testMissingJobStopsEndlessLocatingAfterTrackingWindow() async throws {
        let historyURL = temporaryDirectory.appendingPathComponent("missing-job.json")
        let store = BatchHistoryStore(fileURL: historyURL)
        let document = PrintableDocument(
            url: temporaryDirectory.appendingPathComponent("missing.pdf"),
            pageCount: 1,
            startPage: 1,
            endPage: 1,
            status: .submitted,
            trackingName: "missing-tracking-name",
            queueState: .locating,
            trackingStartedAt: Date().addingTimeInterval(-31)
        )
        try store.save([
            PrintBatch(
                printerName: "Test Printer",
                settings: BatchPrintSettings(printerID: "test-printer"),
                documents: [document]
            )
        ])
        let model = makeModel(
            printSystem: PrintSystemStub(),
            preparer: PrintPreparerStub(),
            historyStore: store,
            jobTracker: PrintJobTrackerStub(state: nil, jobID: 0)
        )

        await waitUntil {
            guard case .unavailable = model.batches.first?.documents.first?.queueState else { return false }
            return true
        }
        XCTAssertFalse(model.hasJobsToRefresh)
    }

    func testPrinterSummaryCountsOnlyReachablePrintersAsAvailable() {
        let printers = [
            SystemPrinter(id: "healthy", name: "Healthy", isDefault: true, state: .idle, papers: [], health: .healthy, networkStatus: .reachable(latencyMilliseconds: 10)),
            SystemPrinter(id: "warning", name: "Warning", isDefault: false, state: .idle, papers: [], health: .warning, networkStatus: .reachable(latencyMilliseconds: 12)),
            SystemPrinter(id: "failed", name: "Failed", isDefault: false, state: .idle, papers: [], health: .healthy, networkStatus: .failed("连接超时")),
            SystemPrinter(id: "not-tested", name: "Not Tested", isDefault: false, state: .idle, papers: [], health: .healthy),
            SystemPrinter(id: "unhealthy", name: "Unhealthy", isDefault: false, state: .stopped, papers: [], health: .unhealthy, networkStatus: .reachable(latencyMilliseconds: 10)),
            SystemPrinter(id: "unavailable", name: "Unavailable", isDefault: false, state: .unavailable, papers: [], health: .unavailable, networkStatus: .reachable(latencyMilliseconds: 10))
        ]
        let model = makeModel(
            printSystem: PrintSystemStub(printers: printers),
            preparer: PrintPreparerStub()
        )

        XCTAssertEqual(model.printerSummary, .init(total: 6, available: 2))
    }

    func testUnhealthyDefaultPrinterShowsWarningAndAllowsPrintPreparation() async throws {
        let printer = SystemPrinter(
            id: "unhealthy",
            name: "Paused Printer",
            isDefault: true,
            state: .stopped,
            papers: [],
            health: .unhealthy,
            healthDetails: ["打印队列已暂停"]
        )
        let model = makeModel(
            printSystem: PrintSystemStub(printers: [printer]),
            preparer: PrintPreparerStub()
        )
        model.addFiles(urls: [try makePDF(named: "unhealthy-printer.pdf")])

        XCTAssertEqual(model.settings.printerID, "unhealthy")
        XCTAssertEqual(model.selectedPrinterHealthWarning, "当前打印机：打印队列已暂停")
        let canPrint = await model.prepareForPrinting()
        XCTAssertTrue(canPrint)
        XCTAssertNil(model.bannerMessage)
    }

    func testSelectingPrinterResetsPaperWithoutDisablingCustomOutput() throws {
        let first = SystemPrinter(id: "first", name: "First", isDefault: true, state: .idle, papers: [], health: .healthy)
        let second = SystemPrinter(id: "second", name: "Second", isDefault: false, state: .idle, papers: [], health: .healthy)
        let model = makeModel(
            printSystem: PrintSystemStub(printers: [first, second]),
            preparer: PrintPreparerStub()
        )
        model.settings.paperID = "first-a4"
        model.addFiles(urls: [try makePDF(named: "paper.pdf")])
        let id = try XCTUnwrap(model.documents.first?.id)
        model.binding(for: id)?.wrappedValue.outputOverrides = DocumentOutputOverrides(
            colorMode: .color,
            copies: 3,
            duplexMode: .doubleSidedLongEdge,
            paperID: "first-letter",
            orientation: .landscape
        )

        model.selectPrinter(id: "second")

        let document = try XCTUnwrap(model.documents.first)
        XCTAssertEqual(model.settings.paperID, "")
        XCTAssertEqual(document.outputOverrides?.colorMode, .color)
        XCTAssertEqual(document.outputOverrides?.copies, 3)
        XCTAssertEqual(document.outputOverrides?.duplexMode, .doubleSidedLongEdge)
        XCTAssertEqual(document.outputOverrides?.paperID, "")
        XCTAssertEqual(document.outputOverrides?.orientation, .landscape)
    }

    func testSelectingPrinterReloadsAdvancedOptionsAndClearsOverrides() {
        let first = SystemPrinter(id: "first", name: "First", isDefault: true, state: .idle, papers: [], health: .healthy)
        let second = SystemPrinter(id: "second", name: "Second", isDefault: false, state: .idle, papers: [], health: .healthy)
        let option = PrinterAdvancedOption(
            keyword: "InputSlot",
            title: "Input Slot",
            group: "General",
            choices: [
                PrinterAdvancedChoice(value: "1Tray", title: "Tray 1"),
                PrinterAdvancedChoice(value: "2Tray", title: "Tray 2")
            ],
            defaultValue: "1Tray"
        )
        let model = makeModel(
            printSystem: PrintSystemStub(printers: [first, second], advancedOptions: [option]),
            preparer: PrintPreparerStub()
        )

        XCTAssertEqual(model.advancedOptions, [option])
        model.settings.advancedOptions = ["InputSlot": "2Tray"]
        model.selectPrinter(id: "second")

        XCTAssertEqual(model.settings.printerID, "second")
        XCTAssertTrue(model.settings.advancedOptions.isEmpty)
        XCTAssertEqual(model.advancedOptions, [option])

        model.settings.advancedOptions = ["InputSlot": "2Tray", "Unknown": "value"]
        model.refreshPrinters()

        XCTAssertEqual(model.settings.advancedOptions, ["InputSlot": "2Tray"])

        model.settings.advancedOptions = ["InputSlot": "MissingTray", "Unknown": "value"]
        model.refreshPrinters()

        XCTAssertTrue(model.settings.advancedOptions.isEmpty)
    }

    func testAdvancedOptionsReadFailurePreservesCurrentSelection() {
        let printSystem = PrintSystemStub(advancedOptions: [
            makeAdvancedOption(keyword: "InputSlot", values: ["1Tray", "2Tray"])
        ])
        let model = makeModel(printSystem: printSystem, preparer: PrintPreparerStub())
        model.settings.advancedOptions = ["InputSlot": "2Tray"]
        printSystem.advancedOptionsReadError = PrintSystemError.operationFailed("读取 PPD", status: -1)

        model.refreshPrinters()

        XCTAssertEqual(model.settings.advancedOptions, ["InputSlot": "2Tray"])
        XCTAssertTrue(model.advancedOptions.isEmpty)
        XCTAssertNotNil(model.advancedOptionsError)
    }

    func testCheckingPrintersUpdatesNetworkReachability() async throws {
        let probe = PrinterConnectivityProbeStub(status: .reachable(latencyMilliseconds: 18))
        let model = makeModel(
            printSystem: PrintSystemStub(),
            preparer: PrintPreparerStub(),
            connectivityProbe: probe
        )

        XCTAssertEqual(model.printerSummary.available, 0)
        await model.checkPrinters()

        XCTAssertEqual(model.printerSummary.available, 1)
        XCTAssertEqual(model.printers.first?.networkStatus, .reachable(latencyMilliseconds: 18))
        XCTAssertEqual(probe.deviceURIs, ["lpd://test.local/"])
        XCTAssertNotNil(model.lastPrinterCheck)
        XCTAssertFalse(model.isCheckingPrinters)
    }

    func testRefreshingPrintersPreservesNetworkReachability() async throws {
        let model = makeModel(
            printSystem: PrintSystemStub(),
            preparer: PrintPreparerStub(),
            connectivityProbe: PrinterConnectivityProbeStub(status: .reachable(latencyMilliseconds: 18))
        )
        await model.checkPrinters()
        XCTAssertEqual(model.printerSummary.available, 1)

        model.refreshPrinters()

        XCTAssertEqual(model.printers.first?.networkStatus, .reachable(latencyMilliseconds: 18))
        XCTAssertEqual(model.printerSummary.available, 1)
    }

    private func makeModel(
        printSystem: PrintSystem,
        preparer: PrintPreparing?,
        historyStore: BatchHistoryStore? = nil,
        jobTracker: (any PrintJobTracking)? = nil,
        connectivityProbe: (any PrinterConnectivityProbing)? = nil
    ) -> BatchPrintViewModel {
        BatchPrintViewModel(
            importer: DocumentImporter(
                conversionStore: ConvertedDocumentStore(
                    directoryURL: temporaryDirectory.appendingPathComponent("ConvertedDocuments", isDirectory: true)
                )
            ),
            printSystem: printSystem,
            preparer: preparer,
            historyStore: historyStore,
            jobTracker: jobTracker,
            connectivityProbe: connectivityProbe
        )
    }

    private func makeAdvancedOption(keyword: String, values: [String]) -> PrinterAdvancedOption {
        PrinterAdvancedOption(
            keyword: keyword,
            title: keyword,
            group: "General",
            choices: values.map { PrinterAdvancedChoice(value: $0, title: $0) },
            defaultValue: values.first
        )
    }

    private func waitUntil(
        timeout: TimeInterval = 5,
        condition: @escaping @MainActor () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(condition(), "Timed out waiting for batch state")
    }

    private func makePDF(named name: String, pageCount: Int = 1) throws -> URL {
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
}

nonisolated private final class PrintPreparerStub: PrintPreparing, @unchecked Sendable {
    private let delay: TimeInterval
    private let lock = NSLock()
    private var recordedGrayscaleValues: [Bool] = []
    private var recordedPreparedData: [Data] = []

    init(delay: TimeInterval = 0) {
        self.delay = delay
    }

    var grayscaleValues: [Bool] {
        lock.lock()
        defer { lock.unlock() }
        return recordedGrayscaleValues
    }

    var preparedData: [Data] {
        lock.lock()
        defer { lock.unlock() }
        return recordedPreparedData
    }

    func prepare(document: PrintableDocument, grayscale: Bool) throws -> URL {
        let data = try Data(contentsOf: document.printablePDFURL)
        lock.lock()
        recordedGrayscaleValues.append(grayscale)
        recordedPreparedData.append(data)
        lock.unlock()
        if delay > 0 { Thread.sleep(forTimeInterval: delay) }
        return document.url
    }
}

nonisolated private final class PrintJobTrackerStub: PrintJobTracking, @unchecked Sendable {
    private let lock = NSLock()
    private let state: PrintJobQueueState?
    private let jobID: Int

    init(state: PrintJobQueueState?, jobID: Int) {
        self.state = state
        self.jobID = jobID
    }

    func findJob(printerID: String, trackingName: String, jobID: Int?) throws -> TrackedPrintJob? {
        lock.lock()
        defer { lock.unlock() }
        return state.map { TrackedPrintJob(id: self.jobID, state: $0) }
    }
}

nonisolated private final class PrinterConnectivityProbeStub: PrinterConnectivityProbing, @unchecked Sendable {
    private let lock = NSLock()
    private let status: PrinterNetworkStatus
    private var recordedURIs: [String] = []

    init(status: PrinterNetworkStatus) {
        self.status = status
    }

    var deviceURIs: [String] {
        lock.lock()
        defer { lock.unlock() }
        return recordedURIs
    }

    func probe(deviceURI: String) async -> PrinterNetworkStatus {
        record(deviceURI)
        return status
    }

    private func record(_ deviceURI: String) {
        lock.lock()
        recordedURIs.append(deviceURI)
        lock.unlock()
    }
}

nonisolated private final class PrintSystemStub: PrintSystem, @unchecked Sendable {
    private let lock = NSLock()
    private let printerList: [SystemPrinter]
    private var driverAdvancedOptions: [PrinterAdvancedOption]
    private var driverAdvancedOptionsError: Error?
    private var submittedNames: [String] = []
    private var recordedSettings: [BatchPrintSettings] = []
    private var trackingNames: [String] = []
    private var fileNameToFail: String?

    init(
        printers: [SystemPrinter]? = nil,
        advancedOptions: [PrinterAdvancedOption] = []
    ) {
        printerList = printers ?? [
            SystemPrinter(
                id: "test-printer",
                name: "Test Printer",
                isDefault: true,
                state: .idle,
                papers: [],
                health: .healthy,
                healthDetails: ["队列空闲"],
                deviceURI: "lpd://test.local/"
            )
        ]
        driverAdvancedOptions = advancedOptions
    }

    var advancedOptions: [PrinterAdvancedOption] {
        get {
            lock.lock()
            defer { lock.unlock() }
            return driverAdvancedOptions
        }
        set {
            lock.lock()
            driverAdvancedOptions = newValue
            lock.unlock()
        }
    }

    var advancedOptionsReadError: Error? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return driverAdvancedOptionsError
        }
        set {
            lock.lock()
            driverAdvancedOptionsError = newValue
            lock.unlock()
        }
    }

    var failingFileName: String? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return fileNameToFail
        }
        set {
            lock.lock()
            fileNameToFail = newValue
            lock.unlock()
        }
    }

    func listPrinters() throws -> [SystemPrinter] {
        printerList
    }

    func advancedOptions(for printerID: String) throws -> [PrinterAdvancedOption] {
        lock.lock()
        defer { lock.unlock() }
        if let driverAdvancedOptionsError {
            throw driverAdvancedOptionsError
        }
        return driverAdvancedOptions
    }

    func submitPDF(at url: URL, settings: BatchPrintSettings, trackingName: String) throws {
        if url.lastPathComponent == failingFileName {
            throw PrintSystemError.operationFailed("模拟提交", status: -1)
        }
        lock.lock()
        submittedNames.append(url.lastPathComponent)
        recordedSettings.append(settings)
        trackingNames.append(trackingName)
        lock.unlock()
    }

    var submittedSettings: [BatchPrintSettings] {
        lock.lock()
        defer { lock.unlock() }
        return recordedSettings
    }

    var recordedTrackingNames: [String] {
        lock.lock()
        defer { lock.unlock() }
        return trackingNames
    }

    var submittedFileNames: [String] {
        lock.lock()
        defer { lock.unlock() }
        return submittedNames
    }
}
