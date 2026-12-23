import Combine
import CryptoKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class BatchPrintViewModel: ObservableObject {
    nonisolated static let historyRetentionDays = 7
    nonisolated private static let historyRetentionInterval: TimeInterval = 7 * 24 * 60 * 60

    enum Step {
        case home
        case files
    }

    struct Summary: Equatable {
        var submitted = 0
        var failed = 0
        var cancelled = 0

        var total: Int { submitted + failed + cancelled }
    }

    struct PrinterSummary: Equatable {
        var total = 0
        var available = 0
    }

    @Published private(set) var documents: [PrintableDocument] = []
    @Published private(set) var batches: [PrintBatch] = []
    @Published private(set) var printers: [SystemPrinter] = []
    @Published var settings = BatchPrintSettings()
    @Published private(set) var step: Step = .home
    @Published private(set) var isPrinting = false
    @Published private(set) var isScanningDroppedItems = false
    @Published private(set) var lastQueueRefresh: Date?
    @Published private(set) var queueErrorMessage: String?
    @Published private(set) var historyWarning: String?
    @Published private(set) var isCheckingPrinters = false
    @Published private(set) var lastPrinterCheck: Date?
    @Published private(set) var advancedOptions: [PrinterAdvancedOption] = []
    @Published private(set) var advancedOptionsError: String?
    @Published private(set) var isWordConverterAvailable = WordDocumentConverter.isAvailable
    @Published private(set) var isWordCraftAvailable = WordDocumentConverter.isWordCraftAvailable
    @Published private(set) var isInstallingLibreOffice = false
    @Published private(set) var libreOfficeInstallMessage: String?
    @Published var bannerMessage: String?

    private let importer: DocumentImporter
    private let printSystem: PrintSystem
    private let preparer: PrintPreparing
    private let historyStore: BatchHistoryStore?
    private let jobTracker: (any PrintJobTracking)?
    private let connectivityProbe: (any PrinterConnectivityProbing)?
    private var printTask: Task<Void, Never>?
    private var monitorTask: Task<Void, Never>?
    private var activeBatchID: UUID?
    private var activeDocumentIDs: [UUID] = []
    private var isRefreshingJobs = false

    init(
        importer: DocumentImporter = DocumentImporter(),
        printSystem: PrintSystem,
        preparer: PrintPreparing?,
        historyStore: BatchHistoryStore? = nil,
        jobTracker: (any PrintJobTracking)? = nil,
        connectivityProbe: (any PrinterConnectivityProbing)? = nil
    ) {
        self.importer = importer
        self.printSystem = printSystem
        self.historyStore = historyStore
        self.jobTracker = jobTracker
        self.connectivityProbe = connectivityProbe
        if let preparer {
            self.preparer = preparer
        } else {
            do {
                self.preparer = try PDFPrintPreparer()
            } catch {
                self.preparer = UnavailablePrintPreparer(error: error)
            }
        }
        importer.cleanupOldConversions()
        restoreHistory()
        refreshPrinters()
        updateMonitoring()
    }

    convenience init() {
        self.init(
            printSystem: MacPrintSystem(),
            preparer: nil,
            historyStore: try? BatchHistoryStore(),
            jobTracker: CUPSPrintJobTracker(),
            connectivityProbe: CUPSPrinterConnectivityProbe()
        )
    }

    private var inspectedDocuments: [PrintableDocument] {
        if let activeBatchID,
           let batch = batches.first(where: { $0.id == activeBatchID }) {
            return batch.documents
        }
        return documents.isEmpty ? batches.first?.documents ?? [] : documents
    }

    var summary: Summary {
        summary(for: inspectedDocuments)
    }

    var hasFailedDocuments: Bool {
        inspectedDocuments.contains { if case .failed = $0.status { return true }; return false }
    }

    var hasJobsToRefresh: Bool {
        batches.contains { batch in
            batch.documents.contains { document in
                guard case .submitted = document.status,
                      document.trackingName != nil,
                      document.queueState?.shouldRefresh == true else { return false }
                return true
            }
        }
    }

    var selectedPrinter: SystemPrinter? {
        printers.first { $0.id == settings.printerID }
    }

    var selectedPrinterHealthWarning: String? {
        guard let selectedPrinter,
              selectedPrinter.effectiveHealth == .unhealthy
                || selectedPrinter.effectiveHealth == .unavailable else { return nil }
        let issues = selectedPrinter.healthDetails.filter {
            $0 != "队列空闲" && $0 != "队列正在处理任务"
        }
        let message = issues.isEmpty
            ? selectedPrinter.effectiveHealth.displayName
            : issues.joined(separator: " · ")
        return "当前打印机：\(message)"
    }

    var printerSummary: PrinterSummary {
        printers.reduce(into: PrinterSummary()) { result, printer in
            result.total += 1
            if printer.hasVerifiedAvailability {
                result.available += 1
            }
        }
    }

    func summary(for batch: PrintBatch) -> Summary {
        summary(for: batch.documents)
    }

    func isSubmitting(_ batch: PrintBatch) -> Bool {
        isPrinting && activeBatchID == batch.id
    }

    func isBatchFinished(_ batch: PrintBatch) -> Bool {
        guard !isSubmitting(batch) else { return false }

        return !batch.documents.contains { document in
            switch document.status {
            case .waiting, .preparing, .submitting:
                return true
            case .submitted:
                if case .unavailable = document.queueState {
                    return true
                }
                return document.queueState?.shouldRefresh == true
            case .failed, .cancelled, .invalid:
                return false
            }
        }
    }

    private func summary(for documents: [PrintableDocument]) -> Summary {
        documents.reduce(into: Summary()) { result, document in
            switch document.status {
            case .submitted: result.submitted += 1
            case .failed: result.failed += 1
            case .cancelled: result.cancelled += 1
            default: break
            }
        }
    }

    func binding(for id: UUID) -> Binding<PrintableDocument>? {
        guard let snapshot = documents.first(where: { $0.id == id }) else { return nil }
        return Binding(
            get: {
                self.documents.first(where: { $0.id == id }) ?? snapshot
            },
            set: { updated in
                guard let index = self.documents.firstIndex(where: { $0.id == id }) else { return }
                self.documents[index] = updated
            }
        )
    }

    func addFiles(urls: [URL]) {
        let additions = urls.map { Self.makeDocument(at: $0, importer: importer) }
        appendDocuments(additions)
    }

    func addDroppedItems(urls: [URL]) {
        guard !urls.isEmpty else { return }
        guard printers.contains(where: { $0.state != .unavailable }) else {
            bannerMessage = "当前没有可用的打印机，请先添加或启用打印机。"
            return
        }
        guard !isScanningDroppedItems else {
            bannerMessage = "正在扫描上一批文件，请稍候。"
            return
        }

        isScanningDroppedItems = true
        bannerMessage = nil
        let importer = importer

        Task { [weak self] in
            let scan = await Task.detached(priority: .userInitiated) {
                DroppedDocumentScanner().scan(urls: urls)
            }.value

            guard let self else { return }
            let existingDocuments = self.documents
            let plan = await Task.detached(priority: .userInitiated) {
                Self.importTargets(for: scan.files, existingDocuments: existingDocuments)
            }.value
            let targets = self.applyImportPlan(plan)
            let documents = await Task.detached(priority: .userInitiated) {
                targets.map { Self.makeDocument(at: $0, importer: importer) }
            }.value

            self.isScanningDroppedItems = false
            let addedCount = self.appendDocuments(documents)

            if scan.files.isEmpty {
                var message = "未在拖入的目录中找到支持的文件。"
                if scan.skippedUnsupportedCount > 0 {
                    message = "未找到支持的文件，已跳过 \(scan.skippedUnsupportedCount) 个不支持的文件。"
                }
                if !scan.errors.isEmpty {
                    message += " 部分目录无法读取。"
                }
                self.bannerMessage = message
            } else if targets.isEmpty {
                self.resumeDraft()
            } else if addedCount == 0 {
                self.bannerMessage = "没有新增可打印文件。"
            } else if !scan.errors.isEmpty {
                self.bannerMessage = "已添加 \(addedCount) 份文件；有 \(scan.errors.count) 个目录或文件无法读取。"
            }
        }
    }

    private typealias ImportPlan = (
        targets: [URL],
        replacements: [PrintableDocument]
    )

    nonisolated private static func importTargets(
        for urls: [URL],
        existingDocuments: [PrintableDocument]
    ) -> ImportPlan {
        let existingByPath = Dictionary(
            existingDocuments.map { (normalizedPath($0.url), $0) },
            uniquingKeysWith: { first, _ in first }
        )
        var targets: [URL] = []
        var replacements: [PrintableDocument] = []

        for url in urls {
            let path = normalizedPath(url)
            guard let existing = existingByPath[path] else {
                targets.append(url)
                continue
            }

            let shouldReplace: Bool
            switch SupportedDocumentTypes.kind(for: url) {
            case .pdf, .image, .word:
                shouldReplace = existing.pageCount == 0
                    || existing.sourceModifiedAt == nil
                    || sourceContentHash(for: url) != existing.sourceContentHash
            case nil:
                shouldReplace = false
            }

            if shouldReplace {
                replacements.append(existing)
                targets.append(url)
            }
        }
        return (targets, replacements)
    }

    private func applyImportPlan(_ plan: ImportPlan) -> [URL] {
        let ids = Set(plan.replacements.map(\.id))
        documents.removeAll { ids.contains($0.id) }
        plan.replacements.forEach { removeConvertedFile(for: $0) }
        return plan.targets
    }

    nonisolated private static func normalizedPath(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }

    nonisolated private static func sourceModificationDate(for url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    nonisolated private static func sourceContentHash(for url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hasher = SHA256()
        do {
            while let data = try handle.read(upToCount: 1024 * 1024), !data.isEmpty {
                hasher.update(data: data)
            }
        } catch {
            return nil
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private func removeConvertedFile(for document: PrintableDocument) {
        guard let convertedPDFURL = document.convertedPDFURL else { return }
        try? FileManager.default.removeItem(at: convertedPDFURL)
    }

    @discardableResult
    private func appendDocuments(_ additions: [PrintableDocument]) -> Int {
        var knownPaths = Set(documents.map {
            $0.url.standardizedFileURL.resolvingSymlinksInPath().path
        })
        let uniqueAdditions = additions.filter { document in
            let path = document.url.standardizedFileURL.resolvingSymlinksInPath().path
            return knownPaths.insert(path).inserted
        }
        guard !uniqueAdditions.isEmpty else { return 0 }

        documents.append(contentsOf: uniqueAdditions)
        bannerMessage = nil
        if step == .home {
            step = .files
        }
        return uniqueAdditions.count
    }

    nonisolated private static func makeDocument(
        at url: URL,
        importer: DocumentImporter,
        useOriginalWordEditor: Bool = true,
        id: UUID = UUID()
    ) -> PrintableDocument {
        let sourceContentHash: String?
        switch SupportedDocumentTypes.kind(for: url) {
        case .pdf, .image, .word: sourceContentHash = Self.sourceContentHash(for: url)
        case nil: sourceContentHash = nil
        }
        do {
            let imported = try importer.importDocument(
                at: url,
                useOriginalWordEditor: useOriginalWordEditor
            )
            if SupportedDocumentTypes.kind(for: url) == .pdf,
               Self.sourceContentHash(for: imported.pdfURL) != sourceContentHash {
                try? FileManager.default.removeItem(at: imported.pdfURL)
                throw DocumentImportError.sourceChangedDuringImport
            }
            let originalPath = imported.originalURL.standardizedFileURL.path
            let convertedPath = imported.pdfURL.standardizedFileURL.path
            return PrintableDocument(
                id: id,
                url: imported.originalURL,
                pageCount: imported.pageCount,
                startPage: 1,
                endPage: imported.pageCount,
                status: .waiting,
                convertedPDFURL: originalPath == convertedPath ? nil : imported.pdfURL,
                sourceModifiedAt: Self.sourceModificationDate(for: url),
                sourceContentHash: sourceContentHash,
                converterName: imported.converterName,
                conversionWarning: imported.conversionWarning,
                canRetryWithLibreOffice: false
            )
        } catch {
            return PrintableDocument(
                id: id,
                url: url,
                pageCount: 0,
                startPage: 1,
                endPage: 0,
                status: .invalid(error.localizedDescription),
                sourceModifiedAt: Self.sourceModificationDate(for: url),
                sourceContentHash: sourceContentHash,
                canRetryWithLibreOffice: (error as? WordConversionError)?.canRetryWithLibreOffice ?? false
            )
        }
    }

    func removeDocument(id: UUID) {
        if let document = documents.first(where: { $0.id == id }) {
            removeConvertedFile(for: document)
        }
        documents.removeAll { $0.id == id }
    }

    func retryWithLibreOffice(id: UUID) {
        guard !isScanningDroppedItems,
              let index = documents.firstIndex(where: { $0.id == id }) else { return }
        let existing = documents[index]
        guard existing.canRetryWithLibreOffice == true else { return }

        isScanningDroppedItems = true
        let importer = importer
        Task { [weak self] in
            var replacement = await Task.detached(priority: .userInitiated) {
                Self.makeDocument(
                    at: existing.url,
                    importer: importer,
                    useOriginalWordEditor: false,
                    id: existing.id
                )
            }.value
            replacement.outputOverrides = existing.outputOverrides

            guard let self else { return }
            self.isScanningDroppedItems = false
            guard let index = self.documents.firstIndex(where: { $0.id == id }) else {
                self.removeConvertedFile(for: replacement)
                return
            }
            self.documents[index] = replacement
        }
    }

    func clearDocuments() {
        documents.forEach { removeConvertedFile(for: $0) }
        documents.removeAll()
        step = .files
        bannerMessage = nil
    }

    func prepareForPrinting() async -> Bool {
        guard await validateDocumentsForPrinting() else { return false }
        refreshPrinters()
        guard !settings.printerID.isEmpty,
              let selectedPrinter,
              selectedPrinter.state != .unavailable else {
            bannerMessage = "请选择可用打印机。"
            return false
        }
        bannerMessage = nil
        return true
    }

    @discardableResult
    func validateDocumentsForPrinting() async -> Bool {
        while true {
            let snapshot = documents
            guard let validated = await validatedDocumentsForPrinting(snapshot) else { return false }
            guard snapshot == documents else { continue }
            documents = validated
            bannerMessage = nil
            return true
        }
    }

    private func validatedDocumentsForPrinting(
        _ candidates: [PrintableDocument]
    ) async -> [PrintableDocument]? {
        let currentHashes = await Task.detached(priority: .userInitiated) {
            Dictionary(uniqueKeysWithValues: candidates.map { document in
                (document.id, Self.sourceContentHash(for: document.url))
            })
        }.value
        var validated = candidates
        var invalidCount = 0

        for index in validated.indices {
            let document = candidates[index]
            guard document.pageCount > 0 else {
                invalidCount += 1
                continue
            }

            guard FileManager.default.fileExists(atPath: document.url.path) else {
                validated[index].status = .invalid("原文件已不存在，请重新添加。")
                invalidCount += 1
                continue
            }
            guard let expectedHash = document.sourceContentHash else {
                validated[index].status = .invalid("无法核对原文件是否发生变化，请重新添加。")
                invalidCount += 1
                continue
            }
            guard currentHashes[document.id] == expectedHash else {
                validated[index].status = .invalid("原文件已在添加后发生变化，请移除并重新拖入，避免打印旧内容或沿用旧页数。")
                invalidCount += 1
                continue
            }

            do {
                _ = try PageRangeParser.parse(document.pageRange, pageCount: document.pageCount)
                validated[index].status = .waiting
            } catch {
                validated[index].status = .invalid(error.localizedDescription)
                invalidCount += 1
            }
        }

        for (candidate, result) in zip(candidates, validated) {
            guard let index = documents.firstIndex(where: {
                $0.id == candidate.id && $0 == candidate
            }) else { continue }
            documents[index].status = result.status
        }
        guard invalidCount == 0 else {
            bannerMessage = "有 \(invalidCount) 份文件不可打印，请修正页码或移除后再继续。"
            return nil
        }
        guard !validated.isEmpty else {
            bannerMessage = "请先添加文件。"
            return nil
        }
        return validated
    }

    func showHome() {
        pruneExpiredBatches()
        step = .home
    }

    private func pruneExpiredBatches() {
        let cutoff = Date().addingTimeInterval(-Self.historyRetentionInterval)
        let expiredBatches = batches.filter {
            $0.createdAt < cutoff && $0.id != activeBatchID
        }
        guard !expiredBatches.isEmpty else { return }

        expiredBatches.forEach { batch in
            batch.documents.forEach { removeConvertedFile(for: $0) }
        }
        let expiredIDs = Set(expiredBatches.map(\.id))
        batches.removeAll { expiredIDs.contains($0.id) }
        persistHistory()
        updateMonitoring()
    }

    func refreshPrinters() {
        lastPrinterCheck = nil
        let previousPrinterID = settings.printerID
        let previousNetworkStatuses = Dictionary(
            printers.map { ($0.id, $0.networkStatus) },
            uniquingKeysWith: { first, _ in first }
        )

        do {
            printers = try printSystem.listPrinters().map { printer in
                var printer = printer
                if let previousStatus = previousNetworkStatuses[printer.id] {
                    printer.networkStatus = previousStatus
                }
                return printer
            }
            if !printers.contains(where: { $0.id == settings.printerID }) {
                settings.printerID = printers.first(where: { $0.isDefault && $0.state != .unavailable })?.id
                    ?? printers.first(where: { $0.state != .unavailable })?.id
                    ?? ""
                resetPaperSelections()
            }
            if settings.printerID != previousPrinterID {
                settings.advancedOptions.removeAll()
            }
            loadAdvancedOptions()
        } catch {
            printers = []
            settings.printerID = ""
            advancedOptions = []
            advancedOptionsError = nil
            settings.advancedOptions.removeAll()
            bannerMessage = error.localizedDescription
        }
    }

    func selectPrinter(id: String) {
        guard settings.printerID != id else { return }
        settings.printerID = id
        resetPaperSelections()
        settings.advancedOptions.removeAll()
        loadAdvancedOptions()
    }

    private func resetPaperSelections() {
        settings.paperID = ""
        for index in documents.indices where documents[index].outputOverrides != nil {
            documents[index].outputOverrides?.paperID = ""
        }
    }

    func resetAdvancedOptions() {
        settings.advancedOptions.removeAll()
    }

    func refreshWordConverterStatus() {
        isWordConverterAvailable = WordDocumentConverter.isAvailable
        isWordCraftAvailable = WordDocumentConverter.isWordCraftAvailable
    }

    func installLibreOffice() {
        guard !isInstallingLibreOffice else { return }
        guard LibreOfficeInstaller.hasHomebrew else {
            libreOfficeInstallMessage = "未找到 Homebrew。请使用官方安装包安装 LibreOffice。"
            return
        }

        isInstallingLibreOffice = true
        libreOfficeInstallMessage = "正在执行 brew install --cask libreoffice…"
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                LibreOfficeInstaller().install()
            }.value

            guard let self else { return }
            self.isInstallingLibreOffice = false
            self.refreshWordConverterStatus()

            if result.succeeded {
                self.libreOfficeInstallMessage = self.isWordConverterAvailable
                    ? "LibreOffice 已安装并检测到。"
                    : "安装命令已完成，但尚未检测到 LibreOffice；请稍后重新检测。"
            } else {
                self.libreOfficeInstallMessage = result.message
            }
        }
    }

    nonisolated private static func supportedAdvancedValues(
        _ selected: [String: String],
        options: [PrinterAdvancedOption]
    ) -> [String: String] {
        let supportedValues = Dictionary(
            options.map { ($0.keyword, Set($0.choices.map(\.value))) },
            uniquingKeysWith: { first, _ in first }
        )
        return selected.filter { option in
            supportedValues[option.key]?.contains(option.value) == true
        }
    }

    private func loadAdvancedOptions() {
        guard !settings.printerID.isEmpty else {
            advancedOptions = []
            advancedOptionsError = nil
            return
        }

        do {
            let options = try printSystem.advancedOptions(for: settings.printerID)
            advancedOptions = options
            settings.advancedOptions = Self.supportedAdvancedValues(
                settings.advancedOptions,
                options: options
            )
            advancedOptionsError = nil
        } catch {
            advancedOptions = []
            advancedOptionsError = error.localizedDescription
        }
    }

    func checkPrinters() async {
        guard !isCheckingPrinters else { return }
        isCheckingPrinters = true
        defer {
            isCheckingPrinters = false
            lastPrinterCheck = Date()
        }

        refreshPrinters()
        guard let connectivityProbe else { return }

        for index in printers.indices {
            if let deviceURI = printers[index].deviceURI, !deviceURI.isEmpty {
                printers[index].networkStatus = .checking
            } else {
                printers[index].networkStatus = .unsupported("没有可探测的设备地址")
            }
        }

        let targets = printers.compactMap { printer -> (id: String, deviceURI: String)? in
            guard let deviceURI = printer.deviceURI, !deviceURI.isEmpty else { return nil }
            return (printer.id, deviceURI)
        }
        let results = await withTaskGroup(of: (String, PrinterNetworkStatus).self) { group in
            for target in targets {
                group.addTask {
                    let status = await connectivityProbe.probe(deviceURI: target.deviceURI)
                    return (target.id, status)
                }
            }

            var collected: [(String, PrinterNetworkStatus)] = []
            for await result in group {
                collected.append(result)
            }
            return collected
        }

        for (id, status) in results {
            if let index = printers.firstIndex(where: { $0.id == id }) {
                printers[index].networkStatus = status
            }
        }
    }

    func startPrinting(documentIDs: [UUID]? = nil) {
        guard !isPrinting else {
            bannerMessage = "当前批次正在提交，请等待完成后再开始新批次。"
            return
        }
        guard !isScanningDroppedItems else {
            bannerMessage = "正在导入文件，请等待完成后再开始打印。"
            return
        }
        guard !settings.printerID.isEmpty,
              let selectedPrinter,
              selectedPrinter.state != .unavailable else {
            bannerMessage = "请选择可用打印机。"
            return
        }

        let submissionDocuments = documents
        let submissionSettings = settings
        let requestedDocumentIDs = documentIDs
        let submissionDocumentIDs = Set(submissionDocuments.map(\.id))
        isPrinting = true
        bannerMessage = nil
        Task { [weak self] in
            guard let self else { return }
            guard let validatedDocuments = await self.validatedDocumentsForPrinting(submissionDocuments) else {
                self.isPrinting = false
                return
            }
            let currentDocumentIDs = Set(self.documents.map(\.id))
            let includedDocuments = validatedDocuments.filter { currentDocumentIDs.contains($0.id) }
            let includedDocumentIDs = Set(includedDocuments.map(\.id))
            let submissionIDs = (requestedDocumentIDs ?? includedDocuments.filter {
                if case .waiting = $0.status { return true }
                return false
            }.map(\.id)).filter { includedDocumentIDs.contains($0) }
            guard !includedDocuments.isEmpty, !submissionIDs.isEmpty else {
                self.isPrinting = false
                self.bannerMessage = "没有可提交的文件，请重新添加。"
                return
            }

            let batch = PrintBatch(
                printerName: selectedPrinter.name,
                settings: submissionSettings,
                documents: includedDocuments
            )
            self.batches.insert(batch, at: 0)
            self.documents.removeAll { submissionDocumentIDs.contains($0.id) }
            self.beginSubmission(batchID: batch.id, documentIDs: submissionIDs)
        }
    }

    func cancelRemaining() {
        guard isPrinting else { return }
        printTask?.cancel()
        for id in activeDocumentIDs {
            if case .waiting = status(for: id) {
                updateStatus(id: id, to: .cancelled)
            }
        }
    }

    func retryFailedDocuments(batchID: UUID? = nil) {
        guard !isPrinting else { return }
        let targetID = batchID ?? batches.first?.id
        guard let targetID,
              let batch = batches.first(where: { $0.id == targetID }) else { return }
        let failedIDs = batch.documents.compactMap { document -> UUID? in
            if case .failed = document.status { return document.id }
            return nil
        }
        guard !failedIDs.isEmpty else { return }
        let legacyPDFs = batch.documents.filter {
            failedIDs.contains($0.id)
                && SupportedDocumentTypes.kind(for: $0.url) == .pdf
                && $0.convertedPDFURL == nil
        }
        guard legacyPDFs.isEmpty else {
            bannerMessage = "旧版 PDF 记录没有批次快照，无法安全重试，请重新添加文件。"
            return
        }
        guard let batchIndex = batches.firstIndex(where: { $0.id == targetID }) else { return }
        do {
            let options = try printSystem.advancedOptions(for: batch.settings.printerID)
            batches[batchIndex].settings.advancedOptions = Self.supportedAdvancedValues(
                batch.settings.advancedOptions,
                options: options
            )
        } catch {
            bannerMessage = "无法刷新高级打印机选项：\(error.localizedDescription)"
            return
        }
        for id in failedIDs {
            updateDocument(batchID: targetID, documentID: id) { document in
                document.status = .waiting
                document.trackingName = nil
                document.jobID = nil
                document.queueState = nil
                document.trackingStartedAt = nil
            }
        }
        beginSubmission(batchID: targetID, documentIDs: failedIDs)
    }

    func reprintBatch(batchID: UUID) {
        guard !isPrinting,
              let batch = batches.first(where: { $0.id == batchID }) else { return }

        let fileManager = FileManager.default
        let missingDocuments = batch.documents.filter { document in
            !fileManager.fileExists(atPath: document.url.path)
                || (document.convertedPDFURL.map {
                    !fileManager.fileExists(atPath: $0.path)
                } ?? false)
        }
        guard missingDocuments.isEmpty else {
            let names = missingDocuments.map(\.fileName).joined(separator: "、")
            bannerMessage = "无法重新打印，以下文件不存在或已移动：\(names)。请重新添加文件。"
            return
        }
        let legacyPDFs = batch.documents.filter {
            SupportedDocumentTypes.kind(for: $0.url) == .pdf && $0.convertedPDFURL == nil
        }
        guard legacyPDFs.isEmpty else {
            bannerMessage = "旧版 PDF 记录没有批次快照，无法安全重新打印，请重新添加文件。"
            return
        }

        var reprintSettings = batch.settings
        do {
            let options = try printSystem.advancedOptions(for: reprintSettings.printerID)
            reprintSettings.advancedOptions = Self.supportedAdvancedValues(
                reprintSettings.advancedOptions,
                options: options
            )
        } catch {
            bannerMessage = "无法刷新高级打印机选项：\(error.localizedDescription)"
            return
        }

        var documents = batch.documents.map { document in
            var document = document
            document.status = .waiting
            document.trackingName = nil
            document.jobID = nil
            document.queueState = nil
            document.trackingStartedAt = nil
            return document
        }
        var convertedCopies: [URL] = []
        do {
            for index in documents.indices {
                guard let sourceURL = documents[index].convertedPDFURL else { continue }
                let copyURL = sourceURL.deletingLastPathComponent()
                    .appendingPathComponent("\(UUID().uuidString)-\(sourceURL.lastPathComponent)")
                try fileManager.copyItem(at: sourceURL, to: copyURL)
                try fileManager.setAttributes([.modificationDate: Date()], ofItemAtPath: copyURL.path)
                convertedCopies.append(copyURL)
                documents[index].convertedPDFURL = copyURL
            }
        } catch {
            convertedCopies.forEach { try? fileManager.removeItem(at: $0) }
            bannerMessage = "无法准备重新打印：\(error.localizedDescription)"
            return
        }

        let reprint = PrintBatch(
            printerName: batch.printerName,
            settings: reprintSettings,
            documents: documents
        )
        batches.insert(reprint, at: 0)
        beginSubmission(batchID: reprint.id, documentIDs: documents.map(\.id))
    }

    func resumeDraft() {
        guard !documents.isEmpty else { return }
        bannerMessage = nil
        step = .files
    }

    func discardDraft() {
        documents.forEach { removeConvertedFile(for: $0) }
        documents.removeAll()
        bannerMessage = nil
    }

    func deleteBatch(id: UUID) {
        guard activeBatchID != id else { return }
        if let batch = batches.first(where: { $0.id == id }) {
            batch.documents.forEach { removeConvertedFile(for: $0) }
        }
        batches.removeAll { $0.id == id }
        persistHistory()
        updateMonitoring()
    }

    func clearBatchHistory() {
        guard activeBatchID == nil else { return }
        batches.flatMap(\.documents).forEach { removeConvertedFile(for: $0) }
        batches.removeAll()
        persistHistory()
        updateMonitoring()
    }

    private func beginSubmission(batchID: UUID, documentIDs: [UUID]) {
        activeBatchID = batchID
        activeDocumentIDs = documentIDs
        isPrinting = true
        bannerMessage = nil
        step = .home
        persistHistory()

        printTask = Task { [weak self] in
            await self?.runBatch(batchID: batchID)
        }
    }

    private func runBatch(batchID: UUID) async {
        for (offset, id) in activeDocumentIDs.enumerated() {
            if Task.isCancelled {
                cancelPending(startingAt: offset)
                break
            }
            guard let document = document(in: batchID, id: id),
                  let batch = batches.first(where: { $0.id == batchID }) else { continue }

            updateStatus(id: id, to: .preparing)
            do {
                let submittedSettings = document.resolvedSettings(using: batch.settings)
                let grayscale = submittedSettings.colorMode.preprocessesAsGrayscale
                let currentPreparer = preparer
                let preparedURL = try await Task.detached(priority: .userInitiated) {
                    try currentPreparer.prepare(document: document, grayscale: grayscale)
                }.value
                if Task.isCancelled {
                    updateStatus(id: id, to: .cancelled)
                    cancelPending(startingAt: offset + 1)
                    break
                }

                let trackingName = "EasyPrinter-\(batchID.uuidString)-\(document.id.uuidString)-\(UUID().uuidString)"
                updateDocument(batchID: batchID, documentID: id) { document in
                    document.status = .submitting
                    document.trackingName = trackingName
                    document.jobID = nil
                    document.queueState = nil
                    document.trackingStartedAt = nil
                }

                let currentPrintSystem = printSystem
                try await Task.detached(priority: .userInitiated) {
                    try currentPrintSystem.submitPDF(
                        at: preparedURL,
                        settings: submittedSettings,
                        trackingName: trackingName
                    )
                }.value
                updateDocument(batchID: batchID, documentID: id) { document in
                    document.status = .submitted
                    document.queueState = jobTracker == nil ? nil : .locating
                    document.trackingStartedAt = Date()
                }
            } catch {
                updateStatus(id: id, to: .failed(error.localizedDescription))
            }
            await Task.yield()
        }

        isPrinting = false
        printTask = nil
        activeBatchID = nil
        activeDocumentIDs.removeAll()
        persistHistory()
        updateMonitoring()
    }

    private func cancelPending(startingAt offset: Int) {
        for pendingID in activeDocumentIDs.dropFirst(offset) {
            if case .waiting = status(for: pendingID) {
                updateStatus(id: pendingID, to: .cancelled)
            } else if case .preparing = status(for: pendingID) {
                updateStatus(id: pendingID, to: .cancelled)
            }
        }
    }

    private func document(in batchID: UUID, id: UUID) -> PrintableDocument? {
        batches.first(where: { $0.id == batchID })?.documents.first(where: { $0.id == id })
    }

    @discardableResult
    private func updateDocument(
        batchID: UUID,
        documentID: UUID,
        persist: Bool = true,
        update: (inout PrintableDocument) -> Void
    ) -> Bool {
        guard let batchIndex = batches.firstIndex(where: { $0.id == batchID }),
              let documentIndex = batches[batchIndex].documents.firstIndex(where: { $0.id == documentID }) else {
            return false
        }

        let original = batches[batchIndex].documents[documentIndex]
        var updated = original
        update(&updated)
        guard updated != original else { return false }

        batches[batchIndex].documents[documentIndex] = updated
        if persist {
            persistHistory()
        }
        return true
    }

    private func updateStatus(id: UUID, to status: PrintableDocumentStatus) {
        guard let activeBatchID else { return }
        updateDocument(batchID: activeBatchID, documentID: id) { document in
            document.status = status
        }
    }

    private func status(for id: UUID) -> PrintableDocumentStatus? {
        guard let activeBatchID else { return nil }
        return document(in: activeBatchID, id: id)?.status
    }

    func refreshPrintJobs() async {
        guard let jobTracker, !isRefreshingJobs else { return }
        isRefreshingJobs = true
        let targets = batches.flatMap { batch in
            batch.documents.compactMap { document -> (batchID: UUID, document: PrintableDocument)? in
                guard case .submitted = document.status,
                      document.trackingName != nil,
                      document.queueState?.shouldRefresh == true else { return nil }
                return (batch.id, document)
            }
        }

        var encounteredError = false
        var historyChanged = false
        for target in targets {
            if Task.isCancelled { break }
            guard let trackingName = target.document.trackingName else { continue }
            let printerID = targetBatchPrinterID(for: target)
            do {
                let currentTracker = jobTracker
                let trackedJob = try await Task.detached(priority: .utility) {
                    try currentTracker.findJob(
                        printerID: printerID,
                        trackingName: trackingName,
                        jobID: target.document.jobID
                    )
                }.value
                if let trackedJob {
                    historyChanged = updateDocument(
                        batchID: target.batchID,
                        documentID: target.document.id,
                        persist: false
                    ) { document in
                        document.jobID = trackedJob.id
                        document.queueState = trackedJob.state
                    } || historyChanged
                } else if target.document.jobID != nil {
                    historyChanged = updateDocument(
                        batchID: target.batchID,
                        documentID: target.document.id,
                        persist: false
                    ) { document in
                        document.queueState = .unavailable("队列中已找不到该任务，历史记录可能已被系统清理；这不代表已确认出纸。")
                    } || historyChanged
                } else if let trackingStartedAt = target.document.trackingStartedAt,
                          Date().timeIntervalSince(trackingStartedAt) > 30 {
                    historyChanged = updateDocument(
                        batchID: target.batchID,
                        documentID: target.document.id,
                        persist: false
                    ) { document in
                        document.queueState = .unavailable("一直未能关联 CUPS 队列任务，已停止追踪。任务可能已被系统清理；这不代表已确认出纸。")
                    } || historyChanged
                }
            } catch {
                encounteredError = true
            }
            await Task.yield()
        }

        if historyChanged {
            persistHistory()
        }

        lastQueueRefresh = Date()
        queueErrorMessage = encounteredError ? "部分队列状态暂时无法更新，将在下次刷新时重试。" : nil
        isRefreshingJobs = false
        updateMonitoring()
    }

    private func targetBatchPrinterID(for target: (batchID: UUID, document: PrintableDocument)) -> String {
        batches.first(where: { $0.id == target.batchID })?.settings.printerID ?? ""
    }

    private func updateMonitoring() {
        guard hasJobsToRefresh, jobTracker != nil else {
            monitorTask?.cancel()
            monitorTask = nil
            return
        }
        guard monitorTask == nil else { return }

        monitorTask = Task { [weak self] in
            while !Task.isCancelled, self != nil {
                await self?.refreshPrintJobs()
                guard self?.hasJobsToRefresh == true else { break }
                do {
                    try await Task.sleep(for: .seconds(2))
                } catch {
                    break
                }
            }
            self?.monitorTask = nil
        }
    }

    private func restoreHistory() {
        guard let historyStore else { return }
        do {
            batches = try historyStore.load().map { batch in
                var restoredBatch = batch
                for index in restoredBatch.documents.indices {
                    switch restoredBatch.documents[index].status {
                    case .waiting, .preparing, .submitting:
                        restoredBatch.documents[index].status = .cancelled
                        restoredBatch.documents[index].queueState = nil
                    case .submitted:
                        if restoredBatch.documents[index].trackingName == nil {
                            restoredBatch.documents[index].queueState = .unavailable("该记录没有队列任务标识，无法继续追踪。")
                        } else if restoredBatch.documents[index].queueState == nil {
                            restoredBatch.documents[index].queueState = .locating
                        }
                    case .failed, .cancelled, .invalid:
                        break
                    }
                }
                return restoredBatch
            }
        } catch {
            batches = []
            historyWarning = "无法读取历史批次：\(error.localizedDescription)"
        }

        pruneExpiredBatches()
    }

    private func persistHistory() {
        guard let historyStore else { return }
        do {
            try historyStore.save(batches)
            historyWarning = nil
        } catch {
            historyWarning = "历史批次暂时无法保存：\(error.localizedDescription)"
        }
    }
}

nonisolated private final class UnavailablePrintPreparer: PrintPreparing {
    let error: Error
    init(error: Error) { self.error = error }
    func prepare(document: PrintableDocument, grayscale: Bool) throws -> URL { throw error }
}
