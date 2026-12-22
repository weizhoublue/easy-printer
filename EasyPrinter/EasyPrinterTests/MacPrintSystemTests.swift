import ApplicationServices
import CUPS
import XCTest
@testable import EasyPrinter

final class MacPrintSystemTests: XCTestCase {
    func testSystemPrintersAndPaperCapabilitiesCanBeRead() throws {
        let printers = try MacPrintSystem().listPrinters()

        var destinations: UnsafeMutablePointer<cups_dest_t>?
        let destinationCount = cupsGetDests(&destinations)
        defer {
            if let destinations { cupsFreeDests(destinationCount, destinations) }
        }

        guard !printers.isEmpty else {
            throw XCTSkip("No macOS printers are installed")
        }
        XCTAssertEqual(printers.count, Int(destinationCount), "Every CUPS destination should remain visible")
        XCTAssertTrue(printers.allSatisfy { !$0.id.isEmpty && !$0.name.isEmpty })
        XCTAssertTrue(printers.allSatisfy { $0.state != .unavailable || $0.papers.isEmpty })
        for printer in printers {
            print("Printer: \(printer.name), state: \(printer.state.rawValue), health: \(printer.health.rawValue), details: \(printer.effectiveDetails), papers: \(printer.papers.map(\.name))")
        }
    }

    func testPrintJobStoresRequestedOptionsWithoutSubmitting() throws {
        let printSystem = MacPrintSystem()
        let printers = try printSystem.listPrinters()
        guard let printer = printers.first(where: { $0.isDefault && $0.state != .unavailable })
                ?? printers.first(where: { $0.state != .unavailable }) else {
            throw XCTSkip("No available printer for the read-only PrintCore test")
        }
        guard let paper = printer.papers.first(where: { $0.id == "iso-a4" || $0.name == "A4" }) ?? printer.papers.first else {
            throw XCTSkip("The available printer exposes no paper sizes")
        }
        var settings = BatchPrintSettings()
        settings.printerID = printer.id
        settings.copies = 3
        settings.duplexMode = .doubleSidedLongEdge
        settings.paperID = paper.id
        settings.orientation = .landscape
        settings.advancedOptions = ["InputSlot": "2Tray", "Resolution": "1200dpi"]

        let trackingName = "EasyPrinter-test-batch-test-document-test-attempt"
        let job = try printSystem.makePrintJob(settings: settings, trackingName: trackingName)

        var jobName: Unmanaged<CFString>?
        XCTAssertEqual(PMPrintSettingsGetJobName(job.printSettings, &jobName), noErr)
        XCTAssertEqual(jobName?.takeUnretainedValue() as String?, trackingName)

        var inputSlot: Unmanaged<CFTypeRef>?
        XCTAssertEqual(PMPrintSettingsGetValue(job.printSettings, "InputSlot" as CFString, &inputSlot), noErr)
        XCTAssertEqual(inputSlot?.takeUnretainedValue() as? String, "2Tray")

        var resolution: Unmanaged<CFTypeRef>?
        XCTAssertEqual(PMPrintSettingsGetValue(job.printSettings, "Resolution" as CFString, &resolution), noErr)
        XCTAssertEqual(resolution?.takeUnretainedValue() as? String, "1200dpi")

        var colorModel: Unmanaged<CFTypeRef>?
        XCTAssertEqual(PMPrintSettingsGetValue(job.printSettings, "ColorModel" as CFString, &colorModel), noErr)
        XCTAssertEqual(colorModel?.takeUnretainedValue() as? String, "Gray")

        var copies = UInt32()
        XCTAssertEqual(PMGetCopies(job.printSettings, &copies), noErr)
        XCTAssertEqual(copies, 3)

        var collates = DarwinBoolean(false)
        XCTAssertEqual(PMGetCollate(job.printSettings, &collates), noErr)
        XCTAssertTrue(collates.boolValue)

        var duplex = PMDuplexMode()
        XCTAssertEqual(PMGetDuplex(job.printSettings, &duplex), noErr)
        XCTAssertEqual(duplex, PMDuplexMode(kPMDuplexNoTumble))

        var mappingValue: Unmanaged<CFTypeRef>?
        XCTAssertEqual(
            PMPrintSettingsGetValue(
                job.printSettings,
                "com.apple.print.PageToPaperMappingType" as CFString,
                &mappingValue
            ),
            noErr
        )
        XCTAssertEqual(
            (mappingValue?.takeUnretainedValue() as? NSNumber)?.uint32Value,
            kPMPageToPaperMappingScaleToFit.rawValue
        )

        var allowScalingUpValue: Unmanaged<CFTypeRef>?
        XCTAssertEqual(
            PMPrintSettingsGetValue(
                job.printSettings,
                "com.apple.print.PageToPaperMappingAllowScalingUp" as CFString,
                &allowScalingUpValue
            ),
            noErr
        )
        XCTAssertEqual(allowScalingUpValue?.takeUnretainedValue() as? NSNumber, false as NSNumber)

        var fitToPageValue: Unmanaged<CFTypeRef>?
        XCTAssertEqual(
            PMPrintSettingsGetValue(job.printSettings, "fit-to-page" as CFString, &fitToPageValue),
            noErr
        )
        XCTAssertEqual(fitToPageValue?.takeUnretainedValue() as? String, "true")

        var orientation = PMOrientation()
        XCTAssertEqual(PMGetOrientation(job.pageFormat, &orientation), noErr)
        XCTAssertEqual(orientation, PMOrientation(kPMLandscape))

        var actualPaper: PMPaper?
        XCTAssertEqual(PMGetPageFormatPaper(job.pageFormat, &actualPaper), noErr)
        let resolvedPaper = try XCTUnwrap(actualPaper)
        var identifier: Unmanaged<CFString>?
        XCTAssertEqual(PMPaperGetID(resolvedPaper, &identifier), noErr)
        XCTAssertEqual(identifier?.takeUnretainedValue() as String?, paper.id)
    }

