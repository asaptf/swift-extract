import CoreGraphics
import Foundation
import Testing

@testable import Extract

@Extractable
private struct EvidenceText {
    let value: String
}

@Extractable
private struct EvidenceAmount {
    let value: Decimal
}

@Suite("Grounding, tables and MRZ: regressions")
struct EvidenceRegressionTests {
    private static let passportHeader = "P<USADOE<<JANE<ALEXANDRA<<<<<<<<<<<<<<<<<<<<"
    private static let pivot = Date(timeIntervalSince1970: 1_767_225_600)

    private func block(_ text: String, page: Int = 0, y: CGFloat = 0.1) -> ExtractedDocument.Block {
        .init(text: text, pageIndex: page, boundingBox: CGRect(x: 0.1, y: y, width: 0.2, height: 0.02))
    }

    private func signal(_ json: String, _ blocks: [ExtractedDocument.Block]) async throws -> FieldSignal {
        let result = try await Extract.extract(
            from: ExtractedDocument(blocks: blocks, sourceDescription: "x"), as: EvidenceText.self,
            using: .mock(MockLanguageModel(responses: [json])), options: .init())
        return try #require(result.signals.fields.first)
    }

    private func grounding(_ value: Decimal, in text: String) -> Grounding? {
        FieldGrounding.compute(value: EvidenceAmount(value: value), sourceText: text, attempts: 1, chunksUsed: 1)
            .fields.first?.grounding
    }

    @Test("the page headings this library writes are not evidence")
    func headingsAreNotEvidence() async throws {
        let heading = try await signal(#"{"value":"Page 1"}"#, [block("ACME")])
        #expect(heading.grounding == .absent)
    }

    @Test("a value that runs over a page break is found")
    func crossPageValue() async throws {
        let field = try await signal(
            #"{"value":"Alpha Beta"}"#, [block("Alpha", page: 0, y: 0.9), block("Beta", page: 1)])
        #expect(field.grounding == .normalized)
        #expect(field.provenance?.pageIndex == 0)
    }

    @Test("digits of two numbers are not evidence for a third")
    func separateNumbers() {
        #expect(grounding(12345, in: "Quantity 12 units, reference 345") == .reformatted)
        #expect(grounding(12345, in: "12, 345") == .reformatted)
        #expect(grounding(1250, in: "Total 1,250.00 EUR") == .normalized)
        #expect(grounding(1250, in: "Total 1 250,00 EUR") == .normalized)
    }

    @Test("a rounded number is not evidence")
    func rounding() {
        #expect(grounding(Decimal(string: "12.54")!, in: "Total 12.5") == .reformatted)
        #expect(grounding(Decimal(string: "12.5")!, in: "Total 12.50") == .verbatim)
        #expect(grounding(Decimal(string: "12.5")!, in: "Total 12.54") == .reformatted)
        #expect(grounding(Decimal(string: "12.5")!, in: "Total 12,50 EUR") == .normalized)
        #expect(grounding(1250, in: "Total 12,50 EUR") == .reformatted)
        #expect(grounding(345, in: "Order 12345") == .reformatted)
        #expect(grounding(345, in: "Order 12345, item 345") == .verbatim)
    }

    @Test("a dynamic date that was reformatted is not reported absent")
    func dynamicDate() async throws {
        let schema = ExtractionSchema.object(properties: ["date": .string(format: "date")], required: ["date"])
        let result = try await Extract.detailed(
            from: .text("March 5, 2020"), schema: schema,
            using: .mock(MockLanguageModel(responses: [#"{"date":"March 5, 2020"}"#])))
        #expect(result.value["date"] == .string("2020-03-05"))
        #expect(result.signals.absentFieldPaths.isEmpty)
    }

    @Test("a minus set apart from its amount stays on it")
    func separatedMinus() throws {
        func cell(_ text: String, _ x: CGFloat, _ y: CGFloat) -> TableSourceBlock {
            .init(text: text, pageIndex: 0, boundingBox: CGRect(x: x, y: y, width: 0.03, height: 0.02))
        }
        let table = try #require(
            TableDetector.detect(in: [
                cell("1", 0.10, 0.10), cell("-", 0.50, 0.10), cell("12.50", 0.54, 0.10),
                cell("2", 0.10, 0.16), cell("-", 0.50, 0.16), cell("13.50", 0.54, 0.16),
            ]).first)
        #expect(table.text(row: 0, column: 1) == "-12.50")
        #expect(table.text(row: 1, column: 1) == "-13.50")
        // The page prints the minus apart, and the table still goes with the chunk that has it.
        let chunk = ExtractedDocument(text: "1 - 12.50\n2 - 13.50")
        #expect(Extract.assignTablesToChunks([table], chunks: [chunk]) == [[table]])
    }

    @Test("an amount that is not a number equals nothing")
    func notANumber() {
        #expect(!Extract.isApproximatelyEqual(.nan, to: 100))
        #expect(!Extract.isApproximatelyEqual(100, to: .nan))
        #expect(!Extract.isApproximatelyEqual(1, to: 1, tolerance: .nan))
        #expect(Extract.isApproximatelyEqual(100, to: Decimal(string: "100.01")!))
    }

    // MARK: MRZ

    @Test("an unknown part of an MRZ date is not filled in")
    func unknownBirthYear() {
        let date = MRZDateParser.parse("<<0315", kind: .birth, referenceDate: Self.pivot)
        #expect(date.raw == "<<0315")
        #expect(date.date == nil)
    }

    @Test("a passport without a personal number may leave its check digit out")
    func unusedPersonalNumber() throws {
        let result = try MRZParser.parse(lines: [
            Self.passportHeader, "X123456785USA9003152F3012316<<<<<<<<<<<<<<<6",
        ])
        #expect(result.checks.composite)
        #expect(result.checks.optionalData == true)
        #expect(result.checks.allPassed)
    }

    @Test("an MRZ date is compared by the day the extracted timestamp names")
    func timestampDay() throws {
        let result = try MRZParser.parse(
            lines: [Self.passportHeader, "X123456785USA9003152F3012316<<<<<<<<<<<<<<06"], referenceDate: Self.pivot)
        #expect(result.crossCheck(against: [.expiryDate: "2030-12-31T00:00:00+02:00"]).allAgree)
        #expect(!result.crossCheck(against: [.expiryDate: "2031-01-01T00:30:00+01:00"]).allAgree)
    }

    @Test("an impossible MRZ date does not agree with nothing")
    func impossibleDate() throws {
        let result = try MRZParser.parse(
            lines: [Self.passportHeader, "X123456785USA9002317F3012316<<<<<<<<<<<<<<02"], referenceDate: Self.pivot)
        #expect(result.dateOfBirth.date == nil)
        #expect(!result.crossCheck(against: [.dateOfBirth: ""]).allAgree)
    }
}
