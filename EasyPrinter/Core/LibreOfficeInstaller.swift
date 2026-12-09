import Foundation

nonisolated struct LibreOfficeInstallResult: Sendable {
    let succeeded: Bool
    let message: String
}

nonisolated struct LibreOfficeInstaller: Sendable {
    static var brewExecutableURL: URL? {
        ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"]
            .map { URL(fileURLWithPath: $0) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    static var hasHomebrew: Bool {
        brewExecutableURL != nil
    }

    func install() -> LibreOfficeInstallResult {
        guard let brewURL = Self.brewExecutableURL else {
            return LibreOfficeInstallResult(
                succeeded: false,
                message: "未找到 Homebrew。请使用官方安装包安装 LibreOffice。"
            )
        }

        let fileManager = FileManager.default
        let logURL = fileManager.temporaryDirectory
            .appendingPathComponent("EasyPrinterLibreOfficeInstall-\(UUID().uuidString).log")
        fileManager.createFile(atPath: logURL.path, contents: nil)
        defer { try? fileManager.removeItem(at: logURL) }

        guard let logHandle = try? FileHandle(forWritingTo: logURL) else {
            return LibreOfficeInstallResult(succeeded: false, message: "无法创建安装日志。")
        }
        defer { try? logHandle.close() }

        let process = Process()
        process.executableURL = brewURL
        process.arguments = ["install", "--cask", "libreoffice"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = logHandle
        process.standardError = logHandle
        process.environment = {
            var environment = ProcessInfo.processInfo.environment
            let path = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
            environment["PATH"] = path
            environment["HOMEBREW_NO_AUTO_UPDATE"] = "1"
            environment["HOMEBREW_NO_ENV_HINTS"] = "1"
            return environment
        }()

        let completion = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in
            completion.signal()
        }

        do {
            try process.run()
        } catch {
            return LibreOfficeInstallResult(
                succeeded: false,
                message: "无法启动 Homebrew：\(error.localizedDescription)"
            )
        }

        if completion.wait(timeout: .now() + 900) == .timedOut {
            process.terminate()
            _ = completion.wait(timeout: .now() + 5)
            return LibreOfficeInstallResult(succeeded: false, message: "Homebrew 安装超时。")
        }

        try? logHandle.synchronize()
        let log = (try? String(contentsOf: logURL, encoding: .utf8)) ?? ""
        let tail = log
            .split(separator: "\n")
            .suffix(8)
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if process.terminationStatus == 0 {
            return LibreOfficeInstallResult(
                succeeded: true,
                message: "Homebrew 安装命令已完成。"
            )
        }

        return LibreOfficeInstallResult(
            succeeded: false,
            message: tail.isEmpty
                ? "Homebrew 安装失败（退出码 \(process.terminationStatus)）。"
                : "Homebrew 安装失败（退出码 \(process.terminationStatus)）：\n\(tail)"
        )
    }
}
