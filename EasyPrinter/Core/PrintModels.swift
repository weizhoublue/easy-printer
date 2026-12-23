import Foundation

nonisolated enum PrinterQueueState: String, Equatable, Hashable, Sendable {
    case idle
    case processing
    case stopped
    case unavailable
    case unknown

    var displayName: String {
        switch self {
        case .idle: return "空闲"
        case .processing: return "处理中"
        case .stopped: return "已暂停"
        case .unavailable: return "不可用"
        case .unknown: return "状态未知"
        }
    }

    var warning: String? {
        switch self {
        case .stopped: return "打印队列已暂停，任务可能只进入队列而不会出纸。"
        case .unavailable: return "macOS 未能加载该打印目的地，请检查打印机配置或驱动（PPD）后刷新。"
        case .unknown: return "无法确认打印机状态，仍可选择继续提交。"
        case .idle, .processing: return nil
        }
    }
}

nonisolated struct PaperSize: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let width: Double
    let height: Double
}

nonisolated enum PrinterHealth: String, Equatable, Hashable, Sendable {
    case healthy
    case warning
    case unhealthy
    case unavailable
    case unknown

    var displayName: String {
        switch self {
        case .healthy: return "健康"
        case .warning: return "注意"
        case .unhealthy: return "异常"
        case .unavailable: return "不可用"
        case .unknown: return "未知"
        }
    }
}

nonisolated struct PrinterConsumable: Equatable, Hashable, Sendable {
    let name: String
    let level: Int?
    let type: String?
    let lowLevel: Int?
}

nonisolated enum PrinterNetworkStatus: Equatable, Hashable, Sendable {
    case notTested
    case checking
    case reachable(latencyMilliseconds: Int)
    case failed(String)
    case unsupported(String)

    var detail: String? {
        switch self {
        case .notTested:
            return nil
        case .checking:
            return "正在检测网络连接…"
        case .reachable(let latency):
            return "网络可达（\(latency) ms）"
        case .failed(let message):
            return "网络连接失败：\(message)"
        case .unsupported(let message):
            return message
        }
    }
}

nonisolated struct SystemPrinter: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let isDefault: Bool
    let state: PrinterQueueState
    let papers: [PaperSize]
    var health: PrinterHealth
    var healthDetails: [String]
    let deviceURI: String?
    var networkStatus: PrinterNetworkStatus

    init(
        id: String,
        name: String,
        isDefault: Bool,
        state: PrinterQueueState,
        papers: [PaperSize],
        health: PrinterHealth = .unknown,
        healthDetails: [String] = [],
        deviceURI: String? = nil,
        networkStatus: PrinterNetworkStatus = .notTested
    ) {
        self.id = id
        self.name = name
        self.isDefault = isDefault
        self.state = state
        self.papers = papers
        self.health = health
        self.healthDetails = healthDetails
        self.deviceURI = deviceURI
        self.networkStatus = networkStatus
    }

    var effectiveHealth: PrinterHealth {
        guard health != .unavailable else { return .unavailable }
        if case .failed = networkStatus, health != .unhealthy {
            return .warning
        }
        return health
    }

    var effectiveDetails: [String] {
        var details = healthDetails
        if let networkDetail = networkStatus.detail {
            details.append(networkDetail)
        }
        return details
    }

    var hasVerifiedAvailability: Bool {
        guard effectiveHealth == .healthy || effectiveHealth == .warning else { return false }
        if case .reachable = networkStatus { return true }
        return false
    }
}

enum PrintColorMode: String, CaseIterable, Identifiable, Sendable, Codable {
    case blackAndWhite
    case color

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .blackAndWhite: return "黑白"
        case .color: return "彩色"
        }
    }

    var preprocessesAsGrayscale: Bool { self == .blackAndWhite }
}

enum PrintDuplexMode: String, CaseIterable, Identifiable, Sendable, Codable {
    case singleSided
    case doubleSidedLongEdge

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .singleSided: return "单面"
        case .doubleSidedLongEdge: return "双面（长边）"
        }
    }
}

enum PrintOrientation: String, CaseIterable, Identifiable, Sendable, Codable {
    case automatic
    case portrait
    case landscape

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .automatic: return "自动"
        case .portrait: return "纵向"
        case .landscape: return "横向"
        }
    }
}