    func testColorPrintJobStoresRecognizedColorModelWithoutSubmitting() throws {
        let printSystem = MacPrintSystem()
        let printers = try printSystem.listPrinters()

        for printer in printers where printer.state != .unavailable {
            let settings = BatchPrintSettings(printerID: printer.id, colorMode: .color)
            do {
                let job = try printSystem.makePrintJob(settings: settings)
                var colorModel: Unmanaged<CFTypeRef>?
                XCTAssertEqual(
                    PMPrintSettingsGetValue(job.printSettings, "ColorModel" as CFString, &colorModel),
                    noErr
                )
                let value = try XCTUnwrap(colorModel?.takeUnretainedValue() as? String)
                XCTAssertFalse(["gray", "grey", "monochrome", "blackandwhite"].contains(value.lowercased()))
                return
            } catch PrintSystemError.colorModeUnavailable {
                continue
            }
        }

        throw XCTSkip("No installed printer exposes a recognized color ColorModel choice")
    }

    func testAdvancedOptionsCanBeReadFromInstalledPrinter() throws {
        let printSystem = MacPrintSystem()
        let printers = try printSystem.listPrinters()
        guard let printer = printers.first(where: { $0.state != .unavailable }) else {
            throw XCTSkip("No available printer to read a PPD from")
        }

        let options = try printSystem.advancedOptions(for: printer.id)

        XCTAssertFalse(options.isEmpty, "Expected driver options for \(printer.name)")
        XCTAssertTrue(options.allSatisfy { $0.choices.count >= 2 })
        XCTAssertFalse(options.contains { ["PageSize", "PageRegion", "Duplex", "ColorModel", "Copies", "Collate"].contains($0.keyword) })
        XCTAssertFalse(options.contains { $0.group?.lowercased().contains("installable") == true })
        for option in options {
            print("Advanced option: \(option.displayTitle) [\(option.keyword)] default=\(option.defaultValue ?? "nil") choices=\(option.choices.map(\.title))")
        }
    }
}
