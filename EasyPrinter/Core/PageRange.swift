import Foundation

nonisolated struct PageSelection: Equatable, Sendable {
    let pages: [Int]

    var displayString: String {
        guard !pages.isEmpty else { return "" }

        var components: [String] = []
        var start = pages[0]
        var end = start

        func appendRange() {
            components.append(start == end ? "\(start)" : "\(start)-\(end)")
        }

        for page in pages.dropFirst() {
            if page == end + 1 {
                end = page
            } else {
                appendRange()
                start = page
                end = page
            }
        }
        appendRange()
        return components.joined(separator: ",")
    }
}

enum PageRangeError: Error, Equatable, LocalizedError {
    case documentHasNoPages
    case emptyComponent
    case invalidSyntax(String)
    case invalidPage(String)
    case invalidRange(String)
    case pageOutOfBounds(Int, pageCount: Int)

    var errorDescription: String? {
        switch self {
        case .documentHasNoPages:
            return "PDF 没有可打印页面。"
        case .emptyComponent:
            return "页码范围中存在空白项，请检查逗号。"
        case .invalidSyntax(let value):
            return "无法识别页码“\(value)”。"
        case .invalidPage(let value):
            return "页码必须是大于 0 的整数：“\(value)”。"
        case .invalidRange(let value):
            return "页码范围的起始页不能大于结束页：“\(value)”。"
        case .pageOutOfBounds(let page, let pageCount):
            return "页码 \(page) 超出本文档的 1-\(pageCount) 页。"
        }
    }
}

nonisolated enum PageRangeParser {
    static func parse(_ input: String, pageCount: Int) throws -> PageSelection {
        guard pageCount > 0 else {
            throw PageRangeError.documentHasNoPages
        }

        let normalized = input.replacingOccurrences(of: "，", with: ",")
        guard !normalized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return PageSelection(pages: Array(1...pageCount))
        }

        let components = normalized.split(separator: ",", omittingEmptySubsequences: false)
        var selectedPages = Set<Int>()

        for component in components {
            let value = component.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else {
                throw PageRangeError.emptyComponent
            }

            let boundaries = value.split(separator: "-", omittingEmptySubsequences: false)
            switch boundaries.count {
            case 1:
                let page = try parsePage(value)
                try validate(page, pageCount: pageCount)
                selectedPages.insert(page)
            case 2:
                let firstValue = boundaries[0].trimmingCharacters(in: .whitespacesAndNewlines)
                let lastValue = boundaries[1].trimmingCharacters(in: .whitespacesAndNewlines)
                let first = try parsePage(firstValue)
                let last = try parsePage(lastValue)
                guard first <= last else {
                    throw PageRangeError.invalidRange(value)
                }
                try validate(first, pageCount: pageCount)
                try validate(last, pageCount: pageCount)
                selectedPages.formUnion(first...last)
            default:
                throw PageRangeError.invalidSyntax(value)
            }
        }

        return PageSelection(pages: selectedPages.sorted())
    }

    private static func parsePage(_ value: String) throws -> Int {
        guard let page = Int(value), page > 0 else {
            throw PageRangeError.invalidPage(value)
        }
        return page
    }

    private static func validate(_ page: Int, pageCount: Int) throws {
        guard page <= pageCount else {
            throw PageRangeError.pageOutOfBounds(page, pageCount: pageCount)
        }
    }
}
