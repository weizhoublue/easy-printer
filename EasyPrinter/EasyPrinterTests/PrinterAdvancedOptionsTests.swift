import XCTest
@testable import EasyPrinter

final class PrinterAdvancedOptionsTests: XCTestCase {
    func testPPDParserExtractsDriverOptionsAndExcludesCommonSettings() {
        let ppd = """
        *PPD-Adobe: "4.3"
        *OpenGroup: General/General
        *OpenUI *InputSlot/Input Slot: PickOne
        *DefaultInputSlot: 1Tray
        *InputSlot 1Tray/Tray 1: "<</MediaPosition 1>> setpagedevice"
        *InputSlot 2Tray/Tray 2: "<</MediaPosition 2>> setpagedevice"
        *CloseUI: *InputSlot
        *OpenUI *PageSize/Page Size: PickOne
        *DefaultPageSize: A4
        *PageSize A4/A4: "<</PageSize[595 842]>> setpagedevice"
        *PageSize Letter/US Letter: "<</PageSize[612 792]>> setpagedevice"
        *CloseUI: *PageSize
        *OpenGroup: InstallableOptions/Installable Options
        *OpenUI *OptionTray/Option Tray: PickOne
        *DefaultOptionTray: NotInstalled
        *OptionTray NotInstalled/Not Installed: ""
        *OptionTray Installed/Installed: ""
        *CloseUI: *OptionTray
        *CloseGroup: InstallableOptions
        *OpenUI *Resolution/Resolution: PickOne
        *DefaultResolution: 600dpi
        *Resolution 600dpi/600 dpi: "<</HWResolution[600 600]>> setpagedevice"
        *Resolution 1200dpi/1200 dpi: "<</HWResolution[1200 1200]>> setpagedevice"
        *CloseUI: *Resolution
        """

        let options = PrinterAdvancedOptionParser.parse(ppd)

        XCTAssertEqual(options.map(\.keyword), ["InputSlot", "Resolution"])
        XCTAssertEqual(options.first?.group, "常规")
        XCTAssertEqual(options.first?.title, "进纸盒")
        XCTAssertEqual(options.first?.choices.map(\.value), ["1Tray", "2Tray"])
        XCTAssertEqual(options.first?.choices.first?.title, "纸盒 1")
        XCTAssertEqual(options.first?.defaultValue, "1Tray")
        XCTAssertEqual(options.last?.defaultValue, "600dpi")
        XCTAssertFalse(options.contains { $0.keyword == "PageSize" })
        XCTAssertFalse(options.contains { $0.keyword == "OptionTray" })
    }

    func testColorChoiceUsesExplicitDriverColorValue() {
        let ppd = """
        *OpenUI *ColorModel/Color Mode: PickOne
        *DefaultColorModel: Gray
        *ColorModel Gray/Grayscale: ""
        *ColorModel RGB/Color: ""
        *CloseUI: *ColorModel
        """

        XCTAssertEqual(PrinterAdvancedOptionParser.colorChoice(in: ppd)?.value, "RGB")
        XCTAssertFalse(PrinterAdvancedOptionParser.parse(ppd).contains { $0.keyword == "ColorModel" })
    }

    func testColorChoiceAcceptsSingleColorValue() {
        let ppd = """
        *OpenUI *ColorModel/Color Mode: PickOne
        *DefaultColorModel: Color
        *ColorModel Color/Color: ""
        *CloseUI: *ColorModel
        """

        XCTAssertEqual(PrinterAdvancedOptionParser.colorChoice(in: ppd)?.value, "Color")
    }

    func testColorChoiceRequiresColorModelOption() {
        let ppd = """
        *OpenUI *HPColorMode/Color Mode: PickOne
        *DefaultHPColorMode: Color
        *HPColorMode Color/Color: ""
        *CloseUI: *HPColorMode
        """

        XCTAssertNil(PrinterAdvancedOptionParser.colorChoice(in: ppd))
    }

