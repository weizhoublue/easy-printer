import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @StateObject private var model = BatchPrintViewModel()
    @State private var isFileImporterPresented = false

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch model.step {
                case .home:
                    BatchHistoryView(model: model, isFileImporterPresented: $isFileImporterPresented)
                case .files:
                    BatchFilesView(
                        model: model,
                        isFileImporterPresented: $isFileImporterPresented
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
