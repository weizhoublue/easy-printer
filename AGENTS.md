# AGENTS.md

## 项目边界

- 原生 macOS 14+、Apple Silicon 应用，使用 Swift 5 / SwiftUI / AppKit / PDFKit / CUPS；无第三方包管理器或外部 Swift 依赖。
- 仅支持 PDF、常见图片和 Word `.doc/.docx`，不要自行扩展到 PPT、Excel。图片经 ImageIO、Word 经本机 LibreOffice 转为 PDF，之后共用同一打印管线。
- LibreOffice 是可选依赖：缺失或转换失败只能影响对应 Word 文件，不能阻断 PDF 和图片。检测 `/Applications/LibreOffice.app` 及 `/opt/homebrew/bin`、`/usr/local/bin` 中的 `soffice`。
- 文档只在本地处理。提交成功表示 macOS 打印 API 已接收任务，不代表真实出纸成功；不要用网络探测或队列状态替代出纸结果。

## 结构与关键约定

- `EasyPrinter/EasyPrinter.xcodeproj/project.xcproj` 是新格式工程文件，不是传统 `project.pbxproj`。使用 Xcode 27.2；旧版 Xcode 可能无法解析。三个 target 均按文件夹归属，源码放入对应目录即可，不要另建一套工程描述。
- `EasyPrinterApp.swift` → `ContentView.swift` 是入口；首页、文件页、设置页由 `BatchPrintViewModel.Step` 切换。主要 UI 在 `Features/`。
- `Features/BatchPrintViewModel.swift` 协调导入、页码校验、打印机、批次、取消/重试、历史及 LibreOffice 状态。它是 `@MainActor`；导入、PDF 预处理和打印系统通过协议注入，测试使用替身，保持这些边界。
- `Core/DocumentImporter.swift` 是格式入口；转换结果进入 `ConvertedDocumentStore` 临时目录。保留大小写不敏感的去重、递归文件夹扫描、页数/输入校验和转换缓存清理。真正需要打开密码的 PDF 拒绝导入；仅所有者密码且可打印的 PDF 允许导入。
- `Core/PDFPrintPreparer.swift` 负责自动旋转、可缩小但不主动放大及黑白转换。黑白结果必须真的移除颜色，同时保留正确页面旋转/几何；源文件不可修改。
- `Core/MacPrintSystem.swift` 封装 CUPS / ApplicationServices。保留不可用目的地、PPD 高级选项、纸张大小的处理，不要仅凭 CUPS 状态隐藏目的地。
- 打印按文档顺序、逐份提交；单项失败不阻断后续项。当前 `PMPrinterPrintWithFile` 调用发出后不能撤回，取消只阻止尚未提交的项。
- 历史按批次保存 7 天，序列化模型位于 `Core/PrintModels.swift`。修改持久化结构时保留解码兼容及损坏/过期数据处理。

## 构建与验证

在仓库根目录执行；本机 Xcode 路径一致时可先设置：

```bash
export DEVELOPER_DIR=/Applications/Xcode_27.2.app/Contents/Developer
xcodebuild build -project EasyPrinter/EasyPrinter.xcodeproj -scheme EasyPrinter -configuration Debug -destination 'platform=macOS'
xcodebuild test -project EasyPrinter/EasyPrinter.xcodeproj -scheme EasyPrinter -destination 'platform=macOS' -only-testing:EasyPrinterTests
```

- 去掉 `-only-testing:EasyPrinterTests` 会同时运行 `EasyPrinterUITests`；发布 CI 只运行单元测试，因此 UI 改动还需本地 UI 验证。
- `MacPrintSystemTests` 依赖本机 CUPS 配置，LibreOffice 集成测试依赖实际安装；环境缺失时 `XCTSkip` 是预期行为。完整转换、打印路径修改后，应在具备相应环境的机器上确认没有掩盖跳过项。
- 单测必须继续通过依赖注入避免真实出纸。实际放纸打印、复杂 Word 排版保真和 Homebrew 安装 LibreOffice 不能仅靠现有自动化测试证明。
- 功能或行为变化同步更新 `README.md` 与 `docs/REQUIREMENTS.md` 的验证记录；后者含早期需求，和当前代码或工作流冲突时以后者为准。

## 发布

- `.github/workflows/release.yml` 是唯一发布管线：推送合法的 `vX.Y.Z`（可带预发布后缀）tag，在 `xcode-27` arm64 Runner 上选择 Xcode 27.2，依次单测、Release 构建、DMG、SHA-256、GitHub Release。
- tag 版本去掉 `v` 后必须等于工程 `MARKETING_VERSION`。产物名为 `EasyPrinter-<version>-arm64.dmg`；不要手工上传另一套命名或架构的产物。
- Release 使用完整 ad-hoc 签名，不使用 Developer ID，也未公证。首次打开出现“无法验证开发者”时右键应用选择“打开”；不要把未公证误描述为已完成 Apple 公证。
