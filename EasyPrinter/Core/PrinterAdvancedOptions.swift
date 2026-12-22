import Foundation

nonisolated struct PrinterAdvancedChoice: Identifiable, Hashable, Sendable {
    let value: String
    let title: String

    var id: String { value }
}

nonisolated struct PrinterAdvancedOption: Identifiable, Hashable, Sendable {
    let keyword: String
    let title: String
    let group: String?
    let choices: [PrinterAdvancedChoice]
    let defaultValue: String?

    var id: String { keyword }

    var displayTitle: String {
        guard let group, !group.isEmpty, !title.hasPrefix(group) else { return title }
        return "\(group)：\(title)"
    }
}

nonisolated enum PrinterAdvancedOptionParser {
    private struct OptionBuilder {
        let keyword: String
        let title: String
        let group: String?
        var choices: [PrinterAdvancedChoice] = []
        var defaultValue: String?
    }

    private static let excludedKeywords: Set<String> = [
        "PageSize",
        "PageRegion",
        "Duplex",
        "ColorModel",
        "Copies",
        "Collate",
        "Orientation"
    ]

    static func parse(_ ppd: String) -> [PrinterAdvancedOption] {
        parse(ppd, excludedKeywords: excludedKeywords)
    }

    static func colorChoice(in ppd: String) -> PrinterAdvancedChoice? {
        let preferredValues = [
            "RGB", "sRGB", "Color", "ColorRGB", "DeviceRGB",
            "CMYK", "DeviceCMYK", "CMY", "FullColor", "Auto", "Automatic"
        ]
        let choices = parse(ppd, excludedKeywords: [])
            .first(where: { $0.keyword == "ColorModel" })?.choices ?? []

        for value in preferredValues {
            if let choice = choices.first(where: {
                $0.value.caseInsensitiveCompare(value) == .orderedSame
            }) {
                return choice
            }
        }
        return nil
    }

    private static func parse(
        _ ppd: String,
        excludedKeywords: Set<String>
    ) -> [PrinterAdvancedOption] {
        var options: [PrinterAdvancedOption] = []
        var currentGroup: String?
        var builder: OptionBuilder?

        func finishCurrentOption() {
            guard let completed = builder,
                  completed.choices.count >= 2
                    || (completed.keyword == "ColorModel" && !completed.choices.isEmpty) else {
                builder = nil
                return
            }

            let defaultValue = completed.defaultValue.flatMap { value in
                completed.choices.contains(where: { $0.value == value }) ? value : nil
            } ?? completed.choices.first?.value

            options.append(PrinterAdvancedOption(
                keyword: completed.keyword,
                title: completed.title,
                group: completed.group,
                choices: completed.choices,
                defaultValue: defaultValue
            ))
            builder = nil
        }

        for rawLine in ppd.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            if line.hasPrefix("*OpenGroup:") {
                let value = line.dropFirst("*OpenGroup:".count).trimmingCharacters(in: .whitespaces)
                currentGroup = splitName(value).text
                continue
            }

            if line.hasPrefix("*CloseGroup:") {
                currentGroup = nil
                continue
            }

            if line.hasPrefix("*OpenUI ") {
                finishCurrentOption()
                let value = line.dropFirst("*OpenUI ".count).trimmingCharacters(in: .whitespaces)
                guard value.hasPrefix("*"),
                      let colon = value.firstIndex(of: ":") else { continue }

                let namePart = value[value.index(after: value.startIndex)..<colon]
                let name = splitName(String(namePart))
                guard !name.name.isEmpty,
                      !isExcluded(
                        keyword: name.name,
                        group: currentGroup,
                        excludedKeywords: excludedKeywords
                      ) else { continue }

                builder = OptionBuilder(
                    keyword: name.name,
                    title: PrinterAdvancedOptionLocalizer.optionTitle(
                        keyword: name.name,
                        fallback: name.text.isEmpty ? name.name : name.text
                    ),
                    group: PrinterAdvancedOptionLocalizer.groupTitle(currentGroup)
                )
                continue
            }

            if line.hasPrefix("*CloseUI:") {
                finishCurrentOption()
                continue
            }

            if line.hasPrefix("*Default"), builder != nil {
                let value = line.dropFirst("*Default".count)
                guard let colon = value.firstIndex(of: ":") else { continue }
                let keyword = value[..<colon].trimmingCharacters(in: .whitespaces)
                guard keyword == builder?.keyword else { continue }
                builder?.defaultValue = value[value.index(after: colon)...]
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                continue
            }

            guard line.hasPrefix("*"),
                  builder != nil,
                  let colon = line.firstIndex(of: ":") else { continue }

            let namePart = line[line.index(after: line.startIndex)..<colon]
            guard let space = namePart.firstIndex(where: { $0 == " " || $0 == "\t" }) else { continue }
            let keyword = namePart[..<space].trimmingCharacters(in: .whitespaces)
            guard keyword == builder?.keyword else { continue }

            let choicePart = namePart[namePart.index(after: space)...]
                .trimmingCharacters(in: .whitespaces)
            let choice = splitName(String(choicePart))
            guard !choice.name.isEmpty,
                  builder?.choices.contains(where: { $0.value == choice.name }) == false else { continue }

            builder?.choices.append(PrinterAdvancedChoice(
                value: choice.name,
                title: PrinterAdvancedOptionLocalizer.choiceTitle(
                    keyword: keyword,
                    value: choice.name,
                    fallback: choice.text.isEmpty ? choice.name : choice.text
                )
            ))
        }

        finishCurrentOption()
        return options
    }

    private static func isExcluded(
        keyword: String,
        group: String?,
        excludedKeywords: Set<String>
    ) -> Bool {
        if excludedKeywords.contains(keyword) {
            return true
        }
        if let group, group.lowercased().contains("installable") {
            return true
        }
        return false
    }

    private static func splitName(_ value: String) -> (name: String, text: String) {
        guard let slash = value.firstIndex(of: "/") else {
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            return (trimmed, trimmed)
        }
        let name = value[..<slash].trimmingCharacters(in: .whitespaces)
        let text = value[value.index(after: slash)...].trimmingCharacters(in: .whitespaces)
        return (name, text)
    }
}
