import Foundation

/// JSON with every number as it is written.
///
/// Foundation hands over a number's value and not its digits: `2024.10` arrives as 2024.1 and `1.0`
/// as 1. That is right for an amount and wrong for a document number the model left unquoted.
enum WrittenJSON: Sendable {
    case number(String)
    /// A string with its quotes and escapes, `true`, `false` or `null`.
    case other(String)
    case array([WrittenJSON])
    case object([Member])

    struct Member: Sendable {
        /// With quotes and escapes.
        let key: String
        let value: WrittenJSON
    }

    /// `nil` when `text` is not JSON, or is nested too deeply. Other mistakes in it are left for the
    /// decoder to find.
    init?(_ text: String) {
        var parser = Parser(bytes: Array(text.utf8))
        guard let value = parser.document() else { return nil }
        self = value
    }

    var text: String {
        switch self {
        case .number(let text), .other(let text):
            return text
        case .array(let items):
            return "[\(items.map(\.text).joined(separator: ","))]"
        case .object(let members):
            return "{\(members.map { "\($0.key):\($0.value.text)" }.joined(separator: ","))}"
        }
    }

    /// The digits of the number at `path`, or `nil` when they are not certain: an exponent leaves
    /// some out, and a key given twice does not say which value is meant.
    func digits(at path: [any CodingKey]) -> String? {
        guard let key = path.first else {
            guard case .number(let literal) = self else { return nil }
            return Self.isPlain(literal) ? literal : nil
        }
        switch self {
        case .array(let items):
            guard let index = key.intValue, items.indices.contains(index) else { return nil }
            return items[index].digits(at: Array(path.dropFirst()))
        case .object(let members):
            let named = members.filter { Self.string($0.key) == key.stringValue }
            guard named.count == 1 else { return nil }
            return named[0].value.digits(at: Array(path.dropFirst()))
        case .number, .other:
            return nil
        }
    }

    /// The same JSON with numbers and strings in the types `schema` gives them, so that equal
    /// values from two chunks are equal, and a number is weighed as a number, when they merge.
    ///
    /// A string that is no number for its field stays, for the decoder to refuse. A number whose
    /// digits a string field cannot know, as in ``digits(at:)``, throws: after the merge there is
    /// nothing to tell by. `isRepeated` is whether a key on the way to this value was given twice.
    func typed(
        by schema: ExtractionSchema, locale: Locale?, path: [any CodingKey] = [], isRepeated: Bool = false
    ) throws -> WrittenJSON {
        switch (self, schema.type) {
        case (.object(let members), .object):
            let names = members.map { Self.string($0.key) }
            return .object(
                try zip(members, names).map { member, name in
                    guard let name, let schema = schema.properties?[name] else { return member }
                    let value = try member.value.typed(
                        by: schema, locale: locale, path: path + [AnyCodingKey(name)],
                        isRepeated: isRepeated || names.filter { $0 == name }.count > 1)
                    return Member(key: member.key, value: value)
                })
        case (.array(let items), .array):
            guard let schema = schema.items else { return self }
            return .array(
                try items.enumerated().map { index, item in
                    try item.typed(
                        by: schema, locale: locale, path: path + [AnyCodingKey(index: index)],
                        isRepeated: isRepeated)
                })
        case (.number(let literal), .string) where schema.format == nil && schema.enumValues == nil:
            guard Self.isPlain(literal), !isRepeated else {
                throw DecodingError.typeMismatch(
                    String.self,
                    .init(codingPath: path, debugDescription: "found the number \(literal) instead.")
                )
            }
            return .other("\"\(literal)\"")
        case (.other(let raw), .integer), (.other(let raw), .number):
            let parse = schema.type == .integer ? LenientDecoding.parseInteger : LenientDecoding.parseDecimal
            guard let value = Self.string(raw).flatMap({ parse($0, locale) }), Self.survivesMerge(value) else {
                return self
            }
            return .number(value.description)
        case (.number(let literal), .boolean):
            return Int(literal).map { .other($0 != 0 ? "true" : "false") } ?? self
        case (.other(let raw), .boolean):
            return Self.string(raw).flatMap(LenientDecoding.parseBool).map { .other($0 ? "true" : "false") } ?? self
        default:
            return self
        }
    }

