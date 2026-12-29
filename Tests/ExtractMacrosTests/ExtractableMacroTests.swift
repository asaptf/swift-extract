import ExtractMacros
import SwiftSyntaxMacros
import SwiftSyntaxMacrosTestSupport
import XCTest

final class ExtractableMacroTests: XCTestCase {
    let macros: [String: Macro.Type] = [
        "Extractable": ExtractableMacro.self,
        "Guide": GuideMacro.self,
    ]

    func testBasicStringAndInt() {
        assertMacroExpansion(
            """
            @Extractable
            struct Person {
                let name: String
                let age: Int
            }
            """,
            expandedSource: """
                struct Person {
                    let name: String
                    let age: Int

                    public enum CodingKeys: String, CodingKey {
                        case name
                        case age
                    }

                    public nonisolated static var extractionSchema: ExtractionSchema {
                        .object(
                            title: "Person",
                            properties: [
                                "name": .string(),
                                "age": .integer()
                            ],
                            required: ["name", "age"],
                            propertyOrder: ["name", "age"]
                        )
                    }

                    public struct Partial: Decodable, Sendable {
                        public let name: String?
                        public let age: Int?

                        public init(from decoder: Decoder) throws {
                            let container = try decoder.container(keyedBy: CodingKeys.self)
                            self.name = try container.decodeLenientStringIfPresent(forKey: .name)
                            self.age = try container.decodeLenientIfPresent(Int.self, forKey: .age)
                        }
                    }
                }

                extension Person: Extractable, Codable, Sendable {
                    public init(from decoder: Decoder) throws {
                        let container = try decoder.container(keyedBy: CodingKeys.self)
                        self.name = try container.decodeLenientString(forKey: .name)
                        self.age = try container.decodeLenient(Int.self, forKey: .age)
                    }
                    public func encode(to encoder: Encoder) throws {
                        var container = encoder.container(keyedBy: CodingKeys.self)
                        try container.encode(self.name, forKey: .name)
                        try container.encode(self.age, forKey: .age)
                    }
                }
                """,
            macros: macros
        )
    }

    func testObservedAndKeywordNamedProperties() {
        assertMacroExpansion(
            """
            @Extractable
            struct Item {
                var total: Int { didSet { log() } }
                var doubled: Int { total * 2 }
                let `default`: Bool
            }
            """,
            expandedSource: """
                struct Item {
                    var total: Int { didSet { log() } }
                    var doubled: Int { total * 2 }
                    let `default`: Bool

                    public enum CodingKeys: String, CodingKey {
                        case total
                        case `default`
                    }

                    public nonisolated static var extractionSchema: ExtractionSchema {
                        .object(
                            title: "Item",
                            properties: [
                                "total": .integer(),
                                "default": .boolean()
                            ],
                            required: ["total", "default"],
                            propertyOrder: ["total", "default"]
                        )
                    }

                    public struct Partial: Decodable, Sendable {
                        public let total: Int?
                        public let `default`: Bool?

                        public init(from decoder: Decoder) throws {
                            let container = try decoder.container(keyedBy: CodingKeys.self)
                            self.total = try container.decodeLenientIfPresent(Int.self, forKey: .total)
                            self.`default` = try container.decodeLenientBoolIfPresent(forKey: .`default`)
                        }
                    }
                }

                extension Item: Extractable, Codable, Sendable {
                    public init(from decoder: Decoder) throws {
                        let container = try decoder.container(keyedBy: CodingKeys.self)
                        self.total = try container.decodeLenient(Int.self, forKey: .total)
                        self.`default` = try container.decodeLenientBool(forKey: .`default`)
                    }
                    public func encode(to encoder: Encoder) throws {
                        var container = encoder.container(keyedBy: CodingKeys.self)
                        try container.encode(self.total, forKey: .total)
                        try container.encode(self.`default`, forKey: .`default`)
                    }
                }
                """,
            macros: macros
        )
    }

