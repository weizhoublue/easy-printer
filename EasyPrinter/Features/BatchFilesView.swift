import SwiftUI
import UniformTypeIdentifiers

struct BatchFilesView: View {
    @ObservedObject var model: BatchPrintViewModel
    @Binding var isFileImporterPresented: Bool
    @State private var isDropTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            StepHeader(title: "文件与打印设置", subtitle: nil)

            ScrollView {
                LazyVStack(spacing: 18) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 10) {
                            Label("文件列表（\(model.documents.count)）", systemImage: "doc.on.doc")
                                .font(.title3.bold())
                            Spacer()
                            WordSupportStatusButton(model: model)
                            if !model.documents.isEmpty {
                                Button("清空文件", role: .destructive) { model.clearDocuments() }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                            }
                        }

                        PDFDropZone(
                            title: model.documents.isEmpty ? "拖入 PDF、图片、Word 或文件夹" : "继续添加文件或文件夹",
                            minHeight: 92,
                            isBusy: model.isScanningDroppedItems,
                            isFileImporterPresented: $isFileImporterPresented,
                            onAddFiles: { model.addDroppedItems(urls: $0) }
                        )

                        LazyVStack(spacing: 6) {
                            if model.documents.isEmpty {
                                ContentUnavailableView(
                                    "尚未添加文件",
                                    systemImage: "tray"
                                )
                                .padding(.vertical, 24)
                            } else {
                                ForEach(model.documents) { document in
                                    if let binding = model.binding(for: document.id) {
                                        PrintableDocumentRow(
                                            document: binding,
                                            batchDefaults: model.settings,
                                            papers: model.selectedPrinter?.papers ?? [],
                                            onRemove: { model.removeDocument(id: document.id) },
                                            onRetryWithLibreOffice: {
                                                model.retryWithLibreOffice(id: document.id)
                                            }
                                        )
                                    }
                                }
                            }
                        }
                    }
                    .padding(14)
                    .background(.quaternary.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))

                    BatchPrintConfigurationView(model: model)
                }
                .padding(.vertical, 2)
            }

            HStack(spacing: 10) {
                Button { model.showHome() } label: {
                    Label("返回首页", systemImage: "chevron.left")
                }
                .buttonStyle(.bordered)
                .keyboardShortcut(.cancelAction)
                .help("返回首页；已添加的文件会保留为草稿")

                Spacer()
                Button("开始打印") { model.startPrinting() }
                .buttonStyle(.borderedProminent)
                .disabled(
                    model.documents.isEmpty
                        || model.isScanningDroppedItems
                        || model.isPrinting
                        || model.settings.printerID.isEmpty
                        || model.selectedPrinter?.state == .unavailable
                )
                .keyboardShortcut(.return)
            }
        }
        .padding(20)
        .onDrop(of: [UTType.fileURL], isTargeted: $isDropTargeted) { providers in
            loadDroppedFiles(providers) { model.addDroppedItems(urls: $0) }
            return true
        }
    }
}

struct PDFDropZone: View {
    let title: String
    var minHeight: CGFloat = 92
    var isBusy: Bool = false
    @Binding var isFileImporterPresented: Bool
    let onAddFiles: ([URL]) -> Void
    @State private var isDropTargeted = false

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: isBusy ? "arrow.clockwise" : "doc.on.doc")
                .font(.title2)
                .foregroundStyle(.secondary)
            Text(isBusy ? "正在扫描文件…" : title)
                .font(.headline)
            if isBusy {
                ProgressView()
                    .controlSize(.small)
            } else {
                Button("选择文件或文件夹") { isFileImporterPresented = true }
                    .buttonStyle(.link)
            }
        }
        .frame(maxWidth: .infinity, minHeight: minHeight)
        .background(isDropTargeted ? Color.accentColor.opacity(0.09) : Color.clear)
        .contentShape(Rectangle())
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(
                    isDropTargeted ? Color.accentColor : Color.secondary.opacity(0.35),
                    style: StrokeStyle(lineWidth: 1, dash: [5])
                )
        }
        .onDrop(of: [UTType.fileURL], isTargeted: $isDropTargeted) { providers in
            loadDroppedFiles(providers, onAddFiles: onAddFiles)
            return true
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("文件和文件夹拖放区域")
    }
}

