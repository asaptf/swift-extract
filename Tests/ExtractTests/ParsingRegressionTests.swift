import Foundation
import Testing

@testable import Extract

@Extractable
private struct ParsedAmount {
    let total: Int
}

@Extractable
private struct ObservedItem {
    var total: Int { didSet {} }
    let `default`: Bool
}

@Extractable
private struct DatedItem {
    let day: Date
}

@Suite("Dates, amounts and truncated JSON: regressions")
struct ParsingRegressionTests {
    private func date(_ string: String, _ locale: String? = nil) -> String? {
        LenientDecoding.parseDate(string, locale: locale.map(Locale.init(identifier:)))
            .map { ISO8601DateFormatter().string(from: $0) }
    }

    private func decimal(_ string: String, _ locale: String? = nil) -> Decimal? {
        LenientDecoding.parseDecimal(string, locale: locale.map(Locale.init(identifier:)))
    }

    @Test("a two-digit year is this century or the last, never the year 24")
    func twoDigitYears() {
        #expect(date("03/05/24") == "2024-03-05T00:00:00Z")
        #expect(date("05/03/24", "en_GB") == "2024-03-05T00:00:00Z")
        #expect(date("15.03.24", "de_DE") == "2024-03-15T00:00:00Z")
        #expect(date("03/05/85") == "1985-03-05T00:00:00Z")
        #expect(date("5 Mar 24", "de_DE") == "2024-03-05T00:00:00Z")
        #expect(date("03/05/24 10:00") == nil)
        // In Thailand 67 is as likely to be 2567, which is 2024.
        #expect(date("05/03/67", "th_TH") == nil)
    }

    @Test("a Gregorian year is read as one in a locale with another calendar")
    func otherCalendars() {
        for locale in ["th_TH", "ar_SA", "fa_IR", "ja_JP@calendar=japanese"] {
            #expect(date("2024/03/05", locale) == "2024-03-05T00:00:00Z", "\(locale)")
        }
        #expect(date("05/03/2024", "th_TH") == "2024-03-05T00:00:00Z")
        // A year that only makes sense in the locale's own calendar is still read in it.
        #expect(date("05/03/2567", "th_TH") == "2024-03-05T00:00:00Z")
    }

