import SwiftUI

struct BatchPrintConfigurationView: View {
    @ObservedObject var model: BatchPrintViewModel
    @State private var isAdvancedExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("统一打印配置", systemImage: "slider.horizontal.3")
                .font(.title3.bold())

            HStack(spacing: 8) {
                Button(model.isCheckingPrinters ? "正在检测打印机…" : "检测打印机") {
                    Task { await model.checkPrinters() }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(model.isCheckingPrinters || model.printers.isEmpty)

                if model.isCheckingPrinters {
                    ProgressView()
                        .controlSize(.small)
                }

                Button("刷新打印机列表") { model.refreshPrinters() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            GroupBox {
                PrintOutputFields(
                    colorMode: $model.settings.colorMode,
                    copies: $model.settings.copies,
                    duplexMode: $model.settings.duplexMode,
                    paperID: $model.settings.paperID,
                    orientation: $model.settings.orientation,
                    papers: model.selectedPrinter?.papers ?? [],
                    printerID: Binding(
                        get: { model.settings.printerID },
                        set: { model.selectPrinter(id: $0) }
                    ),
                    printers: model.printers
                )
                .padding(.vertical, 4)
            }

            if let warning = model.selectedPrinterHealthWarning {
                Label(warning, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            GroupBox {
                DisclosureGroup(isExpanded: $isAdvancedExpanded) {
                    VStack(alignment: .leading, spacing: 10) {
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
                            AdvancedOptionsGrid(
                                options: model.advancedOptions,
                                selection: advancedBinding
                            )

                            Button("恢复驱动默认值") {
                                model.resetAdvancedOptions()
                            }
                            .buttonStyle(.borderless)
                            .disabled(model.settings.advancedOptions.isEmpty)
                        }
                    }
                    .padding(.top, 8)
                } label: {
                    HStack {
                        Label("高级打印机选项", systemImage: "slider.horizontal.3")
                        Spacer()
                    }
                }
                .padding(.vertical, 4)
            }

        }
        .padding(14)
        .background(Color.accentColor.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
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

private struct AdvancedOptionsGrid: View {
    let options: [PrinterAdvancedOption]
    let selection: (PrinterAdvancedOption) -> Binding<String>

    var body: some View {
        LazyVGrid(
            columns: [
                GridItem(.flexible(), spacing: 12, alignment: .leading),
                GridItem(.flexible(), alignment: .leading)
            ],
            alignment: .leading,
            spacing: 10
        ) {
            ForEach(options) { option in
                Picker(option.displayTitle, selection: selection(option)) {
                    ForEach(option.choices) { choice in
                        Text(choice.title).tag(choice.value)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

struct PrintOutputFields: View {
    @Binding var colorMode: PrintColorMode
    @Binding var copies: Int
    @Binding var duplexMode: PrintDuplexMode
    @Binding var paperID: String
    @Binding var orientation: PrintOrientation
    let papers: [PaperSize]
    var accessibilityPrefix = ""
    var printerID: Binding<String>?
    var printers: [SystemPrinter] = []

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if let printerID {
                outputField("打印机") {
                    PrinterPicker(printerID: printerID, printers: printers)
                        .accessibilityLabel(accessibilityLabel("打印机"))
                }
            }

            outputField("色彩") {
                Picker("色彩", selection: $colorMode) {
                    ForEach(PrintColorMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .labelsHidden()
                .accessibilityLabel(accessibilityLabel("色彩"))
            }

            outputField("份数") {
                Picker("份数", selection: $copies) {
                    ForEach(1...99, id: \.self) { count in
                        Text("\(count) 份").tag(count)
                    }
                }
                .labelsHidden()
                .accessibilityLabel(accessibilityLabel("份数"))
            }

            outputField("单双面") {
                Picker("单双面", selection: $duplexMode) {
                    ForEach(PrintDuplexMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .labelsHidden()
                .accessibilityLabel(accessibilityLabel("单双面"))
            }

            outputField("纸张") {
                Picker("纸张", selection: $paperID) {
                    Text("打印机默认").tag("")
                    ForEach(papers) { paper in
                        Text(paper.name).tag(paper.id)
                    }
                }
                .labelsHidden()
                .accessibilityLabel(accessibilityLabel("纸张"))
            }

            outputField("方向") {
                Picker("方向", selection: $orientation) {
                    ForEach(PrintOrientation.allCases) { orientation in
                        Text(orientation.displayName).tag(orientation)
                    }
                }
                .labelsHidden()
                .accessibilityLabel(accessibilityLabel("方向"))
            }
        }
    }

    private func outputField<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            content()
                .pickerStyle(.menu)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func accessibilityLabel(_ name: String) -> String {
        accessibilityPrefix.isEmpty ? name : "\(accessibilityPrefix) 的\(name)"
    }
}

#Preview("Batch Output Fields") {
    GroupBox("批次默认设置") {
        PrintOutputFields(
            colorMode: .constant(.blackAndWhite),
            copies: .constant(2),
            duplexMode: .constant(.doubleSidedLongEdge),
            paperID: .constant("iso_a4_210x297mm"),
            orientation: .constant(.automatic),
            papers: [
                PaperSize(id: "iso_a4_210x297mm", name: "A4", width: 595, height: 842),
                PaperSize(id: "iso_a5_148x210mm", name: "A5", width: 420, height: 595)
            ]
        )
        .padding(.vertical, 4)
    }
    .padding(20)
    .frame(width: 640)
}

private struct PrinterPicker: View {
    @Binding var printerID: String
    let printers: [SystemPrinter]

    var body: some View {
        Menu {
            ForEach(printers) { printer in
                Button {
                    printerID = printer.id
                } label: {
                    PrinterPickerOption(printer: printer)
                }
                .disabled(printer.isSelectionDisabled)
            }
        } label: {
            Text(selectedName)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .disabled(printers.isEmpty)
    }

    private var selectedName: String {
        if let selected = printers.first(where: { $0.id == printerID }) {
            return selected.name
        }
        return printers.isEmpty ? "未发现打印机" : "选择打印机"
    }
}

private struct PrinterPickerOption: View {
    let printer: SystemPrinter

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 12) {
                Text("\(printer.name)\(printer.isDefault ? "（默认）" : "")")
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                HStack(spacing: 5) {
                    Circle()
                        .fill(statusColor)
                        .frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                    Text(statusText)
                        .foregroundStyle(statusColor)
                }
                .font(.caption)
                .fixedSize()
            }

            if !printer.healthIssues.isEmpty {
                Text(printer.healthIssues.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(printer.isSelectionDisabled ? Color.secondary : Color.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .help(printer.healthIssues.joined(separator: "\n"))
    }

    private var statusText: String {
        switch printer.effectiveHealth {
        case .healthy: return "可用"
        case .warning: return "需注意"
        case .unhealthy, .unavailable: return "不可用"
        case .unknown: return "状态未知"
        }
    }

    private var statusColor: Color {
        switch printer.effectiveHealth {
        case .healthy: return .green
        case .warning, .unknown: return .orange
        case .unhealthy, .unavailable: return .red
        }
    }
}

private extension SystemPrinter {
    var isSelectionDisabled: Bool {
        effectiveHealth == .unhealthy || effectiveHealth == .unavailable
    }

    var healthIssues: [String] {
        guard health != .healthy else { return [] }
        return healthDetails.filter {
            $0 != "队列空闲" && $0 != "队列正在处理任务"
        }
    }
}

#Preview("Printer And Output Fields") {
    let printers = [
        SystemPrinter(
            id: "healthy", name: "办公室打印机", isDefault: true, state: .idle,
            papers: [], health: .healthy, healthDetails: ["队列空闲"]
        ),
        SystemPrinter(
            id: "warning", name: "彩色打印机", isDefault: false, state: .idle,
            papers: [], health: .warning, healthDetails: ["青色墨粉已用尽"]
        ),
        SystemPrinter(
            id: "unhealthy", name: "暂停的打印机", isDefault: false, state: .stopped,
            papers: [], health: .unhealthy, healthDetails: ["打印队列已暂停"]
        ),
        SystemPrinter(
            id: "unavailable", name: "缺少驱动的打印机", isDefault: false, state: .unavailable,
            papers: [], health: .unavailable, healthDetails: ["系统打印驱动配置缺失"]
        )
    ]
    VStack(alignment: .leading, spacing: 16) {
        GroupBox {
            PrintOutputFields(
                colorMode: .constant(.blackAndWhite),
                copies: .constant(2),
                duplexMode: .constant(.doubleSidedLongEdge),
                paperID: .constant("iso_a4_210x297mm"),
                orientation: .constant(.automatic),
                papers: [
                    PaperSize(id: "iso_a4_210x297mm", name: "A4", width: 595, height: 842)
                ],
                printerID: .constant("healthy"),
                printers: printers
            )
            .padding(.vertical, 4)
        }

        VStack(alignment: .leading, spacing: 10) {
            ForEach(printers) { printer in
                PrinterPickerOption(printer: printer)
                    .opacity(printer.isSelectionDisabled ? 0.5 : 1)
            }
        }
    }
    .padding(20)
    .frame(width: 640)
}

#Preview("Two Column Advanced Options") {
    let options = ["Input Slot", "Resolution", "Media Type", "Output Tray", "Staple"]
        .enumerated()
        .map { index, title in
            PrinterAdvancedOption(
                keyword: "Option\(index)",
                title: title,
                group: "General",
                choices: [
                    PrinterAdvancedChoice(value: "1", title: "选项一"),
                    PrinterAdvancedChoice(value: "2", title: "选项二")
                ],
                defaultValue: "1"
            )
        }
    AdvancedOptionsGrid(options: options) { option in
        .constant(option.defaultValue ?? "")
    }
    .padding(20)
    .frame(width: 640)
}
