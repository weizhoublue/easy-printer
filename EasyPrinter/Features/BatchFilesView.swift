import SwiftUI
import UniformTypeIdentifiers

struct BatchFilesView: View {
    @ObservedObject var model: BatchPrintViewModel
    @Binding var isFileImporterPresented: Bool
    @State private var isDropTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            StepHeader(
                title: "添加文件与文件夹",
                subtitle: "支持 PDF、常见图片和 Word；每份文件单独设置页码，下一步统一设置打印机。"
            )

            PDFDropZone(
                title: model.documents.isEmpty ? "拖入 PDF、图片、Word 或文件夹" : "继续添加文件或文件夹",
                minHeight: 92,
                isBusy: model.isScanningDroppedItems,
                isFileImporterPresented: $isFileImporterPresented,
                onAddFiles: { model.addDroppedItems(urls: $0) }
            )

            HStack(spacing: 10) {
                Text("文件列表（\(model.documents.count)）")
                    .font(.headline)
                Spacer()
                WordSupportStatusButton(model: model)
                if !model.documents.isEmpty {
                    Button("清空", role: .destructive) { model.clearDocuments() }
                        .buttonStyle(.borderless)
                }
            }

            if model.documents.isEmpty {
                ContentUnavailableView(
                    "尚未添加文件",
                    systemImage: "tray",
                    description: Text("支持文件夹递归扫描；PDF 直接读取，图片自动转 PDF，Word 需要本机安装 LibreOffice。")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(model.documents) { document in
                            if let binding = model.binding(for: document.id) {
                                PrintableDocumentRow(
                                    document: binding,
                                    allowsEditing: true,
                                    onRemove: { model.removeDocument(id: document.id) }
                                )
                            }
                        }
                    }
                }
            }

            HStack(spacing: 10) {
                Button { model.showHome() } label: {
                    Label("返回首页", systemImage: "chevron.left")
                }
                .buttonStyle(.bordered)
                .keyboardShortcut(.cancelAction)
                .help("返回首页；已添加的文件会保留为草稿")

                Text("页码不能超过该文件的总页数。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()
                Button("下一步") { model.goToSettings() }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.documents.isEmpty)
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
    let allowsEditing: Bool
    let onRemove: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                Image(systemName: "doc.text")
                    .foregroundStyle(.secondary)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(document.fileName)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if document.pageCount > 0 {
                        Text("共 \(document.pageCount) 页")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)

                DocumentStatusLabel(status: document.status)

                if let onRemove {
                    Button(action: onRemove) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("移除文件")
                    .accessibilityLabel("移除 \(document.fileName)")
                }
            }

            if allowsEditing, document.pageCount > 0 {
                HStack(spacing: 8) {
                    Text("起始页")
                    TextField("1", value: $document.startPage, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.center)
                        .frame(width: 64)
                        .accessibilityLabel("\(document.fileName) 的起始页")

                    Text("结束页")
                    TextField("\(document.pageCount)", value: $document.endPage, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.center)
                        .frame(width: 64)
                        .accessibilityLabel("\(document.fileName) 的结束页")

                    Spacer()
                    Text("共 \(document.pageCount) 页")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(.leading, 28)
            } else if document.pageCount > 0 {
                Text("打印第 \(document.startPage)–\(document.endPage) 页")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 28)
            }

            if case .invalid(let message) = document.status {
                DocumentErrorText(message)
            } else if case .failed(let message) = document.status {
                DocumentErrorText(message)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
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
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.title2.bold())
            Text(subtitle)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}