    func testColorChoiceRejectsMonochromeAndUnknownValues() {
        let monochrome = """
        *OpenUI *ColorModel/Color Mode: PickOne
        *DefaultColorModel: Gray
        *ColorModel Gray/Grayscale: ""
        *ColorModel Monochrome/Black Only: ""
        *CloseUI: *ColorModel
        """
        let unknown = """
        *OpenUI *ColorModel/Color Mode: PickOne
        *DefaultColorModel: VendorDefault
        *ColorModel VendorDefault/Vendor Default: ""
        *ColorModel VendorInk/Vendor Ink: ""
        *CloseUI: *ColorModel
        """

        XCTAssertNil(PrinterAdvancedOptionParser.colorChoice(in: monochrome))
        XCTAssertNil(PrinterAdvancedOptionParser.colorChoice(in: unknown))
    }

    func testPPDParserFallsBackToFirstChoiceWhenDefaultIsMissing() {
        let ppd = """
        *OpenUI *MediaType/Paper Type: PickOne
        *DefaultMediaType: MissingChoice
        *MediaType Plain/Plain: ""
        *MediaType Glossy/Glossy: ""
        *CloseUI: *MediaType
        """

        let options = PrinterAdvancedOptionParser.parse(ppd)

        XCTAssertEqual(options.count, 1)
        XCTAssertEqual(options.first?.defaultValue, "Plain")
    }

    func testAdvancedOptionNamesAndChoicesAreLocalized() {
        XCTAssertEqual(
            PrinterAdvancedOptionLocalizer.optionTitle(keyword: "MediaType", fallback: "Paper Type"),
            "纸张类型"
        )
        XCTAssertEqual(PrinterAdvancedOptionLocalizer.groupTitle("General"), "常规")
        XCTAssertEqual(
            PrinterAdvancedOptionLocalizer.choiceTitle(
                keyword: "StapleLocation",
                value: "2AtLeft",
                fallback: "2 at left"
            ),
            "左侧 2 处"
        )
        XCTAssertEqual(
            PrinterAdvancedOptionLocalizer.choiceTitle(
                keyword: "RIPunch",
                value: "2AtLeft",
                fallback: "2 at left"
            ),
            "左侧 2 孔"
        )
        XCTAssertEqual(
            PrinterAdvancedOptionLocalizer.choiceTitle(
                keyword: "OutputBin",
                value: "Tray3",
                fallback: "Tray 3"
            ),
            "纸盒 3"
        )
    }

    func testDisplayTitleDoesNotRepeatGroupPrefix() {
        let grouped = PrinterAdvancedOption(
            keyword: "RIJobType",
            title: "作业日志：作业类型",
            group: "作业日志",
            choices: [],
            defaultValue: nil
        )
        XCTAssertEqual(grouped.displayTitle, "作业日志：作业类型")

        let plain = PrinterAdvancedOption(
            keyword: "InputSlot",
            title: "进纸盒",
            group: "常规",
            choices: [],
            defaultValue: nil
        )
        XCTAssertEqual(plain.displayTitle, "常规：进纸盒")
    }

    func testBatchPrintSettingsDecodesLegacyJSONWithoutAdvancedOptions() throws {
        let json = """
        {"printerID":"p","colorMode":"color","copies":2,"duplexMode":"singleSided","paperID":"iso-a4","orientation":"landscape"}
        """
        let settings = try JSONDecoder().decode(
            BatchPrintSettings.self,
            from: Data(json.utf8)
        )

        XCTAssertEqual(settings.printerID, "p")
        XCTAssertEqual(settings.colorMode, .color)
        XCTAssertEqual(settings.copies, 2)
        XCTAssertEqual(settings.paperID, "iso-a4")
        XCTAssertEqual(settings.orientation, .landscape)
        XCTAssertTrue(settings.advancedOptions.isEmpty)
    }

    func testBatchPrintSettingsRoundTripsAdvancedOptions() throws {
        let settings = BatchPrintSettings(
            printerID: "printer",
            advancedOptions: ["InputSlot": "2Tray", "Resolution": "1200dpi"]
        )

        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(BatchPrintSettings.self, from: data)

        XCTAssertEqual(decoded.advancedOptions, settings.advancedOptions)
    }
}
