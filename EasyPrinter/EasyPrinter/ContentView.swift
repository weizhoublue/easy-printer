import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var model = BatchPrintViewModel()
    @State private var isFileImporterPresented = false
    @State private var isPrintConfirmationPresented = false

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch model.step {
                case .home:
                    BatchHistoryView(model: model, isFileImporterPresented: $isFileImporterPresented)
                case .files:
                    BatchFilesView(
                        model: model,
                        isFileImporterPresented: $isFileImporterPresented,
                        isPrintConfirmationPresented: $isPrintConfirmationPresented
                    )
                }
            }

            Divider()
            Text(versionDescription)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
                .accessibilityIdentifier("ApplicationVersion")
        }
        .frame(minWidth: 640, idealWidth: 700, minHeight: 480, idealHeight: 540)
        .task {
            await model.checkPrinters()
        }
        .fileImporter(
            isPresented: $isFileImporterPresented,
            allowedContentTypes: [.folder] + SupportedDocumentTypes.contentTypes,
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result {
                model.addDroppedItems(urls: urls)
            }
        }
        .alert(
            "确认批量打印",
            isPresented: $isPrintConfirmationPresented,
            actions: {
                Button("取消", role: .cancel) { }
                Button("开始打印") { model.startPrinting() }
            },
            message: {
                Text("将按列表顺序把 \(model.documents.count) 份文件提交到“\(model.selectedPrinter?.name ?? "所选打印机")”。每份文件使用各自的输出设置，提交完当前文件的全部份数后再提交下一份；任务提交后不代表已实际出纸。")
            }
        )
        .alert(
            "提示",
            isPresented: Binding(
                get: { model.bannerMessage != nil },
                set: { if !$0 { model.bannerMessage = nil } }
            ),
            actions: {
                Button("好") { model.bannerMessage = nil }
            },
            message: {
                Text(model.bannerMessage ?? "")
            }
        )
    }

    private var versionDescription: String {
        let information = Bundle.main.infoDictionary
        let version = information?["CFBundleShortVersionString"] as? String ?? "未知"
        let build = information?["CFBundleVersion"] as? String ?? "未知"
        return "Easy Printer · 版本 \(version) · 构建 \(build)"
    }
}

#Preview {
    ContentView()
}
