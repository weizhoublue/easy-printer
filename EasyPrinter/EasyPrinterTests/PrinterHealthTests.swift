import XCTest
@testable import EasyPrinter

final class PrinterHealthTests: XCTestCase {
    func testIdleAcceptingPrinterIsHealthy() {
        let assessment = PrinterHealthEvaluator.assess(
            state: 3,
            acceptingJobs: true,
            stateReasons: ["none"],
            consumables: [],
            driverAvailable: true
        )

        XCTAssertEqual(assessment.level, .healthy)
        XCTAssertEqual(assessment.details, ["队列空闲"])
    }

    func testPausedQueueIsUnhealthy() {
        let assessment = PrinterHealthEvaluator.assess(
            state: 5,
            acceptingJobs: true,
            stateReasons: ["paused"],
            consumables: [],
            driverAvailable: true
        )

        XCTAssertEqual(assessment.level, .unhealthy)
        XCTAssertTrue(assessment.details.contains("打印队列已暂停"))
    }

    func testPaperJamIsUnhealthy() {
        let assessment = PrinterHealthEvaluator.assess(
            state: 3,
            acceptingJobs: true,
            stateReasons: ["media-jam"],
            consumables: [],
            driverAvailable: true
        )

        XCTAssertEqual(assessment.level, .unhealthy)
        XCTAssertTrue(assessment.details.contains("打印机卡纸"))
    }

    func testLowConsumableProducesWarning() {
        let assessment = PrinterHealthEvaluator.assess(
            state: 3,
            acceptingJobs: true,
            stateReasons: ["none"],
            consumables: [
                PrinterConsumable(name: "青色墨粉", level: 0, type: "toner", lowLevel: nil)
            ],
            driverAvailable: true
        )

        XCTAssertEqual(assessment.level, .warning)
        XCTAssertTrue(assessment.details.contains("青色墨粉已用尽"))
    }

    func testWasteTonerDoesNotAffectHealth() {
        let assessment = PrinterHealthEvaluator.assess(
            state: 3,
            acceptingJobs: true,
            stateReasons: ["none"],
            consumables: [
                PrinterConsumable(name: "废弃碳粉", level: 0, type: "waste-toner", lowLevel: nil)
            ],
            driverAvailable: true
        )

        XCTAssertEqual(assessment.level, .healthy)
        XCTAssertFalse(assessment.details.contains("废弃碳粉已用尽"))
    }

    func testMissingDriverTakesPrecedenceOverQueueState() {
        let assessment = PrinterHealthEvaluator.assess(
            state: 3,
            acceptingJobs: true,
            stateReasons: ["none"],
            consumables: [],
            driverAvailable: false
        )

        XCTAssertEqual(assessment.level, .unavailable)
        XCTAssertEqual(assessment.details.first, "系统打印驱动配置缺失（未找到 PPD），无法提交任务")
    }

    func testFailedNetworkProbeDowngradesHealthyPrinterToWarning() {
        let printer = SystemPrinter(
            id: "printer",
            name: "Printer",
            isDefault: true,
            state: .idle,
            papers: [],
            health: .healthy,
            healthDetails: ["队列空闲"],
            deviceURI: "lpd://printer.local/",
            networkStatus: .failed("连接超时")
        )

        XCTAssertEqual(printer.effectiveHealth, .warning)
        XCTAssertTrue(printer.effectiveDetails.contains("网络连接失败：连接超时"))
    }

    func testNetworkProbeTargetsUseSchemeDefaults() throws {
        let lpd = try XCTUnwrap(NetworkProbeTarget(deviceURI: "lpd://printer.local/"))
        XCTAssertEqual(lpd.host, "printer.local")
        XCTAssertEqual(lpd.port, 515)

        let ipp = try XCTUnwrap(NetworkProbeTarget(deviceURI: "ipp://printer.local/printers/office"))
        XCTAssertEqual(ipp.port, 631)

        let socket = try XCTUnwrap(NetworkProbeTarget(deviceURI: "socket://printer.local:9100"))
        XCTAssertEqual(socket.port, 9100)

        XCTAssertNil(NetworkProbeTarget(deviceURI: "dnssd://Printer._ipp._tcp.local./"))
        XCTAssertNil(NetworkProbeTarget(deviceURI: "usb://HP/Printer"))
        XCTAssertNil(NetworkProbeTarget(deviceURI: "socket://printer.local:70000"))
    }

    func testBonjourProbeTargetParsesServiceNameTypeAndDomain() throws {
        let target = try XCTUnwrap(BonjourProbeTarget(
            deviceURI: "dnssd://HP%20Smart%20Tank%20580-590%20series%20%5BF3FF21%5D._ipps._tcp.local./?uuid=123"
        ))

        XCTAssertEqual(target.name, "HP Smart Tank 580-590 series [F3FF21]")
        XCTAssertEqual(target.type, "_ipps._tcp")
        XCTAssertEqual(target.domain, "local")
        XCTAssertNil(BonjourProbeTarget(deviceURI: "lpd://printer.local/"))
        XCTAssertNil(BonjourProbeTarget(deviceURI: "dnssd://Printer/"))
        XCTAssertNil(BonjourProbeTarget(deviceURI: "dnssd://Printer._ipp._udp.local./"))
    }
}