nonisolated struct DocumentOutputOverrides: Equatable, Sendable, Codable {
    var colorMode: PrintColorMode?
    var copies: Int?
    var duplexMode: PrintDuplexMode?
    var paperID: String?
    var orientation: PrintOrientation?

    init(
        colorMode: PrintColorMode? = nil,
        copies: Int? = nil,
        duplexMode: PrintDuplexMode? = nil,
        paperID: String? = nil,
        orientation: PrintOrientation? = nil
    ) {
        self.colorMode = colorMode
        self.copies = copies
        self.duplexMode = duplexMode
        self.paperID = paperID
        self.orientation = orientation
    }
}

nonisolated struct BatchPrintSettings: Equatable, Sendable, Codable {
    var printerID: String
    var colorMode: PrintColorMode
    var copies: Int
    var duplexMode: PrintDuplexMode
    var paperID: String
    var orientation: PrintOrientation
    var advancedOptions: [String: String]

    init(
        printerID: String = "",
        colorMode: PrintColorMode = .blackAndWhite,
        copies: Int = 1,
        duplexMode: PrintDuplexMode = .singleSided,
        paperID: String = "",
        orientation: PrintOrientation = .automatic,
        advancedOptions: [String: String] = [:]
    ) {
        self.printerID = printerID
        self.colorMode = colorMode
        self.copies = copies
        self.duplexMode = duplexMode
        self.paperID = paperID
        self.orientation = orientation
        self.advancedOptions = advancedOptions
    }

    private enum CodingKeys: String, CodingKey {
        case printerID
        case colorMode
        case copies
        case duplexMode
        case paperID
        case orientation
        case advancedOptions
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        printerID = try container.decodeIfPresent(String.self, forKey: .printerID) ?? ""
        colorMode = try container.decodeIfPresent(PrintColorMode.self, forKey: .colorMode) ?? .blackAndWhite
        copies = try container.decodeIfPresent(Int.self, forKey: .copies) ?? 1
        duplexMode = try container.decodeIfPresent(PrintDuplexMode.self, forKey: .duplexMode) ?? .singleSided
        paperID = try container.decodeIfPresent(String.self, forKey: .paperID) ?? ""
        orientation = try container.decodeIfPresent(PrintOrientation.self, forKey: .orientation) ?? .automatic
        advancedOptions = try container.decodeIfPresent([String: String].self, forKey: .advancedOptions) ?? [:]
    }
}

nonisolated enum PrintableDocumentStatus: Equatable, Sendable, Codable {
    case waiting
    case preparing
    case submitting
    case submitted
    case failed(String)
    case cancelled
    case invalid(String)

    var isInvalid: Bool {
        if case .invalid = self { return true }
        return false
    }

    var displayName: String {
        switch self {
        case .waiting: return "等待"
        case .preparing: return "正在预处理"
        case .submitting: return "正在提交"
        case .submitted: return "已提交到打印队列"
        case .failed: return "失败"
        case .cancelled: return "已取消"
        case .invalid: return "不可打印"
        }
    }
}

nonisolated enum PrintJobQueueState: Equatable, Sendable, Codable {
    case locating
    case pending
    case processing
    case held
    case stopped
    case completed
    case cancelled
    case aborted
    case unavailable(String)

    var displayName: String {
        switch self {
        case .locating: return "正在关联队列任务"
        case .pending: return "排队中"
        case .processing: return "正在打印"
        case .held: return "任务已保留"
        case .stopped: return "任务已停止"
        case .completed: return "队列处理完成"
        case .cancelled: return "队列已取消"
        case .aborted: return "队列处理中止"
        case .unavailable: return "无法继续追踪"
        }
    }

    var detail: String? {
        if case .unavailable(let message) = self { return message }
        return nil
    }

    var shouldRefresh: Bool {
        switch self {
        case .locating, .pending, .processing, .held, .stopped: return true
        case .completed, .cancelled, .aborted, .unavailable: return false
        }
    }
}