func loadDroppedFiles(
    _ providers: [NSItemProvider],
    onAddFiles: @escaping ([URL]) -> Void
) {
    let relevantProviders = providers.filter {
        $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
    }
    guard !relevantProviders.isEmpty else { return }

    let collector = DroppedURLCollector()
    let group = DispatchGroup()

    for (index, provider) in relevantProviders.enumerated() {
        group.enter()
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) { item, _ in
            defer { group.leave() }
            let url: URL?
            if let data = item as? Data {
                url = URL(dataRepresentation: data, relativeTo: nil)
            } else {
                url = item as? URL
            }
            guard let url else { return }
            collector.record(url, at: index)
        }
    }

    group.notify(queue: .main) {
        let urls = collector.urls(count: relevantProviders.count)
        guard !urls.isEmpty else { return }
        onAddFiles(urls)
    }
}

private final class DroppedURLCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [Int: URL] = [:]

    func record(_ url: URL, at index: Int) {
        lock.lock()
        urls[index] = url
        lock.unlock()
    }

    func urls(count: Int) -> [URL] {
        lock.lock()
        defer { lock.unlock() }
        return (0..<count).compactMap { urls[$0] }
    }
}

struct PrintableDocumentRow: View {
    @Binding var document: PrintableDocument
    let batchDefaults: BatchPrintSettings
    let papers: [PaperSize]
    let onRemove: () -> Void
    var onRetryWithLibreOffice: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(document.fileName)
                    .font(.body)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .layoutPriority(-1)
                    .frame(minWidth: 64, maxWidth: 150, alignment: .leading)

                Spacer(minLength: 0)

