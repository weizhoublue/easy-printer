import AppKit
import SwiftUI

struct RuntimeEnvironmentStatus: View {
    @ObservedObject var model: BatchPrintViewModel
    @State private var isHelpPresented = false

    var body: some View {
        HStack(spacing: 14) {
            EnvironmentStatusItem(
                icon: "desktopcomputer",
                title: "macOS 14+",
                detail: "PDF / 图片",
                status: isMacOSSupported ? "就绪" : "不满足",
                color: isMacOSSupported ? .green : .red
            )
            .help("当前 macOS \(macOSVersion)，最低要求 macOS 14")

            Divider()
                .frame(height: 20)

            Button {
                isHelpPresented = true
            } label: {
                EnvironmentStatusItem(
                    icon: "doc.text",
                    title: "LibreOffice",
                    detail: "Word",
                    status: officeStatusText,
                    color: model.isWordConverterAvailable ? .green : .orange
                )
            }
            .buttonStyle(.plain)
            .help(model.libreOfficeInstallMessage ?? "查看 LibreOffice 安装方法")

            if model.isInstallingLibreOffice {
                ProgressView()
                    .controlSize(.small)
            } else if !model.isWordConverterAvailable {
                Button("安装") {
                    if LibreOfficeInstaller.hasHomebrew {
                        model.installLibreOffice()
                    } else {
                        isHelpPresented = true
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }

            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
        .sheet(isPresented: $isHelpPresented) {
            WordSupportHelpView(model: model)
        }
    }

    private var officeStatusText: String {
        if model.isInstallingLibreOffice { return "安装中…" }
        return model.isWordConverterAvailable ? "已就绪" : "未安装"
    }

    private var isMacOSSupported: Bool {
        ProcessInfo.processInfo.isOperatingSystemAtLeast(
            OperatingSystemVersion(majorVersion: 14, minorVersion: 0, patchVersion: 0)
        )
    }

    private var macOSVersion: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }
}

private struct EnvironmentStatusItem: View {
    let icon: String
    let title: String
    let detail: String
    let status: String
    let color: Color

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption.weight(.semibold))
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Text(status)
                .font(.caption.weight(.semibold))
                .foregroundStyle(color)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title)，\(detail)，\(status)")
    }
}

struct WordSupportStatusButton: View {
    @ObservedObject var model: BatchPrintViewModel
    @State private var isHelpPresented = false

    var body: some View {
        Button {
            isHelpPresented = true
        } label: {
            Label(
                model.isWordConverterAvailable ? "Word 就绪" : "Word 需要 LibreOffice",
                systemImage: model.isWordConverterAvailable
                    ? "checkmark.seal.fill"
                    : "exclamationmark.triangle.fill"
            )
            .font(.caption)
            .foregroundStyle(model.isWordConverterAvailable ? Color.green : Color.orange)
        }
        .buttonStyle(.borderless)
        .help("查看 Word 转换依赖和安装方法")
        .accessibilityLabel("Word 转换支持状态")
        .sheet(isPresented: $isHelpPresented) {
            WordSupportHelpView(model: model)
        }
    }
}

struct WordSupportHelpView: View {
    @ObservedObject var model: BatchPrintViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label(
                model.isWordConverterAvailable ? "Word 转换已就绪" : "Word 转换需要 LibreOffice",
                systemImage: model.isWordConverterAvailable
                    ? "checkmark.seal.fill"
                    : "exclamationmark.triangle.fill"
            )
            .font(.title3.bold())
            .foregroundStyle(model.isWordConverterAvailable ? Color.green : Color.orange)

            Text("PDF 和图片不依赖 LibreOffice。只有导入 Word 时才需要它；安装后重新检测即可，不需要重启应用。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if model.isWordConverterAvailable {
                if let path = WordDocumentConverter.detectedPath {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("检测到的 LibreOffice")
                            .font(.caption.weight(.semibold))
                        Text(path)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    if LibreOfficeInstaller.hasHomebrew {
                        Button {
                            model.installLibreOffice()
                        } label: {
                            HStack(spacing: 8) {
                                if model.isInstallingLibreOffice {
                                    ProgressView()
                                        .controlSize(.small)
                                }
                                Text(model.isInstallingLibreOffice ? "正在安装 LibreOffice…" : "安装 LibreOffice")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.isInstallingLibreOffice)

                        Text("将直接执行：brew install --cask libreoffice")
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    } else {
                        Text("未检测到 Homebrew。请使用官方安装包安装 LibreOffice。")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }

                    if let message = model.libreOfficeInstallMessage {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Divider()

                HStack(spacing: 10) {
                    Button("打开官方下载页") {
                        if let url = URL(string: "https://www.libreoffice.org/download/") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(.bordered)

                    Text("没有 Homebrew 时使用官方安装包，安装到“应用程序”文件夹。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            Divider()

            HStack {
                Button("重新检测") {
                    model.refreshWordConverterStatus()
                }
                .buttonStyle(.bordered)
                .disabled(model.isInstallingLibreOffice)

                Spacer()

                Button("关闭") {
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}