    /// Whether `literal` is a number JSON allows, with all its digits: an exponent leaves some out.
    private static func isPlain(_ literal: String) -> Bool {
        literal.wholeMatch(of: #/-?(0|[1-9][0-9]*)(\.[0-9]+)?/#) != nil
    }

    /// Whether ``ChunkJSONMerger`` reads `value` back as it is. It reads a fraction as a `Double`,
    /// which turns 99999999999999.99 into 99999999999999.98. A string keeps every digit.
    private static func survivesMerge(_ value: Decimal) -> Bool {
        let text = value.description
        return Int64(text) != nil || UInt64(text) != nil
            || Double(text).flatMap { Decimal(string: "\($0)", locale: Locale(identifier: "en_US_POSIX")) } == value
    }

    /// What a JSON string says, or `nil` when `raw` is not one.
    private static func string(_ raw: String) -> String? {
        guard raw.hasPrefix("\"") else { return nil }
        guard raw.contains("\\") else { return String(raw.dropFirst().dropLast()) }
        return try? JSONDecoder().decode(String.self, from: Data(raw.utf8))
    }

    // MARK: - Parser

    private struct Parser {
        /// Deeper than any schema. A model stuck on `[` would otherwise run out of stack.
        static let maximumDepth = 128

        let bytes: [UInt8]
        var index = 0
        var depth = 0

        mutating func document() -> WrittenJSON? {
            guard let value = value() else { return nil }
            skipWhitespace()
            return index == bytes.count ? value : nil
        }

        private mutating func value() -> WrittenJSON? {
            guard depth <= Self.maximumDepth else { return nil }
            depth += 1
            defer { depth -= 1 }
            skipWhitespace()
            guard index < bytes.count else { return nil }
            switch bytes[index] {
            case UInt8(ascii: "{"): return object()
            case UInt8(ascii: "["): return array()
            case UInt8(ascii: "\""): return string().map { .other($0) }
            case UInt8(ascii: "-"), UInt8(ascii: "0")...UInt8(ascii: "9"): return .number(token())
            default:
                let word = token()
                return ["true", "false", "null"].contains(word) ? .other(word) : nil
            }
        }

        private mutating func object() -> WrittenJSON? {
            index += 1
            var members: [Member] = []
            repeat {
                // Foundation allows a comma after the last member, and after the last item below.
                if skip("}") { return .object(members) }
                guard let key = string(), skip(":"), let value = value() else { return nil }
                members.append(Member(key: key, value: value))
            } while skip(",")
            return skip("}") ? .object(members) : nil
        }

        private mutating func array() -> WrittenJSON? {
            index += 1
            var items: [WrittenJSON] = []
            repeat {
                if skip("]") { return .array(items) }
                guard let value = value() else { return nil }
                items.append(value)
            } while skip(",")
            return skip("]") ? .array(items) : nil
        }

        private mutating func string() -> String? {
            guard index < bytes.count, bytes[index] == UInt8(ascii: "\"") else { return nil }
            let start = index
            index += 1
            while index < bytes.count {
                switch bytes[index] {
                case UInt8(ascii: "\\"):
                    index += 2
                case UInt8(ascii: "\""):
                    index += 1
                    return String(decoding: bytes[start..<index], as: UTF8.self)
                default:
                    index += 1
                }
            }
            return nil
        }

        /// A number or a word, which ends where punctuation or whitespace begins.
        private mutating func token() -> String {
            let start = index
            while index < bytes.count, !Self.isWhitespace(bytes[index]),
                ![UInt8(ascii: ","), UInt8(ascii: "]"), UInt8(ascii: "}")].contains(bytes[index])
            {
                index += 1
            }
            return String(decoding: bytes[start..<index], as: UTF8.self)
        }

        private mutating func skip(_ punctuation: Unicode.Scalar) -> Bool {
            skipWhitespace()
            guard index < bytes.count, bytes[index] == UInt8(ascii: punctuation) else { return false }
            index += 1
            return true
        }

        private mutating func skipWhitespace() {
            while index < bytes.count, Self.isWhitespace(bytes[index]) { index += 1 }
        }

        private static func isWhitespace(_ byte: UInt8) -> Bool {
            byte == UInt8(ascii: " ") || byte == UInt8(ascii: "\n") || byte == UInt8(ascii: "\r")
                || byte == UInt8(ascii: "\t")
        }
    }
}
