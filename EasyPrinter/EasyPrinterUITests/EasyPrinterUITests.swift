//
//  EasyPrinterUITests.swift
//  EasyPrinterUITests
//
//  Created by Weizhou Lan on 12/8/26.
//

import XCTest

final class EasyPrinterUITests: XCTestCase {

    override func setUpWithError() throws {
        // Put setup code here. This method is called before the invocation of each test method in the class.

        // In UI tests it is usually best to stop immediately when a failure occurs.
        continueAfterFailure = false

        // In UI tests it’s important to set the initial state - such as interface orientation - required for your tests before they run. The setUp method is a good place to do this.
    }

    override func tearDownWithError() throws {
        // Put teardown code here. This method is called after the invocation of each test method in the class.
    }

    @MainActor
    private func launchApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launch()
        if !app.windows.firstMatch.waitForExistence(timeout: 2) {
            app.menuBars.menuBarItems["File"].click()
            app.menuItems["New Easy Printer Window"].click()
        }
        return app
    }

    @MainActor
    func testPrinterDetailsAreCollapsedByDefaultAndCanBeExpanded() throws {
        let app = launchApp()

        let expandButton = app.buttons["展开打印机详情"]
        guard expandButton.waitForExistence(timeout: 5), expandButton.isHittable else {
            throw XCTSkip("No installed printers are available for the expansion test")
        }
        let details = app.descendants(matching: .any)
            .matching(identifier: "PrinterOverviewDetails")
            .firstMatch

        XCTAssertFalse(details.exists)
        expandButton.click()
        XCTAssertTrue(details.waitForExistence(timeout: 2))
        XCTAssertTrue(app.buttons["收起打印机详情"].exists)

        app.buttons["收起打印机详情"].click()
        XCTAssertFalse(details.exists)
    }

    @MainActor
    func testWordBackendStatusAreasOpenVersionDetails() {
        let app = launchApp()

        for identifier in ["LibreOfficeStatusButton", "WordCraftStatusButton"] {
            let button = app.buttons[identifier]
            XCTAssertTrue(button.waitForExistence(timeout: 5))

            button.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).click()

            XCTAssertTrue(app.staticTexts["本机版本"].waitForExistence(timeout: 2))
            XCTAssertTrue(app.staticTexts["WordBackendInstalledVersion"].exists)
            XCTAssertTrue(app.staticTexts["在线最新版本"].exists)

            let comparison = app.descendants(matching: .any)
                .matching(identifier: "WordBackendVersionComparison")
                .firstMatch
            if !comparison.waitForExistence(timeout: 20) {
                XCTAssertTrue(app.staticTexts["WordBackendVersionError"].waitForExistence(timeout: 1))
            }

            app.buttons["关闭"].firstMatch.click()
            XCTAssertTrue(button.waitForExistence(timeout: 2))
        }
    }

    @MainActor
    func testVersionAndBuildNumberAreVisible() {
        let app = launchApp()

        let version = app.staticTexts["ApplicationVersion"]
        XCTAssertTrue(version.waitForExistence(timeout: 5))
        let versionText = version.value as? String
        XCTAssertNotNil(versionText?.range(
            of: #"^Easy Printer · 版本 .+ · 构建 .+$"#,
            options: .regularExpression
        ))
    }

    @MainActor
    func testLaunchPerformance() throws {
        // This measures how long it takes to launch your application.
        measure(metrics: [XCTApplicationLaunchMetric()]) {
            XCUIApplication().launch()
        }
    }
}
