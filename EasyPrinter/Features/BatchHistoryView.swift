import SwiftUI
import UniformTypeIdentifiers

struct BatchHistoryView: View {
    @ObservedObject var model: BatchPrintViewModel
    @Binding var isFileImporterPresented: Bool
    @State private var batchPendingDeletion: PrintBatch?
    @State private var isClearHistoryConfirmationPresented = false
    @State private var isPrinterOverviewExpanded = false
    @State private var isDropTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            StepHeader(title: "打印任务中心", subtitle: nil)

            RuntimeEnvironmentStatus(model: model)

            PrinterOverviewSummary(model: model, isExpanded: $isPrinterOverviewExpanded)

            HStack {
                Text("本周历史打印")
                    .font(.title3.bold())
                    .foregroundStyle(.primary)
                Spacer()
                Button("清空历史任务", role: .destructive) {
                    isClearHistoryConfirmationPresented = true
                }
                .buttonStyle(.borderless)
                .disabled(model.batches.isEmpty || model.isPrinting)
                .help("删除全部历史记录并停止队列追踪；不取消已提交任务，不删除原始文件")
            }

            if !model.documents.isEmpty {
                HStack(spacing: 10) {
                    Button("继续当前批次（\(model.documents.count) 份）") {
                        model.resumeDraft()
                    }
                    .buttonStyle(.borderedProminent)

                    Button("丢弃草稿", role: .destructive) {
                        model.discardDraft()
                    }
                    .buttonStyle(.bordered)
                    .help("从当前草稿移除已添加的文件；不会删除原始文件")

                    Spacer()
                }
            }

