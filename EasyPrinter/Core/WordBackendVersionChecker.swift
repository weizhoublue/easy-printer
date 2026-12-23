import Foundation

nonisolated enum WordBackend: String, Identifiable, Sendable {
    case libreOffice
    case wordCraft

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .libreOffice: "LibreOffice"
        case .wordCraft: "WordCraft"
        }
    }

    var applicationURL: URL {
        switch self {
        case .libreOffice:
            URL(fileURLWithPath: "/Applications/LibreOffice.app")
        case .wordCraft:
            URL(fileURLWithPath: "/Applications/WordCraft.app")
        }
    }

    var versionURL: URL {
        switch self {
        case .libreOffice:
            URL(string: "https://download.documentfoundation.org/libreoffice/stable/")!
        case .wordCraft:
            URL(string: "https://api.github.com/repos/storytold/wordcraft/releases/latest")!
        }
    }

    var releasePageURL: URL {
        switch self {
        case .libreOffice:
            URL(string: "https://www.libreoffice.org/download/")!
        case .wordCraft:
            URL(string: "https://github.com/storytold/wordcraft/releases/latest")!
        }
    }
}

nonisolated struct WordBackendVersionChecker: Sendable {
    enum VersionError: LocalizedError {
        case invalidResponse(Int?)
        case invalidData

        var errorDescription: String? {
            switch self {
            case .invalidResponse(let statusCode):
                if let statusCode {
                    return "在线版本服务返回错误（HTTP \(statusCode)）"
                }
                return "在线版本服务返回了无效响应"
            case .invalidData:
                return "在线版本服务返回了无法识别的版本信息"
            }
        }
    }

    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func installedVersion(for backend: WordBackend) -> String? {
        Self.installedVersion(from: Bundle(url: backend.applicationURL)?.infoDictionary)
    }

    static func installedVersion(from infoDictionary: [String: Any]?) -> String? {
        guard let version = infoDictionary?["CFBundleShortVersionString"] as? String else {
            return nil
        }
        let trimmed = version.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    func latestVersion(for backend: WordBackend) async throws -> String {
        var request = URLRequest(url: backend.versionURL)
        request.timeoutInterval = 15
        request.setValue("application/json, text/html", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        let statusCode = (response as? HTTPURLResponse)?.statusCode
        guard let httpResponse = response as? HTTPURLResponse,
              (200...299).contains(httpResponse.statusCode) else {
            throw VersionError.invalidResponse(statusCode)
        }
        return try Self.latestVersion(from: data, backend: backend)
    }

    static func latestVersion(from data: Data, backend: WordBackend) throws -> String {
        switch backend {
        case .libreOffice:
            return try parseLibreOfficeVersion(from: data)
        case .wordCraft:
            return try parseWordCraftVersion(from: data)
        }
    }

    static func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let lhsComponents = lhs.split(separator: ".").map { Int($0) ?? 0 }
        let rhsComponents = rhs.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0..<max(lhsComponents.count, rhsComponents.count) {
            let lhsValue = index < lhsComponents.count ? lhsComponents[index] : 0
            let rhsValue = index < rhsComponents.count ? rhsComponents[index] : 0
            if lhsValue < rhsValue { return .orderedAscending }
            if lhsValue > rhsValue { return .orderedDescending }
        }
        return .orderedSame
    }

    private static func parseWordCraftVersion(from data: Data) throws -> String {
        struct Release: Decodable {
            let tagName: String

            enum CodingKeys: String, CodingKey {
                case tagName = "tag_name"
            }
        }

        let release = try JSONDecoder().decode(Release.self, from: data)
        let version = release.tagName.hasPrefix("v")
            ? String(release.tagName.dropFirst())
            : release.tagName
        guard isVersionNumber(version) else { throw VersionError.invalidData }
        return version
    }

    private static func parseLibreOfficeVersion(from data: Data) throws -> String {
        guard let html = String(data: data, encoding: .utf8) else {
            throw VersionError.invalidData
        }
        let pattern = #"href="([0-9]+(?:\.[0-9]+)+)/?""#
        let regex = try NSRegularExpression(pattern: pattern)
        let range = NSRange(html.startIndex..<html.endIndex, in: html)
        let versions = regex.matches(in: html, range: range).compactMap { match -> String? in
            guard let versionRange = Range(match.range(at: 1), in: html) else { return nil }
            return String(html[versionRange])
        }
        guard let latest = versions.max(by: {
            compareVersions($0, $1) == .orderedAscending
        }) else {
            throw VersionError.invalidData
        }
        return latest
    }

    private static func isVersionNumber(_ value: String) -> Bool {
        let components = value.split(separator: ".", omittingEmptySubsequences: false)
        return (2...4).contains(components.count)
            && components.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isNumber) }
    }
}
