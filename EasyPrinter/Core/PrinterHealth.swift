import Foundation

nonisolated struct PrinterHealthAssessment: Equatable, Sendable {
    let level: PrinterHealth
    let details: [String]
}

nonisolated enum PrinterHealthEvaluator {
    static func assess(
        state: Int?,
        acceptingJobs: Bool?,
        stateReasons: [String],
        consumables: [PrinterConsumable],
        driverAvailable: Bool
    ) -> PrinterHealthAssessment {
        var details: [String] = []
        var level: PrinterHealth = .healthy
        var hasSevereIssue = false
        var hasCaution = false

        if let state {
            switch state {
            case 3:
                details.append("队列空闲")
            case 4:
                details.append("队列正在处理任务")
            case 5:
                details.append("队列已停止")
                hasSevereIssue = true
            default:
                details.append("队列状态代码 \(state)")
                level = .unknown
            }
        } else {
            details.append("无法读取队列状态")
            level = .unknown
        }

        if acceptingJobs == false {
            details.append("打印机当前不接受新任务")
            hasSevereIssue = true
        }

        for rawReason in stateReasons {
            let reason = rawReason.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !reason.isEmpty,
                  reason != "none",
                  !reason.hasPrefix("job-") else { continue }

            details.append(displayText(for: reason))

            switch severity(for: reason) {
            case .severe:
                hasSevereIssue = true
            case .caution:
                hasCaution = true
            }
        }

        for consumable in consumables {
            guard consumable.type?.lowercased() != "waste-toner",
                  let amount = consumable.level,
                  amount >= 0 else { continue }

            let threshold = consumable.lowLevel ?? 10
            if amount == 0 {
                details.append(consumableText(consumable, suffix: "已用尽"))
                hasCaution = true
            } else if amount <= threshold {
                details.append(consumableText(consumable, suffix: "余量 \(amount)%"))
                hasCaution = true
            }
        }

        if !driverAvailable {
            level = .unavailable
            details.insert("系统打印驱动配置缺失（未找到 PPD），无法提交任务", at: 0)
        } else if hasSevereIssue {
            level = .unhealthy
        } else if hasCaution, level != .unknown {
            level = .warning
        }

        var seen = Set<String>()
        details = details.filter { seen.insert($0).inserted }

        return PrinterHealthAssessment(level: level, details: details)
    }

    private enum ReasonSeverity {
        case severe
        case caution
    }

    private static func severity(for reason: String) -> ReasonSeverity {
        let severePrefixes = [
            "paused",
            "offline",
            "shutdown",
            "media-jam",
            "media-empty",
            "media-needed",
            "cover-open",
            "door-open",
            "input-tray-missing",
            "output-area-full",
            "marker-supply-empty",
            "toner-empty",
            "spool-area-full",
            "resources-are-not-ready",
            "marker-waste-full"
        ]
        if reason == "other" || severePrefixes.contains(where: { reason.hasPrefix($0) }) {
            return .severe
        }

        let cautionPrefixes = [
            "media-low",
            "toner-low",
            "marker-supply-low",
            "marker-waste-almost-full",
            "connecting-to-device"
        ]
        if cautionPrefixes.contains(where: { reason.hasPrefix($0) }) {
            return .caution
        }

        return .caution
    }

    private static func consumableText(_ consumable: PrinterConsumable, suffix: String) -> String {
        let separator = consumable.name.last?.isASCII == true ? " " : ""
        return "\(consumable.name)\(separator)\(suffix)"
    }

    private static func displayText(for reason: String) -> String {
        if reason.hasPrefix("media-jam") { return "打印机卡纸" }
        if reason.hasPrefix("media-empty") { return "打印机缺纸" }
        if reason.hasPrefix("media-needed") { return "打印机需要装纸" }
        if reason.hasPrefix("media-low") { return "纸张余量不足" }
        if reason.hasPrefix("offline") { return "打印机报告脱机" }
        if reason.hasPrefix("cover-open") { return "打印机盖板未关闭" }
        if reason.hasPrefix("door-open") { return "打印机门未关闭" }
        if reason.hasPrefix("input-tray-missing") { return "进纸盒缺失" }
        if reason.hasPrefix("output-area-full") { return "出纸区已满" }
        if reason.hasPrefix("marker-supply-empty") { return "耗材已用尽" }
        if reason.hasPrefix("marker-supply-low") { return "耗材余量不足" }
        if reason.hasPrefix("toner-empty") { return "墨粉已用尽" }
        if reason.hasPrefix("toner-low") { return "墨粉余量不足" }
        if reason.hasPrefix("marker-waste-full") { return "废粉盒已满" }
        if reason.hasPrefix("marker-waste-almost-full") { return "废粉盒将满" }
        if reason.hasPrefix("spool-area-full") { return "打印缓存已满" }
        if reason.hasPrefix("resources-are-not-ready") { return "打印机资源未就绪" }
        if reason.hasPrefix("connecting-to-device") { return "正在连接打印机" }

        switch reason {
        case "paused":
            return "打印队列已暂停"
        case "shutdown":
            return "打印机已关机"
        case "other":
            return "打印机报告其他异常"
        default:
            return "打印机报告：\(reason)"
        }
    }
}

nonisolated protocol PrinterConnectivityProbing: Sendable {
    func probe(deviceURI: String) async -> PrinterNetworkStatus
}