    @Test("a typed field refuses the date its locale makes ambiguous")
    func typedDateUsesLocale() throws {
        let thai = Locale(identifier: "th_TH")
        #expect(throws: (any Error).self) {
            try DatedItem.decodeExtracted(from: #"{"day":"05/03/67"}"#, locale: thai)
        }
        let item = try DatedItem.decodeExtracted(from: #"{"day":"05/03/2567"}"#, locale: thai)
        #expect(ISO8601DateFormatter().string(from: item.day) == "2024-03-05T00:00:00Z")
    }

    @Test("a dynamic date is the day the timestamp names")
    func dynamicDateKeepsItsDay() throws {
        let text = "2024-03-05T00:30:00+02:00"
        #expect(
            try SchemaCoercer.coerce(text, schema: .string(format: "date"), locale: nil, path: "")
                == .string("2024-03-05"))
        #expect(
            try SchemaCoercer.coerce(text, schema: .string(format: "date-time"), locale: nil, path: "")
                == .string("2024-03-04T22:30:00Z"))
    }

    @Test("an English month name is read whatever the locale")
    func englishMonths() {
        #expect(date("March 5, 2024", "de_DE") == "2024-03-05T00:00:00Z")
        #expect(date("5. März 2024", "de_DE") == "2024-03-05T00:00:00Z")
    }

    @Test("a timestamp near midnight keeps its own offset's day")
    func offsets() {
        #expect(date("2024-03-05T23:30:00-05:00") == "2024-03-06T04:30:00Z")
        #expect(date("2024-03-05T00:30:00+02:00") == "2024-03-04T22:30:00Z")
        #expect(date("2024-03-05T00:30:00.250+0530") != nil)
        #expect(date("2024-04-31T00:30:00+02:00") == nil)
        #expect(date("2024-03-05T10:00") == "2024-03-05T10:00:00Z")
        #expect(date("2024-03-05 10:00") == "2024-03-05T10:00:00Z")
    }

    @Test("the full stop of an abbreviation is not a decimal point")
    func abbreviations() {
        #expect(decimal("Rs. 500") == 500)
        #expect(decimal("Rs. 1,250.00") == 1250)
        #expect(decimal("Fr. 100") == 100)
        #expect(decimal("kr. 1.250,50", "da_DK") == Decimal(string: "1250.5"))
        #expect(decimal("S/. 100") == 100)
        #expect(decimal("Rs.500") == 500)
        #expect(decimal("Rs.1,250.00") == 1250)
        #expect(decimal("Rs.50") == nil)
        #expect(decimal("USD.50") == Decimal(string: "0.5"))
        #expect(decimal("EUR,50", "de_DE") == Decimal(string: "0.5"))
        #expect(decimal("$.50") == Decimal(string: "0.5"))
        #expect(decimal(".50") == Decimal(string: "0.5"))
    }

    @Test("a dash in place of the cents is not a minus")
    func dashForCents() {
        #expect(decimal("CHF 100.-") == 100)
        #expect(decimal("5,-") == 5)
        #expect(decimal("EUR 1.250,-") == 1250)
        #expect(decimal("1,250.-") == 1250)
        #expect(decimal("CHF 1'250.-") == 1250)
        #expect(decimal("12.50.-") == nil)
        #expect(decimal("100.-", "de_DE") == 100)
        #expect(decimal("12,50-") == Decimal(string: "-12.5"))
        #expect(decimal("12-") == -12)
    }

    @Test("digits with something else between them are not one number")
    func separateNumbers() {
        for text in [
            "120 m2", "2 x 4.50", "3 of 12", "12/2024", "12 USD 34", "1\u{0662}3", "10:30", "3 12.50", "2024 100",
        ] {
            #expect(decimal(text) == nil, "\(text)")
        }
        #expect(decimal("1 250,00") == 1250)
        #expect(decimal("1\u{00A0}250,00") == 1250)
        #expect(decimal("1'250.00") == 1250)
        #expect(decimal("-1 250 000,50 EUR") == Decimal(string: "-1250000.5"))
        #expect(decimal("1\u{200B}2.50") == Decimal(string: "12.5"))
        #expect(decimal("1’250.00") == 1250)
    }

    @Test("a currency code may touch the amount")
    func touchingCurrency() {
        #expect(decimal("12.50EUR") == Decimal(string: "12.5"))
        #expect(decimal("EUR12.50") == Decimal(string: "12.5"))
        #expect(decimal("1.5e3") == 1500)
    }

    @Test("half a pair of parentheses is not a positive amount")
    func parentheses() {
        for text in ["12 (net) 345", "(12.50", "12.50)", "(12.50)+", "(12.50)-"] {
            #expect(decimal(text) == nil, "\(text)")
        }
        #expect(decimal("(12.50)") == Decimal(string: "-12.5"))
        #expect(decimal("(12.50) EUR") == Decimal(string: "-12.5"))
        #expect(decimal("12.50 (net)") == Decimal(string: "12.5"))
    }

    @Test("an observed property and one named by a keyword are part of the schema")
    func observedAndKeywordProperties() throws {
        #expect(ObservedItem.extractionSchema.propertyOrder == ["total", "default"])
        let item = try ObservedItem.decodeExtracted(from: #"{"total":3,"default":true}"#)
        #expect(item.total == 3)
        #expect(item.default)
    }

    @Test("a truncated object is not answered with one of its parts")
    func truncatedJSON() throws {
        #expect(throws: (any Error).self) {
            try ParsedAmount.decodeExtracted(from: #"{"total":100,"item":{"total":2}"#)
        }
        // Foundation reads past a trailing comma; what matters is that nobody answers 2.
        #expect((try? ParsedAmount.decodeExtracted(from: #"{"total":100,"item":{"total":2},}"#))?.total != 2)
        #expect(throws: (any Error).self) {
            try ParsedAmount.decodeExtracted(from: #"{"total":100,"item":{"total":2} oops}"#)
        }
        #expect(try ParsedAmount.decodeExtracted(from: #"Use {braces: here is {"total":3} done"#).total == 3)
        #expect(try ParsedAmount.decodeExtracted(from: #"{"bad"} {"total":4}"#).total == 4)
    }
}
