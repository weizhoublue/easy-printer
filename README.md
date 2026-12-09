# Easy Printer

轻量、紧凑的原生 macOS 批量文档打印工具，支持 PDF、常见图片和 Word。使用 Swift / SwiftUI，所有文档均在本机处理。

## 当前功能

- 拖入或选择 PDF、常见图片（PNG/JPEG/HEIC/TIFF 等）和 Word 文档；也可以直接拖入文件夹，递归扫描所有子目录中的支持文件。
- 图片通过系统 ImageIO 转换为 PDF；Word 通过本机 LibreOffice 无界面转换为 PDF。未安装 LibreOffice 时会明确提示，不影响 PDF 和图片导入。
- 首页顶部显示“macOS 14+ / PDF / 图片”和“LibreOffice / Word”环境状态；有 Homebrew 时点击“安装”会直接执行 `brew install --cask libreoffice`，没有 Homebrew 时打开官方下载页，安装后可重新检测。文件列表旁也保留 Word 状态入口。
- 每份文件明确显示总页数，通过“起始页”和“结束页”设置连续打印范围，默认分别为 `1` 和 `N`；倒序、越界等输入会阻止进入下一步。
- 仅设置所有者密码、无需密码打开且允许打印的 PDF 可以正常导入；真正需要用户密码的 PDF 会提示解除密码保护。
- 统一选择打印机、黑白/彩色、份数、单双面、纸张和方向。
- 打印机列表区分“健康 / 注意 / 异常 / 不可用 / 未知”，并显示队列暂停、缺纸、卡纸、耗材不足、驱动缺失等具体原因。
- 支持手动“检测连接”，只对打印机做 TCP 网络可达性测试，不提交打印任务；状态来自 macOS CUPS 队列，不等于实际出纸结果。
- 设置页提供可展开的“高级打印机选项”，从当前打印机 PPD 读取进纸盒、分辨率、纸张类型、输出托盘、装订、打孔、水印等驱动支持项；选项名和常见可选值显示中文，未修改的选项使用驱动默认值。
- 设置自动旋转、等比例缩小且不主动放大；无法被 PrintCore 加载的打印目的地会显示为“不可用”。
- 黑白模式逐页探测源页颜色，含颜色图片/图章的页面使用正确页面几何和旋转的灰度位图输出，纯灰度文字页保留矢量，确保临时 PDF 视觉灰度且不修改原文件。
- 顺序处理，单份失败后继续；支持取消未提交项和仅重试失败项。
- 首页是“打印任务”中心；顶部汇总打印机总数、可用（其中健康）和不可用数量，任务列表下方保留文件拖放区，拖入或选择文件后立即进入页码设置。
- 每个批次独立保留提交结果和逐文件 CUPS 队列状态：排队、处理、保留、停止、完成、取消或中止，活动任务每 2 秒自动查询。
- 历史批次只保留近 7 天；每个批次显示文件数、所选打印范围合计页数和打印份数。最新批次未完成时默认展开，完成后自动收起，其他历史批次默认收起。删除记录只停止追踪，不取消已经进入打印机的任务。
- 汇总已提交、失败和取消数量，保留逐文件错误原因。

“已提交”只表示 macOS 打印接口接受了任务，“队列处理完成”也不代表已经实际出纸。任务通过唯一名称关联 CUPS，并保存查询到的任务编号；无法关联或系统历史已清理时会明确标记“无法继续追踪”。当前状态查询不包含各驱动私有的卡纸、缺纸等详细原因。黑白模式也不保证打印机仅使用黑色墨粉或按黑白计费。

## 构建与运行

要求：macOS、Xcode（工程部署目标为 macOS 14.0）。Word 导入需要本机安装 LibreOffice；PDF 和图片不依赖 LibreOffice。

1. 打开工程：

   ```sh
   open EasyPrinter/EasyPrinter.xcodeproj
   ```

2. 在 Xcode 中选择 **My Mac** 和 `EasyPrinter` scheme。
3. 按 **Command-R** 构建并运行。首版本地自用，App Sandbox 已关闭，不要求 App Store 签名或分发配置。

也可以在仓库根目录执行：

```sh
xcodebuild \
  -project EasyPrinter/EasyPrinter.xcodeproj \
  -scheme EasyPrinter \
  -destination 'platform=macOS' \
  build
```

