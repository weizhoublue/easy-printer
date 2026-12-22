import AppKit
import ApplicationServices
import CUPS
import Foundation

nonisolated protocol PrintSystem: Sendable {
    func listPrinters() throws -> [SystemPrinter]
    func advancedOptions(for printerID: String) throws -> [PrinterAdvancedOption]
    func submitPDF(at url: URL, settings: BatchPrintSettings, trackingName: String) throws
}

enum PrintSystemError: Error, LocalizedError {
    case operationFailed(String, status: OSStatus)
    case printerNotFound(String)
    case paperNotFound(String)
    case colorModeUnavailable(String)

    var errorDescription: String? {
        switch self {
        case .operationFailed(let operation, let status):
            return "\(operation)失败（系统错误码 \(status)）。"
        case .printerNotFound(let printer):
            return "找不到打印机“\(printer)”，请刷新打印机列表。"
        case .paperNotFound(let paper):
            return "当前打印机不支持所选纸张“\(paper)”。"
        case .colorModeUnavailable(let printer):
            return "无法从打印机“\(printer)”的驱动中识别彩色选项，已停止提交。可改用黑白模式或检查驱动配置。"
        }
    }
}

nonisolated final class PreparedMacPrintJob {
    let session: PMPrintSession
    let printer: PMPrinter
    let printSettings: PMPrintSettings
    let pageFormat: PMPageFormat

    init(
        session: PMPrintSession,
        printer: PMPrinter,
        printSettings: PMPrintSettings,
        pageFormat: PMPageFormat
    ) {
        self.session = session
        self.printer = printer
        self.printSettings = printSettings
        self.pageFormat = pageFormat
    }

    deinit {
        PMRelease(UnsafeRawPointer(pageFormat))
        PMRelease(UnsafeRawPointer(printSettings))
        PMRelease(UnsafeRawPointer(printer))
        PMRelease(UnsafeRawPointer(session))
    }
}

private struct CUPSDestination {
    let id: String
    let isDefault: Bool
    let state: Int?
    let acceptingJobs: Bool?
    let stateReasons: [String]
    let deviceURI: String?
    let makeAndModel: String?
    let consumables: [PrinterConsumable]
}

