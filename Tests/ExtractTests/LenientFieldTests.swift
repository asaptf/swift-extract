import Foundation
import Testing

@testable import Extract

@Extractable
private struct LooseInvoice {
    let number: String
    let note: String?
    let quantity: Int
    let count: Int?
}

@Extractable
private struct TextField {
    let value: String
}

@Extractable
private struct WholeField {
    let value: Int
}

@Extractable
private struct SmallField {
    let value: UInt8
}

@Extractable
private struct RealField {
    let value: Double
}

@Extractable
private struct SingleField {
    let value: Float
}

@Extractable
private struct AmountField {
    let value: Decimal
}

@Extractable
private struct NumberedText {
    let number: String
    let amount: Double
}

@Extractable
private struct Lists {
    let texts: [String]?
    let wholes: [Int]?
    let reals: [Double]?
    let amounts: [Decimal]?
    let flags: [Bool]?
    let grid: [[Int]]?
    let longs: [Int64]?
}

@Extractable
private struct Folder {
    let items: [TextField]
}

@Extractable
private struct Row {
    let name: String
    let count: Int
}

@Extractable
private struct Basket {
    let rows: [Row]
}

@Suite("A field takes the value written as another JSON type")
struct LenientFieldTests {
    /// The `value` of `T` and of its partial, which must agree; `nil` when both refuse.
    private func read<T: Extractable, V: Equatable>(
        _ json: String,
        _ full: KeyPath<T, V>,
        _ partial: KeyPath<T.Partial, V?>,
        _ locale: String? = nil
    ) -> V? {
        let text = "{\"value\":\(json)}"
        let locale = locale.map(Locale.init(identifier:))
        let whole = (try? T.decodeExtracted(from: text, locale: locale))?[keyPath: full]
        let preview = (try? T.decodePartial(from: text, locale: locale))?[keyPath: partial]
        #expect(whole == preview, "\(json)")
        return whole
    }

    private func text(_ json: String) -> String? {
        read(json, \TextField.value, \TextField.Partial.value)
    }

    private func whole(_ json: String, _ locale: String? = nil) -> Int? {
        read(json, \WholeField.value, \WholeField.Partial.value, locale)
    }

    private func real(_ json: String, _ locale: String? = nil) -> Double? {
        read(json, \RealField.value, \RealField.Partial.value, locale)
    }

