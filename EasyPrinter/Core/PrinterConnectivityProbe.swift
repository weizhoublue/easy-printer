import Foundation
import Network

nonisolated struct NetworkProbeTarget: Equatable, Sendable {
    let host: String
    let port: UInt16

    init?(deviceURI: String) {
        guard let components = URLComponents(string: deviceURI),
              let scheme = components.scheme?.lowercased(),
              let host = components.host,
              !host.isEmpty else { return nil }

        let defaultPort: Int
        switch scheme {
        case "lpd":
            defaultPort = 515
        case "ipp", "ipps":
            defaultPort = 631
        case "socket":
            defaultPort = 9100
        case "http":
            defaultPort = 80
        case "https":
            defaultPort = 443
        default:
            return nil
        }

        guard let port = UInt16(exactly: components.port ?? defaultPort) else {
            return nil
        }
        self.host = host
        self.port = port
    }
}

nonisolated struct CUPSPrinterConnectivityProbe: PrinterConnectivityProbing {
    func probe(deviceURI: String) async -> PrinterNetworkStatus {
        guard !deviceURI.isEmpty else {
            return .unsupported("没有可探测的设备地址")
        }
        guard let target = NetworkProbeTarget(deviceURI: deviceURI),
              let port = NWEndpoint.Port(rawValue: target.port) else {
            return .unsupported(unsupportedMessage(for: deviceURI))
        }

        let startedAt = Date()
        let queue = DispatchQueue(label: "local.easyprinter.printer-connectivity")
        return await withCheckedContinuation { continuation in
            let connection = NWConnection(
                host: NWEndpoint.Host(target.host),
                port: port,
                using: .tcp
            )
            let session = ProbeSession(
                connection: connection,
                continuation: continuation,
                startedAt: startedAt
            )

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    session.finish(.reachable(latencyMilliseconds: session.elapsedMilliseconds))
                case .failed(let error):
                    session.finish(.failed(error.localizedDescription))
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 2) {
                session.finish(.failed("连接超时"))
            }
        }
    }

    private func unsupportedMessage(for deviceURI: String) -> String {
        let scheme = URLComponents(string: deviceURI)?.scheme?.lowercased() ?? ""
        switch scheme {
        case "dnssd":
            return "Bonjour 设备由系统直接发现，未做网络探测"
        case "usb", "ipp-usb":
            return "USB 设备由系统连接，未做网络探测"
        default:
            return "未知设备地址，未做网络探测"
        }
    }
}

nonisolated private final class ProbeSession: @unchecked Sendable {
    private let lock = NSLock()
    private let connection: NWConnection
    private let continuation: CheckedContinuation<PrinterNetworkStatus, Never>
    private let startedAt: Date
    private var finished = false

    init(
        connection: NWConnection,
        continuation: CheckedContinuation<PrinterNetworkStatus, Never>,
        startedAt: Date
    ) {
        self.connection = connection
        self.continuation = continuation
        self.startedAt = startedAt
    }

    var elapsedMilliseconds: Int {
        Int(Date().timeIntervalSince(startedAt) * 1000)
    }

    func finish(_ status: PrinterNetworkStatus) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        lock.unlock()

        connection.cancel()
        continuation.resume(returning: status)
    }
}