nonisolated final class MacPrintSystem: PrintSystem {
    private static let ppdReadLock = NSLock()

    func listPrinters() throws -> [SystemPrinter] {
        cupsDestinations().map { destination in
            let displayName = NSPrinter(name: destination.id)?.name ?? destination.id

            guard let printer = PMPrinterCreateFromPrinterID(destination.id as CFString) else {
                let assessment = PrinterHealthEvaluator.assess(
                    state: destination.state,
                    acceptingJobs: destination.acceptingJobs,
                    stateReasons: destination.stateReasons,
                    consumables: destination.consumables,
                    driverAvailable: false
                )
                return SystemPrinter(
                    id: destination.id,
                    name: displayName,
                    isDefault: destination.isDefault,
                    state: .unavailable,
                    papers: [],
                    health: assessment.level,
                    healthDetails: assessment.details,
                    deviceURI: destination.deviceURI
                )
            }
            defer { PMRelease(UnsafeRawPointer(printer)) }

            let assessment = PrinterHealthEvaluator.assess(
                state: destination.state,
                acceptingJobs: destination.acceptingJobs,
                stateReasons: destination.stateReasons,
                consumables: destination.consumables,
                driverAvailable: true
            )
            var details = assessment.details
            var papers: [PaperSize] = []
            do {
                papers = try paperSizes(for: printer)
            } catch {
                details.append("无法读取纸张列表")
            }

            return SystemPrinter(
                id: destination.id,
                name: displayName,
                isDefault: destination.isDefault,
                state: queueState(for: printer),
                papers: papers,
                health: assessment.level,
                healthDetails: details,
                deviceURI: destination.deviceURI
            )
        }
    }

    func advancedOptions(for printerID: String) throws -> [PrinterAdvancedOption] {
        guard let printer = PMPrinterCreateFromPrinterID(printerID as CFString) else {
            throw PrintSystemError.printerNotFound(printerID)
        }
        defer { PMRelease(UnsafeRawPointer(printer)) }

        guard let text = try ppdText(for: printer) else { return [] }
        return PrinterAdvancedOptionParser.parse(text)
    }

    func submitPDF(at url: URL, settings: BatchPrintSettings, trackingName: String) throws {
        let job = try makePrintJob(settings: settings, trackingName: trackingName)
        try check(
            PMPrinterPrintWithFile(
                job.printer,
                job.printSettings,
                job.pageFormat,
                "application/pdf" as CFString,
                url as CFURL
            ),
            "提交打印任务"
        )
    }

    func makePrintJob(settings: BatchPrintSettings, trackingName: String? = nil) throws -> PreparedMacPrintJob {
        var ownsObjects = true
        let session = try makeSession()
        defer { if ownsObjects { PMRelease(UnsafeRawPointer(session)) } }

        guard let printer = PMPrinterCreateFromPrinterID(settings.printerID as CFString) else {
            throw PrintSystemError.printerNotFound(settings.printerID)
        }
        defer { if ownsObjects { PMRelease(UnsafeRawPointer(printer)) } }

        try check(PMSessionSetCurrentPMPrinter(session, printer), "设置当前打印机")

        var printSettings: PMPrintSettings?
        try check(PMCreatePrintSettings(&printSettings), "创建打印设置")
        guard let printSettings else {
            throw PrintSystemError.operationFailed("创建打印设置", status: -1)
        }
        defer { if ownsObjects { PMRelease(UnsafeRawPointer(printSettings)) } }

        try check(PMSessionDefaultPrintSettings(session, printSettings), "读取默认打印设置")
        if let trackingName {
            try check(PMPrintSettingsSetJobName(printSettings, trackingName as CFString), "设置队列任务名称")
        }
        try check(PMSetCopies(printSettings, UInt32(settings.copies), false), "设置打印份数")
        try check(PMSetCollate(printSettings, true), "设置逐份打印")
        try check(PMSetDuplex(printSettings, duplexValue(for: settings.duplexMode)), "设置单双面")

        for (key, value) in settings.advancedOptions.sorted(by: { $0.key < $1.key }) {
            guard !key.isEmpty, !value.isEmpty else { continue }
            try check(
                PMPrintSettingsSetValue(printSettings, key as CFString, value as CFString, false),
                "设置高级选项 \(key)"
            )
        }
        switch settings.colorMode {
        case .blackAndWhite:
            try check(
                PMPrintSettingsSetValue(printSettings, "ColorModel" as CFString, "Gray" as CFString, false),
                "设置黑白打印"
            )
        case .color:
            guard let ppd = try ppdText(for: printer),
                  let colorChoice = PrinterAdvancedOptionParser.colorChoice(in: ppd) else {
                throw PrintSystemError.colorModeUnavailable(settings.printerID)
            }
            try check(
                PMPrintSettingsSetValue(
                    printSettings,
                    "ColorModel" as CFString,
                    colorChoice.value as CFString,
                    false
                ),
                "设置彩色打印"
            )
        }

        try check(
            PMPrintSettingsSetValue(
                printSettings,
                "com.apple.print.PageToPaperMappingType" as CFString,
                NSNumber(value: kPMPageToPaperMappingScaleToFit.rawValue),
                false
            ),
            "设置等比纸张适配"
        )
        try check(
            PMPrintSettingsSetValue(
                printSettings,
                "com.apple.print.PageToPaperMappingAllowScalingUp" as CFString,
                kCFBooleanFalse,
                false
            ),
            "禁止放大页面"
        )
        try check(
            PMPrintSettingsSetValue(printSettings, "fit-to-page" as CFString, "true" as CFString, false),
            "设置自动旋转与居中"
        )

        var pageFormat: PMPageFormat?
        defer {
            if ownsObjects, let pageFormat {
                PMRelease(UnsafeRawPointer(pageFormat))
            }
        }
        if settings.paperID.isEmpty {
            try check(PMCreatePageFormat(&pageFormat), "创建页面格式")
            guard let pageFormat else {
                throw PrintSystemError.operationFailed("创建页面格式", status: -1)
            }
            try check(PMSessionDefaultPageFormat(session, pageFormat), "读取默认页面格式")
            try applyOrientation(settings.orientation, to: pageFormat)
        } else {
            guard let paper = try findPaper(id: settings.paperID, printer: printer) else {
                throw PrintSystemError.paperNotFound(settings.paperID)
            }
            try check(PMCreatePageFormatWithPMPaper(&pageFormat, paper), "设置纸张")
            guard let pageFormat else {
                throw PrintSystemError.operationFailed("设置纸张", status: -1)
            }
            try applyOrientation(settings.orientation, to: pageFormat)
        }

        guard let resolvedPageFormat = pageFormat else {
            throw PrintSystemError.operationFailed("创建页面格式", status: -1)
        }
        try check(PMSessionValidatePrintSettings(session, printSettings, nil), "验证打印设置")
        try check(PMSessionValidatePageFormat(session, resolvedPageFormat, nil), "验证页面格式")

        ownsObjects = false
        return PreparedMacPrintJob(
            session: session,
            printer: printer,
            printSettings: printSettings,
            pageFormat: resolvedPageFormat
        )
    }

    private func makeSession() throws -> PMPrintSession {
        var session: PMPrintSession?
        try check(PMCreateSession(&session), "创建打印会话")
        guard let session else {
            throw PrintSystemError.operationFailed("创建打印会话", status: -1)
        }
        return session
    }

    private func ppdText(for printer: PMPrinter) throws -> String? {
        Self.ppdReadLock.lock()
        defer { Self.ppdReadLock.unlock() }

        var urlRef: Unmanaged<CFURL>?
        try check(
            PMPrinterCopyDescriptionURL(printer, kPMPPDDescriptionType as CFString, &urlRef),
            "读取打印机描述文件"
        )
        guard let url = urlRef?.takeRetainedValue() as URL? else { return nil }

        defer {
            let temporaryPath = FileManager.default.temporaryDirectory.standardizedFileURL.path
            if url.standardizedFileURL.path.hasPrefix(temporaryPath) {
                try? FileManager.default.removeItem(at: url)
            }
        }

        let data = try Data(contentsOf: url)
        return String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .isoLatin1)
    }

    private func cupsDestinations() -> [CUPSDestination] {
        var destinations: UnsafeMutablePointer<cups_dest_t>?
        let count = Int(cupsGetDests(&destinations))
        guard count > 0, let destinations else { return [] }
        defer { cupsFreeDests(Int32(count), destinations) }

        return (0..<count).compactMap { index -> CUPSDestination? in
            let destination = destinations[index]
            guard let name = destination.name else { return nil }

            var options: [String: String] = [:]
            if let optionList = destination.options {
                for optionIndex in 0..<Int(destination.num_options) {
                    let option = optionList[optionIndex]
                    guard let optionName = option.name, let optionValue = option.value else { continue }
                    options[String(cString: optionName)] = String(cString: optionValue)
                }
            }

            return CUPSDestination(
                id: String(cString: name),
                isDefault: destination.is_default != 0,
                state: options["printer-state"].flatMap(Int.init),
                acceptingJobs: options["printer-is-accepting-jobs"].map { $0.lowercased() == "true" },
                stateReasons: splitList(options["printer-state-reasons"]),
                deviceURI: options["device-uri"],
                makeAndModel: options["printer-make-and-model"],
                consumables: consumables(from: options)
            )
        }
    }

    private func splitList(_ value: String?) -> [String] {
        guard let value, !value.isEmpty else { return [] }
        return value.split(separator: ",").map {
            unescape(String($0).trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    private func consumables(from options: [String: String]) -> [PrinterConsumable] {
        let names = splitList(options["marker-names"])
        guard !names.isEmpty else { return [] }
        let levels = splitList(options["marker-levels"]).compactMap(Int.init)
        let types = splitList(options["marker-types"])
        let lowLevels = splitList(options["marker-low-levels"]).compactMap(Int.init)

        return names.enumerated().map { index, name in
            let rawLevel = index < levels.count ? levels[index] : nil
            let type = index < types.count ? types[index] : nil
            return PrinterConsumable(
                name: localizedConsumableName(name, type: type),
                level: rawLevel.flatMap { $0 >= 0 ? $0 : nil },
                type: type,
                lowLevel: index < lowLevels.count ? lowLevels[index] : nil
            )
        }
    }

    private func unescape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\ ", with: " ")
            .replacingOccurrences(of: "\\,", with: ",")
            .replacingOccurrences(of: "\\\\", with: "\\")
    }

    private func localizedConsumableName(_ name: String, type: String?) -> String {
        let lowercased = name.lowercased()
        let color: String?
        if lowercased.contains("black") {
            color = "黑色"
        } else if lowercased.contains("cyan") {
            color = "青色"
        } else if lowercased.contains("magenta") {
            color = "品红"
        } else if lowercased.contains("yellow") {
            color = "黄色"
        } else {
            color = nil
        }

        guard let color else { return name }
        let isInk = type?.lowercased().contains("ink") == true
        return color + (isInk ? "墨水" : "墨粉")
    }

    private func papers(from list: CFArray) -> [PMPaper] {
        (0..<CFArrayGetCount(list)).map { index in
            unsafeBitCast(CFArrayGetValueAtIndex(list, index), to: PMPaper.self)
        }
    }

    private func queueState(for printer: PMPrinter) -> PrinterQueueState {
        var state = PMPrinterState()
        guard PMPrinterGetState(printer, &state) == noErr else { return .unknown }
        switch state {
        case PMPrinterState(kPMPrinterIdle): return .idle
        case PMPrinterState(kPMPrinterProcessing): return .processing
        case PMPrinterState(kPMPrinterStopped): return .stopped
        default: return .unknown
        }
    }

    private func paperSizes(for printer: PMPrinter) throws -> [PaperSize] {
        var list: Unmanaged<CFArray>?
        try check(PMPrinterGetPaperList(printer, &list), "读取纸张列表")
        guard let list else { return [] }
        return papers(from: list.takeUnretainedValue()).compactMap { paper in
            var identifier: Unmanaged<CFString>?
            guard PMPaperGetID(paper, &identifier) == noErr,
                  let id = identifier?.takeUnretainedValue() as String? else { return nil }

            var localizedName: Unmanaged<CFString>?
            _ = PMPaperCreateLocalizedName(paper, printer, &localizedName)
            var width = 0.0
            var height = 0.0
            _ = PMPaperGetWidth(paper, &width)
            _ = PMPaperGetHeight(paper, &height)

            return PaperSize(
                id: id,
                name: localizedName?.takeRetainedValue() as String? ?? id,
                width: width,
                height: height
            )
        }
    }

    private func findPaper(id: String, printer: PMPrinter) throws -> PMPaper? {
        var list: Unmanaged<CFArray>?
        try check(PMPrinterGetPaperList(printer, &list), "读取纸张列表")
        guard let list else { return nil }
        return papers(from: list.takeUnretainedValue()).first(where: { paper in
            var identifier: Unmanaged<CFString>?
            PMPaperGetID(paper, &identifier)
            return identifier?.takeUnretainedValue() as String? == id
        })
    }

    private func applyOrientation(_ orientation: PrintOrientation, to format: PMPageFormat) throws {
        switch orientation {
        case .automatic:
            break
        case .portrait:
            try check(PMSetOrientation(format, PMOrientation(kPMPortrait), false), "设置纵向")
        case .landscape:
            try check(PMSetOrientation(format, PMOrientation(kPMLandscape), false), "设置横向")
        }
    }

    private func duplexValue(for mode: PrintDuplexMode) -> PMDuplexMode {
        switch mode {
        case .singleSided: return PMDuplexMode(kPMDuplexNone)
        case .doubleSidedLongEdge: return PMDuplexMode(kPMDuplexNoTumble)
        }
    }

    private func check(_ status: OSStatus, _ operation: String) throws {
        guard status == noErr else {
            throw PrintSystemError.operationFailed(operation, status: status)
        }
    }
}