                if document.pageCount > 0 {
                    HStack(spacing: 4) {
                        Text("\(document.pageCount) 页")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize()

                        TextField("1", value: $document.startPage, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.center)
                            .controlSize(.small)
                            .frame(width: 34)
                            .accessibilityLabel("\(document.fileName) 的起始页")
                            .help("起始页")

                        Text("–")
                            .foregroundStyle(.secondary)

                        TextField("\(document.pageCount)", value: $document.endPage, format: .number)
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.center)
                            .controlSize(.small)
                            .frame(width: 34)
                            .accessibilityLabel("\(document.fileName) 的结束页")
                            .help("结束页")

                        Toggle("单独设置", isOn: Binding(
                            get: { document.outputOverrides != nil },
                            set: { document.setCustomOutputEnabled($0, using: batchDefaults) }
                        ))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .fixedSize()
                        .padding(.leading, 8)
                        .accessibilityLabel("\(document.fileName) 的单独设置")
                    }
                    .layoutPriority(1)
                }

                DocumentStatusLabel(status: document.status)
                    .fixedSize()

                Button(action: onRemove) {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .controlSize(.small)
                .help("移除文件")
                .accessibilityLabel("移除 \(document.fileName)")
            }

            if document.outputOverrides != nil {
                HStack(spacing: 6) {
                    Spacer(minLength: 0)

                    Picker("色彩", selection: outputBinding(\.colorMode, default: batchDefaults.colorMode)) {
                        ForEach(PrintColorMode.allCases) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 56)
                    .accessibilityLabel("\(document.fileName) 的色彩")
                    .help("色彩")

                    Stepper(value: outputBinding(\.copies, default: batchDefaults.copies), in: 1...99) {
                        Text("\(document.outputOverrides?.copies ?? batchDefaults.copies) 份")
                            .font(.caption)
                            .monospacedDigit()
                    }
                    .controlSize(.small)
                    .frame(width: 70)
                    .accessibilityLabel("\(document.fileName) 的份数")
                    .help("份数")

                    Picker("单双面", selection: outputBinding(\.duplexMode, default: batchDefaults.duplexMode)) {
                        ForEach(PrintDuplexMode.allCases) { mode in
                            Text(mode == .doubleSidedLongEdge ? "双面" : mode.displayName).tag(mode)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 52)
                    .accessibilityLabel("\(document.fileName) 的单双面")
                    .help("单双面；双面为长边翻转")

                    Picker("纸张", selection: outputBinding(\.paperID, default: batchDefaults.paperID)) {
                        Text("默认").tag("")
                        ForEach(papers) { paper in
                            Text(paper.name).tag(paper.id)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 68)
                    .accessibilityLabel("\(document.fileName) 的纸张")
                    .help("纸张；默认使用打印机纸张")

                    Picker("方向", selection: outputBinding(\.orientation, default: batchDefaults.orientation)) {
                        ForEach(PrintOrientation.allCases) { orientation in
                            Text(orientation.displayName).tag(orientation)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(width: 56)
                    .accessibilityLabel("\(document.fileName) 的方向")
                    .help("方向")
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }

            if case .invalid(let message) = document.status {
                DocumentErrorText(message)
                if document.canRetryWithLibreOffice == true,
                   let onRetryWithLibreOffice {
                    Button("改用 LibreOffice 重试", action: onRetryWithLibreOffice)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help("转换可能产生不同的字体和分页，请核对结果后再打印")
                }
            } else if case .failed(let message) = document.status {
                DocumentErrorText(message)
            }

            if let converterName = document.converterName, !document.status.isInvalid {
                Label("\(converterName) 转换成功", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.green)
                    .accessibilityLabel("\(document.fileName)：\(converterName) 转换成功")
            }

            if let conversionWarning = document.conversionWarning {
                Label(conversionWarning, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private func outputBinding<Value>(
        _ keyPath: WritableKeyPath<DocumentOutputOverrides, Value?>,
        default defaultValue: Value
    ) -> Binding<Value> {
        Binding(
            get: { document.outputOverrides?[keyPath: keyPath] ?? defaultValue },
            set: { newValue in
                document.setCustomOutputEnabled(true, using: batchDefaults)
                document.outputOverrides?[keyPath: keyPath] = newValue
            }
        )
    }
}

private func DocumentErrorText(_ message: String) -> some View {
    Text(message)
        .font(.caption)
        .foregroundStyle(.red)
        .fixedSize(horizontal: false, vertical: true)
}

struct DocumentStatusLabel: View {
    let status: PrintableDocumentStatus

    var body: some View {
        Label(status.displayName, systemImage: iconName)
            .font(.caption)
            .foregroundStyle(color)
            .lineLimit(1)
            .help(helpText)
    }

    private var iconName: String {
        switch status {
        case .waiting: return "clock"
        case .preparing: return "gearshape"
        case .submitting: return "paperplane"
        case .submitted: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .cancelled: return "minus.circle"
        case .invalid: return "xmark.octagon"
        }
    }

    private var color: Color {
        switch status {
        case .submitted: return .green
        case .failed, .invalid: return .red
        default: return .secondary
        }
    }

    private var helpText: String {
        switch status {
        case .failed(let message), .invalid(let message): return message
        default: return status.displayName
        }
    }
}

struct StepHeader: View {
    let title: String
    let subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.title2.bold())
            if let subtitle {
                Text(subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

#Preview("Compact Document Rows") {
    let names = [
        "季度财务报告.pdf",
        "产品说明书.docx",
        "设备现场照片.png",
        "这是一个用于验证长文件名显示效果的批量打印文档.pdf",
        "会议纪要.pdf",
        "合同扫描件.pdf"
    ]
    VStack(spacing: 6) {
        ForEach(names.indices, id: \.self) { index in
            PrintableDocumentRow(
                document: .constant(PrintableDocument(
                    url: URL(fileURLWithPath: "/tmp/\(names[index])"),
                    pageCount: 12 + index,
                    startPage: 1,
                    endPage: 12 + index,
                    status: .waiting,
                    outputOverrides: index == 1 ? DocumentOutputOverrides(
                        colorMode: .blackAndWhite,
                        copies: 2,
                        duplexMode: .singleSided,
                        paperID: "",
                        orientation: .automatic
                    ) : nil
                )),
                batchDefaults: BatchPrintSettings(),
                papers: [
                    PaperSize(id: "iso_a4_210x297mm", name: "A4", width: 595, height: 842),
                    PaperSize(id: "iso_a5_148x210mm", name: "A5", width: 420, height: 595)
                ],
                onRemove: { }
            )
        }
    }
    .padding(20)
    .frame(width: 640)
}

#Preview("Print Setup Sections") {
    BatchFilesView(
        model: BatchPrintViewModel(printSystem: MacPrintSystem(), preparer: nil),
        isFileImporterPresented: .constant(false)
    )
    .frame(width: 760, height: 900)
}
