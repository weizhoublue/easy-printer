import Combine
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
        case settings
    }

    struct Summary: Equatable {
        var submitted = 0
        var failed = 0
        var cancelled = 0

        var total: Int { submitted + failed + cancelled }
    }

    struct PrinterSummary: Equatable {
        var total = 0
        var healthy = 0
        var available = 0
        var unavailable = 0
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
    @Published var bannerMessage: String?

    private let importer: PDFDocumentImporter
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
        importer: PDFDocumentImporter = PDFDocumentImporter(),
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

    var printerSummary: PrinterSummary {
        printers.reduce(into: PrinterSummary()) { result, printer in
            result.total += 1
            switch printer.effectiveHealth {
            case .healthy:
                result.healthy += 1
                result.available += 1
            case .warning:
                result.available += 1
            case .unhealthy, .unavailable, .unknown:
                result.unavailable += 1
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
        guard !isScanningDroppedItems else {
            bannerMessage = "正在扫描上一批文件，请稍候。"
            return
        }

        isScanningDroppedItems = true
        bannerMessage = nil
        let importer = importer

        Task { [weak self] in
            let outcome = await Task.detached(priority: .userInitiated) {
                let scan = DroppedDocumentScanner().scan(urls: urls)
                let documents = scan.files.map {
                    Self.makeDocument(at: $0, importer: importer)
                }
                return (documents: documents, scan: scan)
            }.value

            guard let self else { return }
            self.isScanningDroppedItems = false
            let addedCount = self.appendDocuments(outcome.documents)

            if outcome.documents.isEmpty {
                var message = "未在拖入的目录中找到支持的 PDF 文件。"
                if outcome.scan.skippedUnsupportedCount > 0 {
                    message = "未找到支持的 PDF 文件，已跳过 \(outcome.scan.skippedUnsupportedCount) 个不支持的文件。"
                }
                if !outcome.scan.errors.isEmpty {
                    message += " 部分目录无法读取。"
                }
                self.bannerMessage = message
            } else if addedCount == 0 {
                self.bannerMessage = "拖入的文件已经在当前批次中，没有新增文件。"
            } else if !outcome.scan.errors.isEmpty {
                self.bannerMessage = "已添加 \(addedCount) 份文件；有 \(outcome.scan.errors.count) 个目录或文件无法读取。"
            }
        }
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
        importer: PDFDocumentImporter
    ) -> PrintableDocument {
        do {
            let imported = try importer.importDocument(at: url)
            return PrintableDocument(
                url: imported.url,
                pageCount: imported.pageCount,
                startPage: 1,
                endPage: imported.pageCount,
                status: .waiting
            )
        } catch {
            return PrintableDocument(
                url: url,
                pageCount: 0,
                startPage: 1,
                endPage: 0,
                status: .invalid(error.localizedDescription)
            )
        }
    }

    func removeDocument(id: UUID) {
        documents.removeAll { $0.id == id }
    }

    func clearDocuments() {
        documents.removeAll()
        step = .files
        bannerMessage = nil
    }

    func goToSettings() {
        var invalidCount = 0

        for index in documents.indices {
            let document = documents[index]
            guard document.pageCount > 0 else {
                invalidCount += 1
                continue
            }

            do {
                _ = try PageRangeParser.parse(document.pageRange, pageCount: document.pageCount)
                documents[index].status = .waiting
            } catch {
                documents[index].status = .invalid(error.localizedDescription)
                invalidCount += 1
            }
        }

        guard invalidCount == 0 else {
            bannerMessage = "有 \(invalidCount) 份文件不可打印，请修正页码或移除后再继续。"
            return
        }
        guard !documents.isEmpty else {
            bannerMessage = "请先添加 PDF 文件。"
            return
        }

        refreshPrinters()
        bannerMessage = nil
        step = .settings
    }

    func backToFiles() {
        step = .files
    }

    func showHome() {
        pruneExpiredBatches()
        step = .home
    }

    private func pruneExpiredBatches() {
        let cutoff = Date().addingTimeInterval(-Self.historyRetentionInterval)
        let previousCount = batches.count
        batches.removeAll { $0.createdAt < cutoff && $0.id != activeBatchID }

        guard batches.count != previousCount else { return }
        persistHistory()
        updateMonitoring()
    }

    func refreshPrinters() {
        lastPrinterCheck = nil
        let previousPrinterID = settings.printerID

        do {
            printers = try printSystem.listPrinters()
            if !printers.contains(where: { $0.id == settings.printerID }) {
                settings.printerID = printers.first(where: { $0.isDefault && $0.state != .unavailable })?.id
                    ?? printers.first(where: { $0.state != .unavailable })?.id
                    ?? ""
                settings.paperID = ""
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
        settings.paperID = ""
        settings.advancedOptions.removeAll()
        loadAdvancedOptions()
    }

    func resetAdvancedOptions() {
        settings.advancedOptions.removeAll()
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
            let supportedKeywords = Set(options.map(\.keyword))
            settings.advancedOptions = settings.advancedOptions.filter {
                supportedKeywords.contains($0.key)
            }
            advancedOptionsError = nil
        } catch {
            advancedOptions = []
            settings.advancedOptions.removeAll()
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
        guard !settings.printerID.isEmpty,
              let selectedPrinter,
              selectedPrinter.state != .unavailable else {
            bannerMessage = "请选择可用打印机。"
            return
        }

        let ids = documentIDs ?? documents.filter {
            if case .waiting = $0.status { return true }
            return false
        }.map(\.id)
        guard !ids.isEmpty else { return }

        let batch = PrintBatch(
            printerName: selectedPrinter.name,
            settings: settings,
            documents: documents
        )
        batches.insert(batch, at: 0)
        documents.removeAll()
        beginSubmission(batchID: batch.id, documentIDs: ids)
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

    func resumeDraft() {
        guard !documents.isEmpty else { return }
        bannerMessage = nil
        step = .files
    }

    func discardDraft() {
        documents.removeAll()
        bannerMessage = nil
    }

    func deleteBatch(id: UUID) {
        guard activeBatchID != id else { return }
        batches.removeAll { $0.id == id }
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
                let grayscale = batch.settings.colorMode.preprocessesAsGrayscale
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

                let submittedSettings = batch.settings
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
