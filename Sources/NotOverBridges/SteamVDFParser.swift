import Foundation
import NotOverModels

public enum VDFValue: Sendable, Equatable {
    case string(String)
    case object([String: VDFValue])

    public var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    public var objectValue: [String: VDFValue]? {
        if case .object(let dict) = self { return dict }
        return nil
    }

    public subscript(caseInsensitive key: String) -> VDFValue? {
        guard case .object(let dict) = self else { return nil }
        if let exact = dict[key] { return exact }
        let lowered = key.lowercased()
        return dict.first { $0.key.lowercased() == lowered }?.value
    }
}

public struct SteamVDFParser: Sendable {
    public init() {}

    public func parse(_ text: String) throws -> [String: VDFValue] {
        var tokens = try tokenize(text)
        var index = 0
        return try parseObjectBody(tokens: &tokens, index: &index, stopAtClosingBrace: false)
    }

    public func serialize(_ root: [String: VDFValue]) -> String {
        var lines: [String] = []
        serializeDictionary(root, indentLevel: 0, into: &lines)
        return lines.joined(separator: "\n") + "\n"
    }

    private enum Token: Equatable {
        case string(String)
        case openBrace
        case closeBrace
    }

    private func tokenize(_ text: String) throws -> [Token] {
        var tokens: [Token] = []
        var i = text.startIndex
        let end = text.endIndex

        while i < end {
            let ch = text[i]
            if ch.isWhitespace {
                i = text.index(after: i)
                continue
            }
            if ch == "/" {
                let next = text.index(after: i)
                if next < end && text[next] == "/" {
                    while i < end && text[i] != "\n" {
                        i = text.index(after: i)
                    }
                    continue
                }
            }
            if ch == "{" {
                tokens.append(.openBrace)
                i = text.index(after: i)
                continue
            }
            if ch == "}" {
                tokens.append(.closeBrace)
                i = text.index(after: i)
                continue
            }
            if ch == "\"" {
                i = text.index(after: i)
                var buf = ""
                var terminated = false
                while i < end {
                    let c = text[i]
                    if c == "\\" {
                        let escapedIdx = text.index(after: i)
                        if escapedIdx < end {
                            let esc = text[escapedIdx]
                            switch esc {
                            case "n": buf.append("\n")
                            case "t": buf.append("\t")
                            case "\\": buf.append("\\")
                            case "\"": buf.append("\"")
                            default: buf.append(esc)
                            }
                            i = text.index(after: escapedIdx)
                            continue
                        }
                    }
                    if c == "\"" {
                        terminated = true
                        i = text.index(after: i)
                        break
                    }
                    buf.append(c)
                    i = text.index(after: i)
                }
                guard terminated else {
                    throw NotOverError.configurationInvalid(reason: "Unterminated quoted string in Steam VDF")
                }
                tokens.append(.string(buf))
                continue
            }

            // Unquoted token fallback
            var unquoted = ""
            while i < end && !text[i].isWhitespace && text[i] != "{" && text[i] != "}" && text[i] != "\"" {
                unquoted.append(text[i])
                i = text.index(after: i)
            }
            tokens.append(.string(unquoted))
        }

        return tokens
    }

    private func parseObjectBody(
        tokens: inout [Token],
        index: inout Int,
        stopAtClosingBrace: Bool
    ) throws -> [String: VDFValue] {
        var dict: [String: VDFValue] = [:]

        while index < tokens.count {
            let token = tokens[index]
            if token == .closeBrace {
                if stopAtClosingBrace {
                    index += 1
                    return dict
                }
                throw NotOverError.configurationInvalid(reason: "Unexpected '}' at top-level of VDF")
            }

            guard case .string(let key) = token else {
                throw NotOverError.configurationInvalid(reason: "Expected string key in VDF at token \(index)")
            }
            index += 1

            guard index < tokens.count else {
                throw NotOverError.configurationInvalid(reason: "Unexpected EOF after key '\(key)' in VDF")
            }

            let valToken = tokens[index]
            switch valToken {
            case .string(let strVal):
                dict[key] = .string(strVal)
                index += 1
            case .openBrace:
                index += 1
                let nested = try parseObjectBody(tokens: &tokens, index: &index, stopAtClosingBrace: true)
                dict[key] = .object(nested)
            case .closeBrace:
                throw NotOverError.configurationInvalid(reason: "Unexpected '}' where value expected for key '\(key)'")
            }
        }

        if stopAtClosingBrace {
            throw NotOverError.configurationInvalid(reason: "Missing closing '}' in VDF object")
        }

        return dict
    }

    private func serializeDictionary(_ dict: [String: VDFValue], indentLevel: Int, into lines: inout [String]) {
        let indent = String(repeating: "\t", count: indentLevel)
        for key in dict.keys.sorted() {
            guard let val = dict[key] else { continue }
            let escapedKey = escape(key)
            switch val {
            case .string(let s):
                lines.append("\(indent)\"\(escapedKey)\"\t\t\"\(escape(s))\"")
            case .object(let child):
                lines.append("\(indent)\"\(escapedKey)\"")
                lines.append("\(indent){")
                serializeDictionary(child, indentLevel: indentLevel + 1, into: &lines)
                lines.append("\(indent)}")
            }
        }
    }

    private func escape(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
