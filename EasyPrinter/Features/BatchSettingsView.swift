import SwiftUI

struct BatchSettingsView: View {
    @ObservedObject var model: BatchPrintViewModel
    @Binding var isPrintConfirmationPresented: Bool
    @State private var isAdvancedExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            StepHeader(
                title: "统一打印设置",
                subtitle: "以下设置应用到全部 \(model.documents.count) 份 PDF，页码范围保持各自不变。"
            )

            Form {
                Section("打印机") {
                    if model.printers.isEmpty {
                        Text("未发现打印机")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(model.printers) { printer in
                            PrinterSelectionRow(
                                printer: printer,
                                isSelected: model.settings.printerID == printer.id
                            ) {
                                model.selectPrinter(id: printer.id)
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        Button(model.isCheckingPrinters ? "正在检测…" : "检测连接") {
                            Task { await model.checkPrinters() }
                        }
                        .buttonStyle(.borderless)
                        .disabled(model.isCheckingPrinters || model.printers.isEmpty)

                        if model.isCheckingPrinters {
                            ProgressView()
                                .controlSize(.small)
                        }
                        if let lastPrinterCheck = model.lastPrinterCheck {
                            Text("检测于 \(lastPrinterCheck.formatted(date: .omitted, time: .standard))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("刷新列表") { model.refreshPrinters() }
                            .buttonStyle(.borderless)
                    }

                    Text("状态来自 macOS 打印队列；“检测连接”只做网络可达性测试，不会提交打印任务，也不代表实际出纸能力。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Section("输出") {
                    Picker("色彩", selection: $model.settings.colorMode) {
                        ForEach(PrintColorMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    HStack(spacing: 8) {
                        Text("份数")
                        Spacer()
                        Text("\(model.settings.copies)")
                            .monospacedDigit()
                            .frame(minWidth: 22, alignment: .trailing)
                        Stepper("份数", value: $model.settings.copies, in: 1...99)
                            .labelsHidden()
                            .accessibilityLabel("份数")
                    }

                    Picker("单双面", selection: $model.settings.duplexMode) {
                        ForEach(PrintDuplexMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }

                    Picker("纸张", selection: $model.settings.paperID) {
                        Text("打印机默认").tag("")
                        ForEach(model.selectedPrinter?.papers ?? []) { paper in
                            Text(paper.name).tag(paper.id)
                        }
                    }

                    Picker("方向", selection: $model.settings.orientation) {
                        ForEach(PrintOrientation.allCases) { orientation in
                            Text(orientation.displayName).tag(orientation)
                        }
                    }
                }

                Section {
                    DisclosureGroup(isExpanded: $isAdvancedExpanded) {
                        if let error = model.advancedOptionsError {
                            Label(error, systemImage: "exclamationmark.triangle")
                                .font(.caption)
                                .foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        } else if model.advancedOptions.isEmpty {
                            Text("当前打印机没有可用的高级选项。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(model.advancedOptions) { option in
                                Picker(option.displayTitle, selection: advancedBinding(for: option)) {
                                    ForEach(option.choices) { choice in
                                        Text(choice.title).tag(choice.value)
                                    }
                                }
                                .help("驱动选项：\(option.keyword)")
                            }

                            Button("恢复驱动默认值") {
                                model.resetAdvancedOptions()
                            }
                            .buttonStyle(.borderless)
                            .disabled(model.settings.advancedOptions.isEmpty)
                        }

                        Text("来自当前打印机驱动（PPD）。未修改的选项使用驱动默认值；部分选项可能需要特定硬件、管理员配置或额外凭据。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } label: {
                        HStack {
                            Label("高级打印机选项", systemImage: "slider.horizontal.3")
                            Spacer()
                            if !model.advancedOptions.isEmpty {
                                Text("\(model.advancedOptions.count) 项")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                if let printer = model.selectedPrinter, printer.effectiveHealth != .healthy {
                    Section {
                        let details = printer.effectiveDetails.joined(separator: "；")
                        Label(
                            details.isEmpty ? printer.effectiveHealth.displayName : details,
                            systemImage: printer.effectiveHealth == .warning
                                ? "exclamationmark.circle"
                                : "exclamationmark.triangle"
                        )
                        .foregroundStyle(printer.effectiveHealth == .warning ? .orange : .red)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Section {
                    Label("黑白模式会生成视觉灰度 PDF，不承诺仅使用黑色墨粉或按黑白计费。", systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Label("默认自动旋转页面，保持比例并仅在需要时缩小。", systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .formStyle(.grouped)

            HStack {
                Button("返回") { model.backToFiles() }
                Spacer()
                Button("开始打印") { isPrintConfirmationPresented = true }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.settings.printerID.isEmpty || model.selectedPrinter?.state == .unavailable)
                    .keyboardShortcut(.return)
            }
        }
        .padding(20)
    }

    private func advancedBinding(for option: PrinterAdvancedOption) -> Binding<String> {
        Binding(
            get: {
                model.settings.advancedOptions[option.keyword]
                    ?? option.defaultValue
                    ?? option.choices.first?.value
                    ?? ""
            },
            set: { model.settings.advancedOptions[option.keyword] = $0 }
        )
    }
}

private struct PrinterSelectionRow: View {
    let printer: SystemPrinter
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: isSelected ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 15))
                    .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                    .padding(.top, 1)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(printer.name)
                            .font(.body.weight(isSelected ? .semibold : .regular))
                            .lineLimit(1)
                            .truncationMode(.middle)

                        if printer.isDefault {
                            Text("默认")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(.quaternary.opacity(0.5), in: Capsule())
                        }

                        Spacer(minLength: 4)
                        PrinterHealthBadge(health: printer.effectiveHealth)
                    }

                    if !printer.effectiveDetails.isEmpty {
                        Text(printer.effectiveDetails.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(detailColor)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .contentShape(Rectangle())
            .padding(.vertical, 3)
        }
        .buttonStyle(.plain)
        .help(printer.effectiveDetails.joined(separator: "\n"))
    }

    private var detailColor: Color {
        switch printer.effectiveHealth {
        case .unhealthy, .unavailable:
            return .red
        case .warning:
            return .orange
        case .healthy, .unknown:
            return .secondary
        }
    }
}

private struct PrinterHealthBadge: View {
    let health: PrinterHealth

    var body: some View {
        Label(health.displayName, systemImage: iconName)
            .font(.caption2.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.12), in: Capsule())
    }

    private var iconName: String {
        switch health {
        case .healthy: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.circle.fill"
        case .unhealthy: return "exclamationmark.triangle.fill"
        case .unavailable: return "slash.circle.fill"
        case .unknown: return "questionmark.circle.fill"
        }
    }

    private var color: Color {
        switch health {
        case .healthy: return .green
        case .warning: return .orange
        case .unhealthy, .unavailable: return .red
        case .unknown: return .secondary
        }
    }
}
