import Foundation
import Testing

@testable import Extract

@Suite("Numbers keep their digits in dynamic extraction and in a merge")
struct ExactNumberTests {
    private let schema = ExtractionSchema.object(
        properties: [
            "number": .string(), "status": .string(enumValues: ["1", "2"]), "day": .string(format: "date"),
            "total": .number(), "count": .integer(), "tags": .array(items: .string()),
        ],
        required: [])

    private func read(_ json: String) throws -> JSONValue {
        try DynamicExtractionContext.$schema.withValue(schema) { try JSONValue.decodeExtracted(from: json) }
    }

    @Test("a dynamic string field takes a number with the digits it was written with")
    func dynamicText() throws {
        for number in ["12345678901234567", "2024.10", "1.0", "12.50", "1234567890123456789012345678901234567890123"] {
            let value = try read("{\"number\":\(number),\"tags\":[\(number)]}")
            #expect(value["number"] == .string(number))
            #expect(value["tags"] == .array([.string(number)]))
        }
        #expect(throws: DecodingError.self) { try read(#"{"number":1.2345e16}"#) }
        #expect(throws: DecodingError.self) { try read(#"{"number":1.0,"number":1}"#) }
    }

    @Test("a choice and a formatted string take the digits as written too")
    func dynamicEnum() throws {
        let schema = ExtractionSchema.object(
            properties: [
                "version": .string(enumValues: ["1", "1.0", "100000"]), "code": .string(format: "sku"),
            ],
            required: [])
        func read(_ json: String) throws -> JSONValue {
            try DynamicExtractionContext.$schema.withValue(schema) { try JSONValue.decodeExtracted(from: json) }
        }
        #expect(try read(#"{"version":1.0}"#)["version"] == .string("1.0"))
        #expect(try read(#"{"code":2024.10}"#)["code"] == .string("2024.10"))
        #expect(throws: DecodingError.self) { try read(#"{"version":1e5}"#) }
    }

    @Test("a string keeps an accent it opens with")
    func leadingCombiningMark() throws {
        let text = "\u{301}ABC"
        #expect(try read("{\"number\":\"\(text)\"}")["number"] == .string(text))
        let merged = ChunkJSONMerger.merge(partialJSONObjects: ["{\"\(text)\":\"\(text)\"}"])
        #expect(try JSONDecoder().decode([String: String].self, from: Data(merged.json.utf8)) == [text: text])
    }

    @Test("a dynamic integer refuses a fraction Decimal cannot hold")
    func dynamicLongFraction() {
        #expect(throws: DecodingError.self) {
            try read(#"{"count":"1.0000000000000000000000000000000000000001"}"#)
        }
    }

    @Test("items without a schema are strings with their digits too")
    func untypedItems() throws {
        let value = try DynamicExtractionContext.$schema.withValue(.init(type: .array)) {
            try JSONValue.decodeExtracted(from: "[2024.10]")
        }
        #expect(value == .array([.string("2024.10")]))
    }

    @Test("a dynamic amount is exact")
    func dynamicAmount() throws {
        for amount in ["99999999999999.99", "12345678901234567.89", "0.1", "-12.5", "9007199254740993"] {
            let expected = try #require(Decimal(string: amount))
            #expect(try read("{\"total\":\(amount)}")["total"] == .number(expected))
            #expect(try read("{\"total\":\"\(amount)\"}")["total"] == .number(expected))
        }
    }

    @Test("what a dynamic field took before, it still takes")
    func dynamicOther() throws {
        let value = try read(#"{"number":" A ","status":1,"day":1709596800,"count":"2","total":1e3,}"#)
        #expect(value["number"] == .string("A"))
        #expect(value["status"] == .string("1"))
        #expect(value["day"] == .string("2024-03-05"))
        #expect(value["count"] == .number(2))
        #expect(value["total"] == .number(1000))
        #expect(try read(#"{"number":true}"#)["number"] == .string("true"))
        #expect(throws: DecodingError.self) { try read(#"{"count":2.5}"#) }
        #expect(throws: DecodingError.self) { try read(#"{"total":1.2.3}"#) }
    }

    @Test("the merge keeps every digit of a fraction")
    func mergedFraction() {
        for number in ["99999999999999.99", "12345678901234567.89", "0.1234567890123456789", "99.99"] {
            let merged = ChunkJSONMerger.merge(partialJSONObjects: ["{\"v\":\(number)}", "{}"])
            #expect(merged.json == "{\"v\":\(number)}")
        }
    }

    @Test("a number past Decimal's range is still the Double it was")
    func mergedHugeNumber() throws {
        let merged = ChunkJSONMerger.merge(partialJSONObjects: [#"{"v":1e200}"#, "{}"])
        #expect(try JSONDecoder().decode([String: Double].self, from: Data(merged.json.utf8)) == ["v": 1e200])
    }

    @Test("two amounts that are one Double are still two amounts")
    func mergedDisagreement() throws {
        let merged = ChunkJSONMerger.merge(
            partialJSONObjects: [#"{"total":99999999999999.98}"#, #"{"total":99999999999999.99}"#],
            fullDocumentText: "Total 99999999999999.99")
        #expect(merged.json == #"{"total":99999999999999.99}"#)
        #expect(merged.conflicts.isEmpty)
    }

    @Test("a key given twice in a chunk is still read once")
    func mergedRepeatedKey() {
        #expect(ChunkJSONMerger.merge(partialJSONObjects: [#"{"v":1,"v":2}"#]).json == #"{"v":1}"#)
    }

    @Test("an exact amount on the page is found there")
    func grounding() async throws {
        let result = try await Extract.detailed(
            from: .text("Total due 99999999999999.99"), schema: schema,
            using: .mock(MockLanguageModel(responses: [#"{"total":99999999999999.99}"#])))
        let signals = try #require(result.signals.fields.first { $0.path == "total" })
        #expect(signals.grounding == .verbatim)
    }
}
