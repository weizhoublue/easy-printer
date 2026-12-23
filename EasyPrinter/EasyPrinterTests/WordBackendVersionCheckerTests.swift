import Foundation
import XCTest
@testable import EasyPrinter

final class WordBackendVersionCheckerTests: XCTestCase {
    func testInstalledVersionUsesApplicationShortVersion() {
        XCTAssertEqual(
            WordBackendVersionChecker.installedVersion(from: [
                "CFBundleShortVersionString": " 26.8.3.1 ",
                "CFBundleVersion": "1"
            ]),
            "26.8.3.1"
        )
        XCTAssertNil(WordBackendVersionChecker.installedVersion(from: [:]))
        XCTAssertNil(WordBackendVersionChecker.installedVersion(from: nil))
    }

    func testLibreOfficeVersionSelectsNumericLatestStableDirectory() throws {
        let html = """
        <a href="26.8.3/">26.8.3/</a>
        <a href="26.10.0/">26.10.0/</a>
        <a href="26.9.9/">26.9.9/</a>
        <a href="27.2.0.0.alpha1/">prerelease</a>
        <a href="../">Parent Directory</a>
        """

        let version = try WordBackendVersionChecker.latestVersion(
            from: Data(html.utf8),
            backend: .libreOffice
        )

        XCTAssertEqual(version, "26.10.0")
    }

    func testWordCraftVersionReadsLatestGitHubReleaseTag() throws {
        let data = Data(#"{"tag_name":"v0.21.0","prerelease":false}"#.utf8)

        let version = try WordBackendVersionChecker.latestVersion(
            from: data,
            backend: .wordCraft
        )

        XCTAssertEqual(version, "0.21.0")
    }

    func testInvalidOnlineVersionDataIsRejected() {
        XCTAssertThrowsError(try WordBackendVersionChecker.latestVersion(
            from: Data("<html>no releases</html>".utf8),
            backend: .libreOffice
        ))
        XCTAssertThrowsError(try WordBackendVersionChecker.latestVersion(
            from: Data(#"{"tag_name":"latest"}"#.utf8),
            backend: .wordCraft
        ))
    }

    func testVersionComparisonHandlesMissingAndMultipleComponents() {
        XCTAssertEqual(
            WordBackendVersionChecker.compareVersions("0.21", "0.21.0"),
            .orderedSame
        )
        XCTAssertEqual(
            WordBackendVersionChecker.compareVersions("26.8.3.1", "26.8.4"),
            .orderedAscending
        )
        XCTAssertEqual(
            WordBackendVersionChecker.compareVersions("26.10.0", "26.9.9"),
            .orderedDescending
        )
    }
}
