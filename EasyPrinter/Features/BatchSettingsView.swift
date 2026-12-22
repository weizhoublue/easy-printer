import SwiftUI

struct BatchPrintConfigurationView: View {
    @ObservedObject var model: BatchPrintViewModel
    @State private var isAdvancedExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("统一打印配置", systemImage: "slider.horizontal.3")
                .font(.title3.bold())

            GroupBox("打印机") {
                VStack(alignment: .leading, spacing: 10) {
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
                        Spacer()
                        Button("刷新列表") { model.refreshPrinters() }
                            .buttonStyle(.borderless)
                    }
                }
                .padding(.vertical, 4)
            }

            GroupBox("批次默认设置") {
                PrintOutputFields(
                    colorMode: $model.settings.colorMode,
                    copies: $model.settings.copies,
                    duplexMode: $model.settings.duplexMode,
                    paperID: $model.settings.paperID,
                    orientation: $model.settings.orientation,
                    papers: model.selectedPrinter?.papers ?? []
                )
                .padding(.vertical, 4)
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
                            ForEach(model.advancedOptions) { option in
                                Picker(option.displayTitle, selection: advancedBinding(for: option)) {
                                    ForEach(option.choices) { choice in
                                        Text(choice.title).tag(choice.value)
                                    }
                                }
                            }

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

struct PrintOutputFields: View {
    @Binding var colorMode: PrintColorMode
    @Binding var copies: Int
    @Binding var duplexMode: PrintDuplexMode
    @Binding var paperID: String
    @Binding var orientation: PrintOrientation
    let papers: [PaperSize]
    var accessibilityPrefix = ""

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            outputField("色彩") {
                Picker("色彩", selection: $colorMode) {
                    ForEach(PrintColorMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .accessibilityLabel(accessibilityLabel("色彩"))
            }

            outputField("份数") {
                Picker("份数", selection: $copies) {
                    ForEach(1...99, id: \.self) { count in
                        Text("\(count) 份").tag(count)
                    }
                }
                .accessibilityLabel(accessibilityLabel("份数"))
            }

            outputField("单双面") {
                Picker("单双面", selection: $duplexMode) {
                    ForEach(PrintDuplexMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .accessibilityLabel(accessibilityLabel("单双面"))
            }

            outputField("纸张") {
                Picker("纸张", selection: $paperID) {
                    Text("打印机默认").tag("")
                    ForEach(papers) { paper in
                        Text(paper.name).tag(paper.id)
                    }
                }
                .accessibilityLabel(accessibilityLabel("纸张"))
            }

            outputField("方向") {
                Picker("方向", selection: $orientation) {
                    ForEach(PrintOrientation.allCases) { orientation in
                        Text(orientation.displayName).tag(orientation)
                    }
                }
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
                .labelsHidden()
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
                        Text(isSelectionDisabled ? "不可用" : "可用")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(isSelectionDisabled ? Color.secondary : Color.green)
                    }

                    if !healthIssues.isEmpty {
                        Text(healthIssues.joined(separator: " · "))
                            .font(.caption)
                            .foregroundStyle(isSelectionDisabled ? Color.secondary : Color.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .contentShape(Rectangle())
            .padding(.vertical, 3)
        }
        .buttonStyle(.plain)
        .disabled(isSelectionDisabled)
        .grayscale(isSelectionDisabled ? 1 : 0)
        .opacity(isSelectionDisabled ? 0.5 : 1)
        .help(healthIssues.joined(separator: "\n"))
    }

    private var isSelectionDisabled: Bool {
        printer.effectiveHealth == .unhealthy || printer.effectiveHealth == .unavailable
    }

    private var healthIssues: [String] {
        guard printer.health != .healthy else { return [] }
        return printer.healthDetails.filter {
            $0 != "队列空闲" && $0 != "队列正在处理任务"
        }
    }
}

#Preview("Printer Selection") {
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
    GroupBox("打印机") {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(printers) { printer in
                PrinterSelectionRow(printer: printer, isSelected: printer.id == "healthy") { }
            }
        }
        .padding(.vertical, 4)
    }
    .padding(20)
    .frame(width: 640)
}