            if let historyWarning = model.historyWarning {
                Label(historyWarning, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let queueErrorMessage = model.queueErrorMessage {
                Text(queueErrorMessage)
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            if model.batches.isEmpty {
                ContentUnavailableView(
                    "近 \(BatchPrintViewModel.historyRetentionDays) 天还没有打印批次",
                    systemImage: "tray"
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(model.batches) { batch in
                            BatchHistoryCard(
                                batch: batch,
                                model: model,
                                onDelete: { batchPendingDeletion = batch }
                            )
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(maxHeight: .infinity)
            }

            PDFDropZone(
                title: model.documents.isEmpty ? "拖入 PDF、图片、Word 或文件夹开始新批次" : "继续添加文件或文件夹",
                minHeight: 180,
                isBusy: model.isScanningDroppedItems,
                isFileImporterPresented: $isFileImporterPresented,
                onAddFiles: { model.addDroppedItems(urls: $0) }
            )
        }
        .padding(20)
        .onDrop(of: [UTType.fileURL], isTargeted: $isDropTargeted) { providers in
            loadDroppedFiles(providers) { model.addDroppedItems(urls: $0) }
            return true
        }
        .alert(
            "删除批次记录？",
            isPresented: Binding(
                get: { batchPendingDeletion != nil },
                set: { if !$0 { batchPendingDeletion = nil } }
            ),
            actions: {
                Button("取消", role: .cancel) { batchPendingDeletion = nil }
                Button("删除记录", role: .destructive) {
                    if let batchPendingDeletion {
                        model.deleteBatch(id: batchPendingDeletion.id)
                    }
                    batchPendingDeletion = nil
                }
            },
            message: {
                Text("仅从 Easy Printer 停止追踪并删除这条历史记录，不会取消已提交的打印任务。")
            }
        )
        .alert("清空全部历史任务？", isPresented: $isClearHistoryConfirmationPresented) {
            Button("取消", role: .cancel) {}
            Button("清空历史任务", role: .destructive) {
                model.clearBatchHistory()
            }
        } message: {
            Text("仅从 Easy Printer 删除全部历史记录并停止队列追踪，不会取消已提交的打印任务，也不会删除原始文件。")
        }
    }
}

private struct BatchHistoryCard: View {
    let batch: PrintBatch
    @ObservedObject var model: BatchPrintViewModel
    let onDelete: () -> Void
    @State private var expansionOverride: Bool?

    private var isExpanded: Bool {
        expansionOverride ?? defaultExpanded
    }

    private var defaultExpanded: Bool {
        guard model.batches.first?.id == batch.id else { return false }
        return !model.isBatchFinished(batch)
    }

    var body: some View {
        let summary = model.summary(for: batch)
        let queueCompleted = batch.documents.filter { $0.queueState == .completed }.count

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text(batch.createdAt.formatted(date: .abbreviated, time: .standard))
                    .font(.headline)
                    .lineLimit(1)
                    .fixedSize()

                Spacer(minLength: 8)

                HStack(spacing: 12) {
                    BatchStat(title: "文件", value: batch.documents.count)
                    BatchStat(title: "页数", value: batch.selectedPageCount)
                    BatchStat(title: "总份数", value: batch.totalCopies)
                }
                .fixedSize()
                .help("页数为所有文件所选打印范围合计，不乘份数；总份数为各文件实际打印份数之和")

                HStack(spacing: 10) {
                    Text("已提交 \(summary.submitted)")
                        .foregroundStyle(.green)
                    Text("队列完成 \(queueCompleted)")
                        .foregroundStyle(.blue)
                }
                .font(.caption)
                .fixedSize()

                Button(isExpanded ? "收起" : "展开") {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        expansionOverride = !isExpanded
                    }
                }
                .buttonStyle(.borderless)
                .font(.caption)
                .fixedSize()

                Button(action: onDelete) {
                    Image(systemName: "trash")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("停止追踪并删除记录；不取消打印任务")
                .accessibilityLabel("删除 \(batch.createdAt.formatted(date: .abbreviated, time: .shortened)) 的批次记录")
                .disabled(model.isSubmitting(batch))
            }

            if isExpanded {
                Divider()
                HStack(spacing: 10) {
                    Label(batch.printerName, systemImage: "printer")
                        .font(.callout)
                    Spacer()
                    if summary.failed > 0 {
                        Text("失败 \(summary.failed)")
                            .foregroundStyle(.red)
                    }
                    if summary.cancelled > 0 {
                        Text("取消 \(summary.cancelled)")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.caption)

                ForEach(batch.documents) { document in
                    BatchHistoryDocumentRow(document: document, batchDefaults: batch.settings)
                }

                HStack {
                    if model.isSubmitting(batch) {
                        Button("取消剩余项", role: .destructive) { model.cancelRemaining() }
                    } else if batch.hasFailedDocuments {
                        Button("仅重试失败项") { model.retryFailedDocuments(batchID: batch.id) }
                            .disabled(model.isPrinting)
                    }
                    Spacer()
                    Button("重新打印") { model.reprintBatch(batchID: batch.id) }
                        .disabled(model.isPrinting)
                        .help("检查原文件后，使用原页码和打印设置创建一个新批次")
                }
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct BatchHistoryDocumentRow: View {
    let document: PrintableDocument
    let batchDefaults: BatchPrintSettings

    private var resolvedSettings: BatchPrintSettings {
        document.resolvedSettings(using: batchDefaults)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "doc.text")
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 3) {
                Text(document.fileName)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("第 \(document.startPage)–\(document.endPage) 页，共 \(document.pageCount) 页")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("\(resolvedSettings.colorMode.displayName) · \(resolvedSettings.copies) 份 · \(resolvedSettings.duplexMode.displayName) · \(resolvedSettings.orientation.displayName)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if case .failed(let message) = document.status {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let detail = document.queueState?.detail {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if let jobID = document.jobID {
                Text("#\(jobID)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            QueueStateLabel(document: document)
        }
        .padding(.vertical, 3)
    }
}

private struct QueueStateLabel: View {
    let document: PrintableDocument

    var body: some View {
        if let queueState = document.queueState {
            VStack(alignment: .trailing, spacing: 2) {
                Text("已提交")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(queueState.displayName)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(color(for: queueState))
            }
        } else {
            DocumentStatusLabel(status: document.status)
        }
    }

    private func color(for state: PrintJobQueueState) -> Color {
        switch state {
        case .completed: return .blue
        case .processing: return .green
        case .cancelled, .aborted: return .red
        case .held, .stopped, .unavailable: return .orange
        case .locating, .pending: return .secondary
        }
    }
}

private struct BatchStat: View {
    let title: String
    let value: Int

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text("\(value)")
                .font(.caption.weight(.semibold).monospacedDigit())
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title) \(value)")
    }
}

private struct PrinterOverviewSummary: View {
    @ObservedObject var model: BatchPrintViewModel
    @Binding var isExpanded: Bool

    private var summary: BatchPrintViewModel.PrinterSummary {
        model.printerSummary
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        isExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 18) {
                        if summary.total == 0 {
                            Text("未发现打印机")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            PrinterMetric(title: "打印机", value: summary.total, color: .primary)
                            if model.isCheckingPrinters {
                                Text("正在检测…")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                PrinterMetric(title: "可用", value: summary.available, color: .blue)
                            }
                        }

                        Spacer()

                        if summary.total > 0 {
                            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(summary.total == 0)
                .help(summary.total == 0 ? "" : "仅统计队列正常且网络连接检测成功的打印机")
                .accessibilityLabel(isExpanded ? "收起打印机详情" : "展开打印机详情")
                .accessibilityValue(summary.total == 0 ? "未发现打印机" : "打印机 \(summary.total)，可用 \(summary.available)")

                Button {
                    Task { await model.checkPrinters() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .disabled(model.isCheckingPrinters)
                .help("刷新并检测打印机连接")
                .accessibilityLabel("刷新并检测打印机连接")
            }

            if isExpanded {
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(model.printers) { printer in
                        PrinterOverviewRow(printer: printer)
                    }
                }
                .accessibilityIdentifier("PrinterOverviewDetails")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 8))
    }
}

private struct PrinterOverviewRow: View {
    let printer: SystemPrinter

    private var isChecking: Bool {
        if case .checking = printer.networkStatus { return true }
        return false
    }

    private var statusText: String {
        if isChecking { return "检测中" }
        return printer.hasVerifiedAvailability ? "可用" : "不可用"
    }

    private var statusColor: Color {
        if printer.hasVerifiedAvailability { return .green }
        if isChecking { return .secondary }
        switch printer.effectiveHealth {
        case .unhealthy, .unavailable:
            return .red
        case .healthy, .warning, .unknown:
            return .orange
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: printer.hasVerifiedAvailability ? "checkmark.circle.fill" : "printer")
                .foregroundStyle(statusColor)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(printer.name)
                        .font(.callout)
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
                }

                Text(printer.effectiveDetails.isEmpty ? printer.state.displayName : printer.effectiveDetails.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Text(statusText)
                .font(.caption.weight(.medium))
                .foregroundStyle(statusColor)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct PrinterMetric: View {
    let title: String
    let value: Int
    let color: Color

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("\(value)")
                .font(.headline.monospacedDigit())
                .foregroundStyle(color)
        }
    }
}

#Preview("Compact History Batch") {
    let documents = (1...3).map { index in
        PrintableDocument(
            url: URL(fileURLWithPath: "/tmp/document-\(index).pdf"),
            pageCount: 4,
            startPage: 1,
            endPage: 4,
            status: .submitted,
            queueState: index < 3 ? .completed : .processing
        )
    }
    let batch = PrintBatch(
        printerName: "办公室打印机",
        settings: BatchPrintSettings(),
        documents: documents
    )
    BatchHistoryCard(
        batch: batch,
        model: BatchPrintViewModel(printSystem: MacPrintSystem(), preparer: nil),
        onDelete: { }
    )
    .padding(20)
    .frame(width: 760)
}
