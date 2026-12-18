import Foundation

/// 数值格式化与解析辅助工具，避免千位分隔符导致输入解析失败、误缩 1000 倍或前缀截断。
enum DecimalFormatting {
    private static let posixLocale = Locale(identifier: "en_US_POSIX")
    private static let groupingSpaces: [String] = [" ", "\u{00A0}", "\u{202F}"]

    static func plainString(_ value: Decimal) -> String {
        NSDecimalNumber(decimal: value).stringValue
    }

    static func plainDoubleString(_ value: Double) -> String {
        Decimal(string: String(value), locale: posixLocale).map(plainString) ?? String(value)
    }

    static func parseInput(_ text: String, locale: Locale = .current) -> Decimal? {
        var cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        for space in groupingSpaces {
            cleaned = cleaned.replacingOccurrences(of: space, with: "")
        }
        guard !cleaned.isEmpty else { return nil }

        // 仅允许可选正负号、ASCII 数字、逗号与句点
        guard cleaned.unicodeScalars.allSatisfy({ scalar in
            (scalar.value >= 48 && scalar.value <= 57)
                || scalar == "."
                || scalar == ","
                || scalar == "+"
                || scalar == "-"
        }) else { return nil }

        let sign: String
        let unsigned: String
        if let first = cleaned.first, first == "+" || first == "-" {
            sign = String(first)
            unsigned = String(cleaned.dropFirst())
        } else {
            sign = ""
            unsigned = cleaned
        }
        guard !unsigned.isEmpty, !unsigned.contains("+"), !unsigned.contains("-") else {
            return nil
        }

        let commaCount = unsigned.filter { $0 == "," }.count
        let dotCount = unsigned.filter { $0 == "." }.count
        let normalizedUnsigned: String

        if commaCount > 0 && dotCount > 0 {
            guard let lastComma = unsigned.lastIndex(of: ","),
                  let lastDot = unsigned.lastIndex(of: ".")
            else { return nil }
            if lastDot > lastComma {
                guard matchesWholeString(unsigned, pattern: #"^\d{1,3}(?:,\d{3})+\.\d+$"#) else {
                    return nil
                }
                normalizedUnsigned = unsigned.replacingOccurrences(of: ",", with: "")
            } else {
                guard matchesWholeString(unsigned, pattern: #"^\d{1,3}(?:\.\d{3})+,\d+$"#) else {
                    return nil
                }
                normalizedUnsigned = unsigned
                    .replacingOccurrences(of: ".", with: "")
                    .replacingOccurrences(of: ",", with: ".")
            }
        } else if commaCount >= 2 {
            guard matchesWholeString(unsigned, pattern: #"^[1-9]\d{0,2}(?:,\d{3}){2,}$"#) else {
                return nil
            }
            normalizedUnsigned = unsigned.replacingOccurrences(of: ",", with: "")
        } else if dotCount >= 2 {
            guard matchesWholeString(unsigned, pattern: #"^[1-9]\d{0,2}(?:\.\d{3}){2,}$"#) else {
                return nil
            }
            normalizedUnsigned = unsigned.replacingOccurrences(of: ".", with: "")
        } else if commaCount == 1 {
            if matchesWholeString(unsigned, pattern: #"^[1-9]\d{0,2},\d{3}$"#)
                && locale.decimalSeparator != "," {
                normalizedUnsigned = unsigned.replacingOccurrences(of: ",", with: "")
            } else {
                normalizedUnsigned = unsigned.replacingOccurrences(of: ",", with: ".")
            }
        } else {
            normalizedUnsigned = unsigned
        }

        let normalized = sign + normalizedUnsigned
        guard matchesWholeString(normalized, pattern: #"^[+-]?(?:\d+(?:\.\d+)?|\.\d+)$"#) else {
            return nil
        }
        return Decimal(string: normalized, locale: posixLocale)
    }

    private static func matchesWholeString(_ text: String, pattern: String) -> Bool {
        text.range(of: pattern, options: .regularExpression) == text.startIndex..<text.endIndex
    }
}