## 测试

在 Xcode 中按 **Command-U**，或执行：

```sh
xcodebuild \
  -project EasyPrinter/EasyPrinter.xcodeproj \
  -scheme EasyPrinter \
  -destination 'platform=macOS' \
  test
```

当前 75 项测试全部通过，覆盖文件夹递归扫描、嵌套 PDF 导入、PNG 图片转 PDF、最小 DOCX 经 LibreOffice 转 PDF、隐藏/不支持文件跳过、跨多次拖入去重、清空文件后的旧绑定安全、提交期间编辑新草稿、首页拖入后进入页码设置、草稿继续、页码解析、PDF 选页、批次文件/页数/份数汇总、逐页灰度检测、颜色图片页栅格化、栅格页几何、90/180 度旋转页、PDF 所有者密码与禁止打印、原文件不变、批次失败继续、取消、仅重试失败项、多批次保留、7 天历史清理、批次完成判定、队列终态关联、历史持久化、删除记录、追踪超时、打印机健康分级、打印机数量汇总、网络探测地址解析与非法端口、PPD 高级选项解析与中文名称映射、旧历史兼容、过期文件清理，以及真实打印机只读枚举、PPD 读取和 PrintCore 参数读回。打印提交使用测试替身，测试不会自动提交真实打印任务。

## 发布 GitHub Release

推送 `vX.Y.Z` 形式的 tag（也支持 `vX.Y.Z-beta.1` 等预发布后缀）会自动触发 `.github/workflows/release.yml`：

```sh
git tag v0.2.0
git push origin v0.2.0
```

工作流依次运行单元测试、以 tag 中的版本号构建 arm64 Release 应用、进行完整的 ad-hoc 临时签名并校验、生成 DMG 和 SHA-256 校验文件，最后创建同名 GitHub Release。Release 正文包含安装包及校验文件的直接下载链接；UI 测试不参与发布流水线。

发布包未使用 Apple Developer ID 签名，也未经过 Apple 公证。首次打开如果提示无法验证开发者，请在“应用程序”中右键 EasyPrinter，选择“打开”。

## 批次历史与临时文件

批次历史保存在：

```text
~/Library/Application Support/EasyPrinter/BatchHistory/batches.json
```

历史只记录批次、文件、打印设置快照和队列追踪信息，不复制原始文件。删除首页中的批次记录会立即持久化，但不会操作打印队列。

预处理 PDF 保存在：

```text
~/Library/Application Support/EasyPrinter/TemporaryPrintJobs/
```

图片和 Word 转换出的源 PDF 保存在：

```text
~/Library/Application Support/EasyPrinter/ConvertedDocuments/
```

应用启动时清理超过 24 小时的打印预处理批次；转换文件在后续转换时清理超过 8 天的历史文件。图片和 Word 的原始文件不会被修改。

## 尚需本机验证

当前实现已通过自动化构建和测试，但正式使用前仍需用户参与一次受控打印验证：

- 实际打印队列是否接受 `PMPrinterPrintWithFile` 提交，唯一任务名称是否能按预期关联到 CUPS 任务，以及不同驱动的状态更新行为。
- 各打印机健康原因与真实设备是否一致，网络检测在本地网络权限允许/拒绝、防火墙和不同驱动下的表现。
- 高级打印机选项在不同驱动、硬件配置和纸张组合下的实际执行结果；部分选项可能需要已安装的装订器、特定纸张或管理员配置才能生效。
- 包含大量子目录或文件的真实文件夹扫描耗时、内存占用和权限受限目录的提示行为。
- 图片 EXIF 方向、透明背景、超大像素尺寸和多页 TIFF 的实际页面尺寸与打印效果。
- Word 经由 LibreOffice 转换后的字体、分页、表格、图片和页数与原文档的一致性；未安装 LibreOffice 时的错误提示。
- PrintCore 已设置并读回自动旋转、等比适配和禁止放大参数；仍需验证目标驱动的实际纸张适配效果，尤其是横竖页混排。
- 不同驱动的单双面和纸张执行结果。
- 灰度文字、线条和图片的实际观感，以及大型 PDF 的耗时、体积和内存。
- 提交后临时文件的系统占用与最终清理行为。

需求基线和验证门槛见 [`docs/REQUIREMENTS.md`](docs/REQUIREMENTS.md)。