    func testGuideOptionalDateDecimalURL() {
        assertMacroExpansion(
            """
            @Extractable
            struct Payment {
                @Guide("ISO currency") let currency: String
                let amount: Decimal
                let due: Date
                let link: URL?
            }
            """,
            expandedSource: """
                struct Payment {
                    let currency: String
                    let amount: Decimal
                    let due: Date
                    let link: URL?

                    public enum CodingKeys: String, CodingKey {
                        case currency
                        case amount
                        case due
                        case link
                    }

                    public nonisolated static var extractionSchema: ExtractionSchema {
                        .object(
                            title: "Payment",
                            properties: [
                                "currency": .string(description: "ISO currency"),
                                "amount": .number(),
                                "due": .string(format: "date-time"),
                                "link": .string(format: "uri").optional()
                            ],
                            required: ["currency", "amount", "due"],
                            propertyOrder: ["currency", "amount", "due", "link"]
                        )
                    }

                    public struct Partial: Decodable, Sendable {
                        public let currency: String?
                        public let amount: Decimal?
                        public let due: Date?
                        public let link: URL?

                        public init(from decoder: Decoder) throws {
                            let container = try decoder.container(keyedBy: CodingKeys.self)
                            let extractionLocale = decoder.userInfo[.swiftExtractLocale] as? Locale
                            self.currency = try container.decodeLenientStringIfPresent(forKey: .currency)
                            self.amount = try container.decodeLenientDecimalIfPresent(forKey: .amount, locale: extractionLocale)
                            self.due = try container.decodeLenientDateIfPresent(forKey: .due)
                            self.link = try container.decodeLenientURLIfPresent(forKey: .link)
                        }
                    }
                }

                extension Payment: Extractable, Codable, Sendable {
                    public init(from decoder: Decoder) throws {
                        let container = try decoder.container(keyedBy: CodingKeys.self)
                        let extractionLocale = decoder.userInfo[.swiftExtractLocale] as? Locale
                        self.currency = try container.decodeLenientString(forKey: .currency)
                        self.amount = try container.decodeLenientDecimal(forKey: .amount, locale: extractionLocale)
                        self.due = try container.decodeLenientDate(forKey: .due)
                        self.link = try container.decodeLenientURLIfPresent(forKey: .link)
                    }
                    public func encode(to encoder: Encoder) throws {
                        var container = encoder.container(keyedBy: CodingKeys.self)
                        try container.encode(self.currency, forKey: .currency)
                        try container.encode(self.amount, forKey: .amount)
                        try container.encode(self.due, forKey: .due)
                        try container.encodeIfPresent(self.link, forKey: .link)
                    }
                }
                """,
            macros: macros
        )
    }

    func testArrayAndBool() {
        assertMacroExpansion(
            """
            @Extractable
            struct Flags {
                let enabled: Bool
                let tags: [String]
            }
            """,
            expandedSource: """
                struct Flags {
                    let enabled: Bool
                    let tags: [String]

                    public enum CodingKeys: String, CodingKey {
                        case enabled
                        case tags
                    }

                    public nonisolated static var extractionSchema: ExtractionSchema {
                        .object(
                            title: "Flags",
                            properties: [
                                "enabled": .boolean(),
                                "tags": .array(items: .string())
                            ],
                            required: ["enabled", "tags"],
                            propertyOrder: ["enabled", "tags"]
                        )
                    }

                    public struct Partial: Decodable, Sendable {
                        public let enabled: Bool?
                        public let tags: [String]?

                        public init(from decoder: Decoder) throws {
                            let container = try decoder.container(keyedBy: CodingKeys.self)
                            self.enabled = try container.decodeLenientBoolIfPresent(forKey: .enabled)
                            self.tags = try container.decodeLenientIfPresent([String].self, forKey: .tags)
                        }
                    }
                }

                extension Flags: Extractable, Codable, Sendable {
                    public init(from decoder: Decoder) throws {
                        let container = try decoder.container(keyedBy: CodingKeys.self)
                        self.enabled = try container.decodeLenientBool(forKey: .enabled)
                        self.tags = try container.decodeLenient([String].self, forKey: .tags)
                    }
                    public func encode(to encoder: Encoder) throws {
                        var container = encoder.container(keyedBy: CodingKeys.self)
                        try container.encode(self.enabled, forKey: .enabled)
                        try container.encode(self.tags, forKey: .tags)
                    }
                }
                """,
            macros: macros
        )
    }