nonisolated struct PrintableDocument: Identifiable, Equatable, Sendable, Codable {
    let id: UUID
    let url: URL
    let pageCount: Int
    var startPage: Int
    var endPage: Int
    var status: PrintableDocumentStatus
    var trackingName: String?
    var jobID: Int?
    var queueState: PrintJobQueueState?
    var trackingStartedAt: Date?
    var convertedPDFURL: URL?
    var sourceModifiedAt: Date?
    var sourceContentHash: String?
    var converterName: String?
    var conversionWarning: String?
    var canRetryWithLibreOffice: Bool?
    var outputOverrides: DocumentOutputOverrides?

    init(
        id: UUID = UUID(),
        url: URL,
        pageCount: Int,
        startPage: Int,
        endPage: Int,
        status: PrintableDocumentStatus,
        trackingName: String? = nil,
        jobID: Int? = nil,
        queueState: PrintJobQueueState? = nil,
        trackingStartedAt: Date? = nil,
        convertedPDFURL: URL? = nil,
        sourceModifiedAt: Date? = nil,
        sourceContentHash: String? = nil,
        converterName: String? = nil,
        conversionWarning: String? = nil,
        canRetryWithLibreOffice: Bool? = nil,
        outputOverrides: DocumentOutputOverrides? = nil
    ) {
        self.id = id
        self.url = url
        self.pageCount = pageCount
        self.startPage = startPage
        self.endPage = endPage
        self.status = status
        self.trackingName = trackingName
        self.jobID = jobID
        self.queueState = queueState
        self.trackingStartedAt = trackingStartedAt
        self.convertedPDFURL = convertedPDFURL
        self.sourceModifiedAt = sourceModifiedAt
        self.sourceContentHash = sourceContentHash
        self.converterName = converterName
        self.conversionWarning = conversionWarning
        self.canRetryWithLibreOffice = canRetryWithLibreOffice
        self.outputOverrides = outputOverrides
    }

    var fileName: String { url.lastPathComponent }
    var printablePDFURL: URL { convertedPDFURL ?? url }
    var pageRange: String {
        startPage == endPage ? "\(startPage)" : "\(startPage)-\(endPage)"
    }

    mutating func setCustomOutputEnabled(_ enabled: Bool, using defaults: BatchPrintSettings) {
        guard enabled else {
            outputOverrides = nil
            return
        }
        outputOverrides = DocumentOutputOverrides(
            colorMode: outputOverrides?.colorMode ?? defaults.colorMode,
            copies: outputOverrides?.copies ?? defaults.copies,
            duplexMode: outputOverrides?.duplexMode ?? defaults.duplexMode,
            paperID: outputOverrides?.paperID ?? defaults.paperID,
            orientation: outputOverrides?.orientation ?? defaults.orientation
        )
    }

    func resolvedSettings(using defaults: BatchPrintSettings) -> BatchPrintSettings {
        var resolved = defaults
        guard let outputOverrides else { return resolved }
        if let colorMode = outputOverrides.colorMode { resolved.colorMode = colorMode }
        if let copies = outputOverrides.copies { resolved.copies = copies }
        if let duplexMode = outputOverrides.duplexMode { resolved.duplexMode = duplexMode }
        if let paperID = outputOverrides.paperID { resolved.paperID = paperID }
        if let orientation = outputOverrides.orientation { resolved.orientation = orientation }
        return resolved
    }
}

nonisolated struct PrintBatch: Identifiable, Equatable, Sendable, Codable {
    let id: UUID
    let createdAt: Date
    let printerName: String
    var settings: BatchPrintSettings
    var documents: [PrintableDocument]

    init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        printerName: String,
        settings: BatchPrintSettings,
        documents: [PrintableDocument]
    ) {
        self.id = id
        self.createdAt = createdAt
        self.printerName = printerName
        self.settings = settings
        self.documents = documents
    }

    var hasFailedDocuments: Bool {
        documents.contains { if case .failed = $0.status { return true }; return false }
    }

    var selectedPageCount: Int {
        documents.reduce(0) { total, document in
            guard document.pageCount > 0, document.endPage >= document.startPage else {
                return total
            }
            return total + (document.endPage - document.startPage + 1)
        }
    }

    var totalCopies: Int {
        documents.reduce(0) { total, document in
            guard document.pageCount > 0, document.endPage >= document.startPage else {
                return total
            }
            return total + document.resolvedSettings(using: settings).copies
        }
    }
}