    @Test("the answer that used to cost a repair is read")
    func invoice() throws {
        let json = #"{"number":12345,"note":678,"quantity":"2","count":"3"}"#
        let invoice = try LooseInvoice.decodeExtracted(from: json)
        #expect(invoice.number == "12345")
        #expect(invoice.note == "678")
        #expect(invoice.quantity == 2)
        #expect(invoice.count == 3)

        let empty = try LooseInvoice.decodeExtracted(from: #"{"number":"A-1","note":null,"quantity":2}"#)
        #expect(empty.note == nil)
        #expect(empty.count == nil)
    }

    @Test("a number becomes the text it was written as")
    func numberAsText() {
        for number in [
            "12345", "0", "-5", "12345678901234567", "9007199254740993", "18446744073709551616",
            "1234567890123456789012345678901234567890123", "2024.10", "1.0", "12.50", "0.1",
        ] {
            #expect(text(number) == number)
        }
        #expect(text(#"" A-1 ""#) == "A-1")
    }

    @Test("a number whose digits are not certain is not made into text")
    func uncertainText() {
        // The digits behind an exponent are gone, and `true` is no text on any page.
        // Foundation lets the malformed ones through to a string field.
        for json in ["1.2345e16", "1e5", "true", "null", "{}", "[1]", "1.2.3", "1-2", "-", "007", "1."] {
            #expect(text(json) == nil, "\(json)")
        }
    }

    @Test("the digits are those of the field, not of an equal number elsewhere")
    func spellingBelongsToTheField() throws {
        let invoice = try NumberedText.decodeExtracted(from: #"{"number":1.0,"amount":1}"#)
        #expect(invoice.number == "1.0")
        let escaped = try TextField.decodeExtracted(from: #"{"a\"":"b \" 7.0","v\u0061lue":7}"#)
        #expect(escaped.value == "7")
        // A key given twice does not say which of its numbers is meant.
        #expect(throws: DecodingError.self) {
            try TextField.decodeExtracted(from: #"{"value":1.0,"value":1}"#)
        }
    }

    @Test("a model stuck on brackets does not run the parser out of stack")
    func deepNesting() throws {
        let deep = "[1.0" + String(repeating: ",[2.0", count: 99) + String(repeating: "]", count: 100)
        let list = try #require(WrittenJSON(deep))
        #expect(list.text == deep)
        let path = Array(repeating: AnyCodingKey(index: 1), count: 99) + [AnyCodingKey(index: 0)]
        #expect(list.digits(at: path) == "2.0")
        for brackets in [500, 1_000_000] {
            #expect(WrittenJSON(String(repeating: "[", count: brackets)) == nil)
        }
        #expect(throws: DecodingError.self) {
            let answer = "{\"value\":" + String(repeating: "[", count: 500) + String(repeating: "]", count: 500) + "}"
            return try TextField.decodeExtracted(from: answer)
        }
    }

    @Test("a decoder that does not know the text does not make up the digits")
    func plainDecoder() throws {
        let decoder = JSONDecoder()
        #expect(throws: DecodingError.self) {
            try decoder.decode(TextField.self, from: Data(#"{"value":1.0}"#.utf8))
        }
        #expect(try decoder.decode(WholeField.self, from: Data(#"{"value":"2"}"#.utf8)).value == 2)
    }

    @Test("text becomes an integer only when it is a whole one that fits")
    func textAsInteger() {
        #expect(whole(#""2""#) == 2)
        #expect(whole(#"" -7 ""#) == -7)
        #expect(whole(#""2.00""#) == 2)
        #expect(whole(#""1,234""#) == 1234)
        #expect(whole(#""9223372036854775807""#) == .max)
        #expect(whole(#""1.234""#, "de_DE") == 1234)
        #expect(whole(#""1.234""#, "en_US") == nil)
        #expect(whole(#""1,234""#, "de_DE") == nil)
        for json in [
            #""2.5""#, #""""#, #""two""#, #""2 x 4""#, #""9223372036854775808""#, "2.5", "true", "null",
            // Decimal drops the digit that makes this a fraction.
            #""1.0000000000000000000000000000000000000001""#,
        ] {
            #expect(whole(json) == nil, "\(json)")
        }

        #expect(read(#""255""#, \SmallField.value, \SmallField.Partial.value) == 255)
        #expect(read(#""256""#, \SmallField.value, \SmallField.Partial.value) == nil)
        #expect(read(#""-1""#, \SmallField.value, \SmallField.Partial.value) == nil)
    }

    @Test("text becomes a floating-point number in the document's locale")
    func textAsReal() {
        #expect(real(#""2""#) == 2)
        #expect(real(#""1.1""#) == 1.1)
        #expect(real(#""0.07""#) == 0.07)
        #expect(real(#""1.234,56 €""#, "de_DE") == 1234.56)
        #expect(real(#""1.234""#, "de_DE") == 1234)
        #expect(real(#""1.234""#, "en_US") == 1.234)
        for json in [#""n/a""#, #""nan""#, #""inf""#, #""12/2024""#, "true"] {
            #expect(real(json) == nil, "\(json)")
        }

        #expect(read(#""0.1""#, \SingleField.value, \SingleField.Partial.value) == 0.1)
        #expect(read(#""1.0000000596046448""#, \SingleField.value, \SingleField.Partial.value) == 1.0000001)
        for json in [#""1e60""#, #""1e-60""#] {
            #expect(read(json, \SingleField.value, \SingleField.Partial.value) == nil, "\(json)")
        }
        #expect(real(#""0.00""#) == 0)
        // Foundation wraps the exponent round to 1.23e+129.
        #expect(real(#""1.23e-127""#) == nil)
        #expect(real(#""1.5e-3""#) == 0.0015)
    }

    @Test("the elements of a primitive array are read the same way")
    func arrays() throws {
        let json = """
            {"texts":[12345678901234567,"b",2024.10],"wholes":["1",2],"reals":["1,5",2],
             "amounts":["1.234,56",3],"flags":["yes",0,true],"grid":[["1"],[2,"3"]],"longs":["4"]}
            """
        let german = Locale(identifier: "de_DE")
        let lists = try Lists.decodeExtracted(from: json, locale: german)
        #expect(lists.texts == ["12345678901234567", "b", "2024.10"])
        #expect(lists.wholes == [1, 2])
        #expect(lists.reals == [1.5, 2])
        #expect(lists.amounts?.map(\.description) == ["1234.56", "3"])
        #expect(lists.flags == [true, false, true])
        #expect(lists.grid == [[1], [2, 3]])
        #expect(lists.longs == [4])

        let partial = try Lists.decodePartial(from: json, locale: german)
        #expect(partial.texts == lists.texts)
        #expect(partial.wholes == lists.wholes)
        #expect(partial.reals == lists.reals)
        #expect(partial.amounts == lists.amounts)
        #expect(partial.flags == lists.flags)
        #expect(partial.grid == lists.grid)
        #expect(partial.longs == lists.longs)

        for refused in [#"{"wholes":["1","2.5"]}"#, #"{"wholes":[1,null]}"#, #"{"texts":[1e5]}"#] {
            #expect(throws: DecodingError.self) { try Lists.decodeExtracted(from: refused) }
            #expect(throws: DecodingError.self) { try Lists.decodePartial(from: refused) }
        }
        let absent = try Lists.decodeExtracted(from: #"{"wholes":null}"#)
        #expect(absent.wholes == nil)
    }

    @Test("a refusal names the field and what it holds")
    func errors() throws {
        func describe(_ json: String) -> String {
            do {
                _ = try Lists.decodeExtracted(from: json)
                return ""
            } catch {
                return ValidationErrorFormatter.describe(error)
            }
        }
        let text = describe(#"{"wholes":[1,"2.5"]}"#)
        #expect(text.contains("wholes.Index 1"))
        #expect(text.contains("'2.5'"))
        // A number of the wrong kind is reported as that, not as a missing string.
        #expect(!describe(#"{"wholes":[2.5]}"#).contains("String"))

        #expect {
            try WholeField.decodeExtracted(from: "{}")
        } throws: { error in
            guard case DecodingError.keyNotFound(let key, _) = error else { return false }
            return key.stringValue == "value"
        }
    }

    /// The merge of two chunks answered with `partials`, without repairs.
    private func merge<T: Extractable>(_ partials: [String], of text: String) async throws -> T {
        let result: ExtractionResult<T> = try await Extract.detailed(
            from: .text(text),
            using: .mock(MockLanguageModel(responses: partials)),
            options: ExtractionOptions(maxRetries: 0, chunkingStrategy: .fixed(characterBudget: 40))
        )
        #expect(result.chunksUsed == 2)
        return result.value
    }

    private let filler = String(repeating: "document ", count: 8)

    @Test("a number keeps its digits through the merge of a long document")
    func mergedDigits() async throws {
        let folder: Folder = try await merge(
            [#"{"items":[{"value":2024.10}]}"#, #"{"items":[{"value":7.0}]}"#],
            of: "Invoice number 2024.10 of this year\n\nInvoice number 7.0 of another year")
        #expect(folder.items.map(\.value) == ["2024.10", "7.0"])

        // Both are the same Double. The digits must not be those of the other field.
        let text: NumberedText = try await merge(
            [#"{"number":9007199254740993.0}"#, #"{"amount":9007199254740992}"#], of: filler)
        #expect(text.number == "9007199254740993.0")
    }

    @Test("a chunk's number without certain digits is refused, not merged")
    func mergedExponent() async {
        await #expect(throws: ExtractionError.self) {
            let _: Folder = try await merge([#"{"items":[{"value":1e5}]}"#, "{}"], of: filler)
        }
    }

    @Test("the merge keeps a quoted amount to the cent")
    func mergedAmount() async throws {
        for amount in ["99999999999999.99", "12345678901234567.89", "99.90"] {
            let merged: AmountField = try await merge(["{\"value\":\"\(amount)\"}", "{}"], of: filler)
            #expect(merged.value == Decimal(string: amount), "\(amount)")
        }
    }

    @Test("a chunk that gives a key twice does not say which digits are meant")
    func mergedDuplicateKey() async throws {
        await #expect(throws: ExtractionError.self) {
            let _: TextField = try await merge([#"{"value":1.0,"value":1}"#, "{}"], of: filler)
        }
        await #expect(throws: ExtractionError.self) {
            let _: Folder = try await merge([#"{"items":[{"value":1}],"items":[{"value":2}]}"#, "{}"], of: filler)
        }
    }

    @Test("a chunk may end a list with a comma, as Foundation allows")
    func mergedTrailingComma() async throws {
        let basket: Basket = try await merge(
            [#"{"rows":[{"name":"document","count":2,},],}"#, "{}"], of: filler)
        #expect(basket.rows.map(\.count) == [2])
        #expect(try TextField.decodeExtracted(from: #"{"value":7.0,}"#).value == "7.0")
    }

    @Test("a flag two chunks repeat is one flag, however they write it")
    func mergedFlags() async throws {
        let lists: Lists = try await merge([#"{"flags":[true]}"#, #"{"flags":[1,1.0,1e0,"yes"]}"#], of: filler)
        #expect(lists.flags == [true])
    }

    @Test("a quoted number is weighed as a number when chunks disagree")
    func mergedGrounding() async throws {
        // `2` is on the page, but as a quantity: a bare digit is no evidence for a total.
        let total: RealField = try await merge(
            [#"{"value":"2"}"#, #"{"value":119.5}"#], of: "Quantity 2 of Tea and Coffee\n\nAmount due in all 119.50")
        #expect(total.value == 119.5)
    }

    @Test("a row two chunks repeat is one row, however they write its numbers")
    func mergedRows() async throws {
        let basket: Basket = try await merge(
            [#"{"rows":[{"name":"document","count":"2"}]}"#, #"{"rows":[{"name":"document","count":2}]}"#],
            of: filler)
        #expect(basket.rows.map(\.count) == [2])
    }
}