    func testPrimitiveArraysDecodeLeniently() {
        assertMacroExpansion(
            """
            @Extractable
            struct Row {
                let prices: [Decimal]
                let counts: Array<Int>?
                let grid: [[Double]]
                let ratio: Float?
            }
            """,
            expandedSource: """
                struct Row {
                    let prices: [Decimal]
                    let counts: Array<Int>?
                    let grid: [[Double]]
                    let ratio: Float?

                    public enum CodingKeys: String, CodingKey {
                        case prices
                        case counts
                        case grid
                        case ratio
                    }

                    public nonisolated static var extractionSchema: ExtractionSchema {
                        .object(
                            title: "Row",
                            properties: [
                                "prices": .array(items: .number()),
                                "counts": .array(items: .integer()).optional(),
                                "grid": .array(items: .array(items: .number())),
                                "ratio": .number().optional()
                            ],
                            required: ["prices", "grid"],
                            propertyOrder: ["prices", "counts", "grid", "ratio"]
                        )
                    }

                    public struct Partial: Decodable, Sendable {
                        public let prices: [Decimal]?
                        public let counts: [Int]?
                        public let grid: [[Double]]?
                        public let ratio: Float?

                        public init(from decoder: Decoder) throws {
                            let container = try decoder.container(keyedBy: CodingKeys.self)
                            self.prices = try container.decodeLenientIfPresent([Decimal].self, forKey: .prices)
                            self.counts = try container.decodeLenientIfPresent([Int].self, forKey: .counts)
                            self.grid = try container.decodeLenientIfPresent([[Double]].self, forKey: .grid)
                            self.ratio = try container.decodeLenientIfPresent(Float.self, forKey: .ratio)
                        }
                    }
                }

                extension Row: Extractable, Codable, Sendable {
                    public init(from decoder: Decoder) throws {
                        let container = try decoder.container(keyedBy: CodingKeys.self)
                        self.prices = try container.decodeLenient([Decimal].self, forKey: .prices)
                        self.counts = try container.decodeLenientIfPresent(Array<Int>.self, forKey: .counts)
                        self.grid = try container.decodeLenient([[Double]].self, forKey: .grid)
                        self.ratio = try container.decodeLenientIfPresent(Float.self, forKey: .ratio)
                    }
                    public func encode(to encoder: Encoder) throws {
                        var container = encoder.container(keyedBy: CodingKeys.self)
                        try container.encode(self.prices, forKey: .prices)
                        try container.encodeIfPresent(self.counts, forKey: .counts)
                        try container.encode(self.grid, forKey: .grid)
                        try container.encodeIfPresent(self.ratio, forKey: .ratio)
                    }
                }
                """,
            macros: macros
        )
    }

    func testNestedTypeSchemaReference() {
        assertMacroExpansion(
            """
            @Extractable
            struct Parent {
                let child: Child
            }
            """,
            expandedSource: """
                struct Parent {
                    let child: Child

                    public enum CodingKeys: String, CodingKey {
                        case child
                    }

                    public nonisolated static var extractionSchema: ExtractionSchema {
                        .object(
                            title: "Parent",
                            properties: [
                                "child": Child.extractionSchema
                            ],
                            required: ["child"],
                            propertyOrder: ["child"]
                        )
                    }

                    public struct Partial: Decodable, Sendable {
                        public let child: Child.Partial?

                        public init(from decoder: Decoder) throws {
                            let container = try decoder.container(keyedBy: CodingKeys.self)
                            self.child = try container.decodeIfPresent(Child.Partial.self, forKey: .child)
                        }
                    }
                }

                extension Parent: Extractable, Codable, Sendable {
                    public init(from decoder: Decoder) throws {
                        let container = try decoder.container(keyedBy: CodingKeys.self)
                        self.child = try container.decode(Child.self, forKey: .child)
                    }
                    public func encode(to encoder: Encoder) throws {
                        var container = encoder.container(keyedBy: CodingKeys.self)
                        try container.encode(self.child, forKey: .child)
                    }
                }
                """,
            macros: macros
        )
    }

