import Foundation

nonisolated enum PrinterAdvancedOptionLocalizer {
    private static let optionTitles: [String: String] = [
        "RIPaperPolicy": "适配纸张",
        "InputSlot": "进纸盒",
        "Resolution": "分辨率",
        "RICollateKind": "逐份方式",
        "RIPrintMode": "打印模式",
        "Rimagesm": "图像平滑",
        "RPSBitsPerPixel": "层次渐变",
        "RPSRGBcorrect": "色彩设置",
        "RPSColorRendDict": "色彩配置文件",
        "RPSDitherType": "抖动处理",
        "RPSBlackMode": "灰色再现（文字/线条）",
        "RPSBlackOverPrint": "黑色叠印",
        "RPSColorSep": "CMYK 分色",
        "Rcmyksimulation": "CMYK 模拟配置文件",
        "MediaType": "纸张类型",
        "OutputBin": "输出位置",
        "StapleLocation": "装订",
        "RIPunch": "打孔",
        "RIFoldType": "折页类型",
        "RIRotateBy180": "旋转 180 度",
        "RIOrientOvr": "方向覆盖",
        "RIWatermark": "水印",
        "RIWMText": "水印文字",
        "RIwmFont": "水印字体",
        "RIwmSize": "水印大小",
        "RIwmAngle": "水印角度",
        "RIwmTextStyle": "水印样式",
        "RIBannerPagePrint": "横幅页",
        "RIBannerPageInputSlot": "横幅页进纸盒",
        "RIBannerPageMediaType": "横幅页纸张类型",
        "Booklet": "小册子",
        "RIJobType": "作业日志：作业类型",
        "RIEnableUserCode": "作业日志：启用用户代码",
        "RIEnableSpecifyTime": "作业日志：设置打印时间",
        "RIPreventionType": "防非法复印：防护类型",
        "RITypeText": "防非法复印：文字类型",
        "RIFont": "防非法复印：字体",
        "RIEffects": "防非法复印：文字/图案效果",
        "RIRepeat": "防非法复印：重复",
        "RIPosition": "防非法复印：位置",
        "RIColor": "防非法复印：颜色",
        "RIDensity": "防非法复印：浓度",
        "RIMaskType": "防非法复印：遮罩类型",
        "RIEnableUserAuth": "用户认证：启用",
        "RIAuthLoginUserNameType": "用户认证：登录用户名",
        "RIAuthEnableEncryption": "用户认证：驱动加密密钥",
        "cupsPrintQuality": "打印质量",
        "PrintQuality": "打印质量",
        "MediaSource": "纸张来源",
        "OutputTray": "输出托盘",
        "Staple": "装订",
        "Punch": "打孔",
        "Fold": "折页",
        "Finishing": "装订处理"
    ]

    private static let optionTextTitles: [String: String] = [
        "Fit to Paper": "适配纸张",
        "Input Slot": "进纸盒",
        "Resolution": "分辨率",
        "Collate Type": "逐份方式",
        "Print Mode": "打印模式",
        "Image Smoothing": "图像平滑",
        "Gradation": "层次渐变",
        "Color Setting": "色彩设置",
        "Color Profile": "色彩配置文件",
        "Dithering": "抖动处理",
        "Gray Reproduction (Text/Line Art)": "灰色再现（文字/线条）",
        "Black Over Print": "黑色叠印",
        "Separate into CMYK": "CMYK 分色",
        "CMYK Simulation Profile": "CMYK 模拟配置文件",
        "Paper Type": "纸张类型",
        "Destination": "输出位置",
        "Staple": "装订",
        "Punch": "打孔",
        "Fold Type": "折页类型",
        "Rotate by 180 degrees": "旋转 180 度",
        "Orientation Override": "方向覆盖",
        "Watermark": "水印",
        "Watermark Text": "水印文字",
        "Watermark Font": "水印字体",
        "Watermark Size": "水印大小",
        "Watermark Angle": "水印角度",
        "Watermark Style": "水印样式",
        "Banner Page": "横幅页",
        "Banner Page Input Tray": "横幅页进纸盒",
        "Banner Page Paper Type": "横幅页纸张类型",
        "Booklet": "小册子",
        "Quality": "打印质量"
    ]

    private static let groupTitles: [String: String] = [
        "General": "常规",
        "Paper": "纸张",
        "Finishing": "装订处理",
        "Job Log": "作业日志",
        "User Authentication": "用户认证",
        "Unauthorized Copy Prevention": "防非法复印"
    ]

    private static let choiceTitles: [String: String] = [
        "Off": "关闭",
        "On": "开启",
        "True": "开启",
        "False": "关闭",
        "None": "无",
        "Auto": "自动",
        "Normal": "普通",
        "Standard": "标准",
        "Fast": "快速",
        "Fine": "精细",
        "Super Fine": "超精细",
        "User Setting": "用户设置",
        "Photographic": "照片",
        "Text": "文本",
        "Presentation": "演示",
        "Solid Color": "纯色",
        "POP Display": "POP 展示",
        "CLP Simulation": "CLP 模拟",
        "Reduce Missing Colors and Blurring": "减少缺色与模糊",
        "Soft": "柔和",
        "Sharp": "锐利",
        "Vivid": "鲜艳",
        "Landscape": "横向",
        "Portrait": "纵向",
        "Gray": "灰色",
        "Outlined": "空心",
        "Draft": "草稿",
        "High": "高",
        "Medium": "中等",
        "Dark": "深",
        "Light": "浅",
        "Very Light": "极浅",
        "Very Dark": "极深",
        "Top left": "左上",
        "Top right": "右上",
        "Top Left": "左上",
        "Top Right": "右上",
        "Top Center": "顶部居中",
        "Bottom Left": "左下",
        "Bottom Center": "底部居中",
        "Bottom Right": "右下",
        "Center": "居中",
        "Default": "默认",
        "Printer Default": "打印机默认",
        "Auto Tray Select": "自动选择纸盒",
        "Bypass Tray": "旁路纸盒",
        "Large Capacity Tray": "大容量纸盒",
        "Internal Tray 1": "内部纸盒 1",
        "Internal Tray 2": "内部纸盒 2",
        "Internal Shift Tray": "内部错位托盘",
        "External Tray": "外部托盘",
        "Finisher SR3130 Shift Tray": "装订器 SR3130 错位托盘",
        "Finisher SR3150 Upper Tray": "装订器 SR3150 上部托盘",
        "Finisher SR3150 Shift Tray": "装订器 SR3150 错位托盘",
        "Finisher SR3150 Booklet Tray": "装订器 SR3150 小册子托盘",
        "Finisher SR3140 Upper Tray": "装订器 SR3140 上部托盘",
        "Finisher SR3140 Shift Tray": "装订器 SR3140 错位托盘",
        "Plain/Recycled": "普通纸/再生纸",
        "Plain": "普通纸",
        "Glossy": "光泽纸",
        "Matte": "哑光纸",
        "Recycled": "再生纸",
        "Color": "彩色纸",
        "Letterhead": "信头纸",
        "Preprinted": "预印纸",
        "Labels": "标签纸",
        "Coated": "铜版纸",
        "Bond": "债券纸",
        "Cardstock": "卡纸",
        "Transparency": "透明胶片",
        "Envelope": "信封",
        "Coated Paper - Gloss Print": "铜版纸-光泽打印",
        "Plain (60 - 81 g/m2)": "普通纸（60-81 g/m²）",
        "Thin (52 - 59 g/m2)": "薄纸（52-59 g/m²）",
        "Middle Thick (82 - 105 g/m2)": "中厚纸（82-105 g/m²）",
        "Thick 1 (106 - 169 g/m2)": "厚纸 1（106-169 g/m²）",
        "Thick 2 (170 - 220 g/m2)": "厚纸 2（170-220 g/m²）",
        "Thick 3 (221 - 256 g/m2)": "厚纸 3（221-256 g/m²）",
        "Thick 4 (257 - 300 g/m2)": "厚纸 4（257-300 g/m²）",
        "Prompt User": "提示用户",
        "Nearest Size and Scale": "最近尺寸并缩放",
        "Nearest Size and Crop": "最近尺寸并裁剪",
        "Collate": "逐份",
        "Rotating (Shift) Collate": "旋转（错位）逐份",
        "Toner Saving": "省墨",
        "Black/Gray by K": "以 K 墨粉黑色/灰色",
        "Black by K": "以 K 墨粉黑色",
        "CMY+K": "CMY+K",
        "Black/Gray by K (Text only)": "仅文字以 K 墨粉黑色/灰色",
        "Black by K (Text only)": "仅文字以 K 墨粉黑色",
        "Do not Separate": "不分离",
        "Cyan": "青色",
        "Magenta": "品红",
        "Yellow": "黄色",
        "Black": "黑色",
        "Magenta and Yellow": "品红和黄色",
        "Cyan and Yellow": "青色和黄色",
        "Cyan and Magenta": "青色和品红",
        "Black and Cyan": "黑色和青色",
        "Black and Magenta": "黑色和品红",
        "Black and Yellow": "黑色和黄色",
        "US OffsetPrint": "美国胶印",
        "Euroscale": "欧洲标准",
        "JapanColor2001": "日本色彩 2001",
        "PaletteColor": "调色板颜色",
        "Open to Left/Top": "向左/上翻开",
        "Open to Right/Bottom": "向右/下翻开",
        "Half Fold - Print Outside (Finisher Booklet Tray)": "对折-外侧打印（装订器小册子托盘）",
        "Normal Print": "普通打印",
        "Sample Print": "样张打印",
        "Locked Print": "锁定打印",
        "Hold Print": "保留打印",
        "Stored Print": "存储打印",
        "Store and Print": "存储并打印",
        "Document Server": "文档服务器",
        "Defined User ID": "指定用户 ID",
        "Mac Login Name": "Mac 登录名",
        "User Text": "用户文字",
        "Login User Name": "登录用户名",
        "Job Name": "作业名",
        "Date & Time": "日期和时间",
        "Login User Name + Job Name": "登录用户名 + 作业名",
        "Login User Name + Date & Time": "登录用户名 + 日期和时间",
        "Job Name + Date & Time": "作业名 + 日期和时间",
        "Login User Name + Job Name + Date & Time": "登录用户名 + 作业名 + 日期和时间",
        "Unauthorized Copy Prevention for Pattern": "图案防非法复印",
        "Data Security for Copying": "复印数据安全",
        "Text and Background": "文字和背景",
        "Reverse Patterns (Text/Background)": "反色图案（文字/背景）",
        "Background Only": "仅背景",
        "Text Only": "仅文字",
        "On (Rotate 180 Degrees at Carriage Return)": "开启（换行时旋转 180 度）",
        "CONFIDENTIAL": "机密",
        "COPY": "副本",
        "DRAFT": "草稿",
        "FINAL": "最终稿",
        "FILE COPY": "文件副本",
        "PROOF": "校样",
        "TOP SECRET": "绝密",
        "Courier Bold": "Courier 粗体",
        "Times Bold": "Times 粗体",
        "Helvetica Bold": "Helvetica 粗体"
    ]

    static func optionTitle(keyword: String, fallback: String) -> String {
        optionTitles[keyword] ?? optionTextTitles[fallback] ?? fallback
    }

    static func groupTitle(_ group: String?) -> String? {
        guard let group else { return nil }
        return groupTitles[group] ?? group
    }

    static func choiceTitle(keyword: String, value: String, fallback: String) -> String {
        let source = fallback.isEmpty ? value : fallback
        if let translated = choiceTitles[source] {
            return translated
        }
        if let translated = patternedChoice(keyword: keyword, title: source) {
            return translated
        }
        return source
    }

    private static func patternedChoice(keyword: String, title: String) -> String? {
        if title.hasPrefix("Tray "), let number = Int(title.dropFirst("Tray ".count)) {
            return "纸盒 \(number)"
        }
        if title.hasPrefix("Special "), let number = Int(title.dropFirst("Special ".count)) {
            return "特殊纸 \(number)"
        }
        if title.hasPrefix("Type "), let number = Int(title.dropFirst("Type ".count)) {
            return "类型 \(number)"
        }
        if title.hasPrefix("Internal Tray "), let number = Int(title.dropFirst("Internal Tray ".count)) {
            return "内部纸盒 \(number)"
        }
        if title.hasPrefix("Finisher "),
           title.hasSuffix(" Tray") {
            let core = title.dropFirst("Finisher ".count).dropLast(" Tray".count)
            let parts = core.split(separator: " ")
            if parts.count >= 2 {
                let model = String(parts[0])
                let kind = parts.dropFirst().joined(separator: " ")
                let translatedKind: String
                switch kind {
                case "Upper": translatedKind = "上部"
                case "Shift": translatedKind = "错位"
                case "Booklet": translatedKind = "小册子"
                default: translatedKind = kind
                }
                return "装订器 \(model) \(translatedKind)托盘"
            }
        }
        if title.hasPrefix("Less than "), title.hasSuffix(" ppi") {
            let value = title.dropFirst("Less than ".count).dropLast(" ppi".count)
            return "低于 \(value) ppi"
        }
        if title.hasSuffix(" Degrees"), let value = Int(title.dropLast(" Degrees".count)) {
            return "\(value) 度"
        }
        if title.hasSuffix(" Point"), let value = Int(title.dropLast(" Point".count)) {
            return "\(value) 磅"
        }
        if title.hasSuffix(" dpi") {
            return title
        }

        let staplingSides = ["left": "左侧", "right": "右侧", "top": "顶部", "center": "居中"]
        for (english, chinese) in staplingSides {
            if title.hasSuffix(" at \(english)"),
               let count = Int(title.dropLast(" at \(english)".count)) {
                if keyword == "RIPunch" {
                    return "\(chinese) \(count) 孔"
                }
                return "\(chinese) \(count) 处"
            }
        }

        return nil
    }
}
