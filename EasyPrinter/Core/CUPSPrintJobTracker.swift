import CUPS
import Foundation

nonisolated struct TrackedPrintJob: Equatable, Sendable {
    let id: Int
    let state: PrintJobQueueState
}

nonisolated protocol PrintJobTracking: Sendable {
    func findJob(printerID: String, trackingName: String, jobID: Int?) throws -> TrackedPrintJob?
}

nonisolated enum PrintJobTrackingError: Error, LocalizedError {
    case queryFailed(String)

    var errorDescription: String? {
        switch self {
        case .queryFailed(let message): return "读取打印队列失败：\(message)"
        }
    }
}

nonisolated struct CUPSPrintJobTracker: PrintJobTracking {
    func findJob(printerID: String, trackingName: String, jobID: Int?) throws -> TrackedPrintJob? {
        var jobs: UnsafeMutablePointer<cups_job_t>?
        let count = Int(cupsGetJobs(&jobs, printerID, 1, CUPS_WHICHJOBS_ALL))
        guard count >= 0 else {
            let message = cupsLastErrorString().map { String(cString: $0) } ?? "未知 CUPS 错误"
            throw PrintJobTrackingError.queryFailed(message)
        }
        guard count > 0, let jobs else { return nil }
        defer { cupsFreeJobs(Int32(count), jobs) }

        for index in 0..<count {
            let job = jobs[index]
            let matches = jobID.map { Int(job.id) == $0 }
                ?? (job.title.map { String(cString: $0) } == trackingName)
            if matches {
                return TrackedPrintJob(id: Int(job.id), state: queueState(for: job.state))
            }
        }
        return nil
    }

    private func queueState(for state: ipp_jstate_t) -> PrintJobQueueState {
        switch state {
        case IPP_JSTATE_PENDING: return .pending
        case IPP_JSTATE_HELD: return .held
        case IPP_JSTATE_PROCESSING: return .processing
        case IPP_JSTATE_STOPPED: return .stopped
        case IPP_JSTATE_CANCELED: return .cancelled
        case IPP_JSTATE_ABORTED: return .aborted
        case IPP_JSTATE_COMPLETED: return .completed
        default: return .unavailable("CUPS 返回了无法识别的任务状态。")
        }
    }
}