    func testNestedArrayPartial() {
        assertMacroExpansion(
            """
            @Extractable
            struct Invoice {
                let vendor: String
                let lineItems: [LineItem]
            }
            """,
            expandedSource: """
                struct Invoice {
                    let vendor: String
                    let lineItems: [LineItem]

                    public enum CodingKeys: String, CodingKey {
                        case vendor
                        case lineItems
                    }

                    public nonisolated static var extractionSchema: ExtractionSchema {
                        .object(
                            title: "Invoice",
                            properties: [
                                "vendor": .string(),
                                "lineItems": .array(items: LineItem.extractionSchema)
                            ],
                            required: ["vendor", "lineItems"],
                            propertyOrder: ["vendor", "lineItems"]
                        )
                    }

                    public struct Partial: Decodable, Sendable {
                        public let vendor: String?
                        public let lineItems: [LineItem.Partial]?

                        public init(from decoder: Decoder) throws {
                            let container = try decoder.container(keyedBy: CodingKeys.self)
                            self.vendor = try container.decodeLenientStringIfPresent(forKey: .vendor)
                            self.lineItems = try container.decodeIfPresent([LineItem.Partial].self, forKey: .lineItems)
                        }
                    }
                }

                extension Invoice: Extractable, Codable, Sendable {
                    public init(from decoder: Decoder) throws {
                        let container = try decoder.container(keyedBy: CodingKeys.self)
                        self.vendor = try container.decodeLenientString(forKey: .vendor)
                        self.lineItems = try container.decode([LineItem].self, forKey: .lineItems)
                    }
                    public func encode(to encoder: Encoder) throws {
                        var container = encoder.container(keyedBy: CodingKeys.self)
                        try container.encode(self.vendor, forKey: .vendor)
                        try container.encode(self.lineItems, forKey: .lineItems)
                    }
                }
                """,
            macros: macros
        )
    }

    func testUnsupportedDictionaryDiagnoses() {
        assertMacroExpansion(
            """
            @Extractable
            struct Bad {
                let map: [String: Int]
            }
            """,
            expandedSource: """
                struct Bad {
                    let map: [String: Int]

                    public enum CodingKeys: String, CodingKey {
                    }

                    public nonisolated static var extractionSchema: ExtractionSchema {
                        .object(
                            title: "Bad",
                            properties: [:],
                            required: [String](),
                            propertyOrder: [String]()
                        )
                    }

                    public struct Partial: Decodable, Sendable {
                        public init(from decoder: Decoder) throws {
                            let _ = try decoder.container(keyedBy: CodingKeys.self)
                        }
                    }
                }

                extension Bad: Extractable, Codable, Sendable {
                    public init(from decoder: Decoder) throws {
                        let _ = try decoder.container(keyedBy: CodingKeys.self)
                    }
                    public func encode(to encoder: Encoder) throws {
                        var container = encoder.container(keyedBy: CodingKeys.self)
                        _ = container
                    }
                }
                """,
            diagnostics: [
                DiagnosticSpec(
                    message:
                        "@Extractable does not support property `map` of type `[String: Int]`. Supported: String, Bool, integer/float types, Decimal, Date, URL, Optional, Array, nested @Extractable types, and String-backed enums providing extractionSchema.",
                    line: 3,
                    column: 14
                )
            ],
            macros: macros
        )
    }

    func testUnsupportedUUIDDiagnoses() {
        assertMacroExpansion(
            """
            @Extractable
            struct WithUUID {
                let id: UUID
                let name: String
            }
            """,
            expandedSource: """
                struct WithUUID {
                    let id: UUID
                    let name: String

                    public enum CodingKeys: String, CodingKey {
                        case name
                    }

                    public nonisolated static var extractionSchema: ExtractionSchema {
                        .object(
                            title: "WithUUID",
                            properties: [
                                "name": .string()
                            ],
                            required: ["name"],
                            propertyOrder: ["name"]
                        )
                    }

                    public struct Partial: Decodable, Sendable {
                        public let name: String?

                        public init(from decoder: Decoder) throws {
                            let container = try decoder.container(keyedBy: CodingKeys.self)
                            self.name = try container.decodeLenientStringIfPresent(forKey: .name)
                        }
                    }
                }

                extension WithUUID: Extractable, Codable, Sendable {
                    public init(from decoder: Decoder) throws {
                        let container = try decoder.container(keyedBy: CodingKeys.self)
                        self.name = try container.decodeLenientString(forKey: .name)
                    }
                    public func encode(to encoder: Encoder) throws {
                        var container = encoder.container(keyedBy: CodingKeys.self)
                        try container.encode(self.name, forKey: .name)
                    }
                }
                """,
            diagnostics: [
                DiagnosticSpec(
                    message:
                        "@Extractable does not support property `id` of type `UUID`. Supported: String, Bool, integer/float types, Decimal, Date, URL, Optional, Array, nested @Extractable types, and String-backed enums providing extractionSchema.",
                    line: 3,
                    column: 13
                )
            ],
            macros: macros
        )
    }

    func testInitializedLetDiagnoses() {
        assertMacroExpansion(
            """
            @Extractable
            struct Defaults {
                let name: String = "unknown"
            }
            """,
            expandedSource: """
                struct Defaults {
                    let name: String = "unknown"

                    public enum CodingKeys: String, CodingKey {
                    }

                    public nonisolated static var extractionSchema: ExtractionSchema {
                        .object(
                            title: "Defaults",
                            properties: [:],
                            required: [String](),
                            propertyOrder: [String]()
                        )
                    }

                    public struct Partial: Decodable, Sendable {
                        public init(from decoder: Decoder) throws {
                            let _ = try decoder.container(keyedBy: CodingKeys.self)
                        }
                    }
                }

                extension Defaults: Extractable, Codable, Sendable {
                    public init(from decoder: Decoder) throws {
                        let _ = try decoder.container(keyedBy: CodingKeys.self)
                    }
                    public func encode(to encoder: Encoder) throws {
                        var container = encoder.container(keyedBy: CodingKeys.self)
                        _ = container
                    }
                }
                """,
            diagnostics: [
                DiagnosticSpec(
                    message:
                        "Property `name` is a let constant with a default value and cannot be decoded. Remove the default value or change it to var.",
                    line: 3,
                    column: 9
                )
            ],
            macros: macros
        )
    }

    func testEnumDiagnoses() {
        assertMacroExpansion(
            """
            @Extractable
            enum Status {
                case ready
            }
            """,
            expandedSource: """
                enum Status {
                    case ready
                }
                """,
            diagnostics: [
                DiagnosticSpec(
                    message: "@Extractable can only be applied to a struct.",
                    line: 1,
                    column: 1
                )
            ],
            macros: macros
        )
    }

    func testGuideInterpolationDiagnoses() {
        assertMacroExpansion(
            """
            struct Guided {
                @Guide("value \\(1)") let name: String
            }
            """,
            expandedSource: """
                struct Guided {
                    let name: String
                }
                """,
            diagnostics: [
                DiagnosticSpec(
                    message: "@Guide requires a static string literal without interpolation.",
                    line: 2,
                    column: 5
                )
            ],
            macros: macros
        )
    }
}
