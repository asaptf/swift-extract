import Foundation
import Testing

@testable import Extract

@Suite("Chunk merge: regressions")
struct ChunkMergeRegressionTests {
    @Test("numbers survive the merge digit for digit")
    func numbersAreExact() {
        for number in [
            "9007199254740993", "12345678901234567", "9223372036854775807", "-9223372036854775808",
            "18446744073709551615", "123456789012345.67", "99.99", "0.1", "100", "-12.5",
        ] {
            let merged = ChunkJSONMerger.merge(partialJSONObjects: ["{\"v\":\(number)}", "{}"])
            #expect(merged.json == "{\"v\":\(number)}")
        }
    }

    @Test("one number too large for a Decimal does not lose the rest of the document")
    func hugeExponent() {
        let merged = ChunkJSONMerger.merge(partialJSONObjects: [#"{"v":1e200,"vendor":"Acme"}"#, "{}"])
        #expect(merged.json.contains("Acme"))
    }

    @Test("a nested value keeps the grounding it came with")
    func nestedGrounding() {
        let better = ChunkJSONMerger.merge(
            partialJSONObjects: [#"{"seller":{"name":"ACME"}}"#, #"{"seller":{"name":"BETA"}}"#],
            fullDocumentText: "ACME beta")
        #expect(better.json == #"{"seller":{"name":"ACME"}}"#)
        #expect(better.conflicts.isEmpty)

        let equal = ChunkJSONMerger.merge(
            partialJSONObjects: [#"{"seller":{"name":"Acme"}}"#, #"{"seller":{"name":"Beta"}}"#],
            fullDocumentText: "Acme Beta")
        #expect(equal.json == #"{"seller":{"name":"Acme"}}"#)
        #expect(equal.conflicts == [MergeConflict(path: "seller.name", values: [#""Acme""#, #""Beta""#])])
    }

    @Test("a conflict settled by a better grounded value is no longer a conflict")
    func settledConflict() {
        let merged = ChunkJSONMerger.merge(
            partialJSONObjects: [#"{"total":111.11}"#, #"{"total":222.22}"#, #"{"total":333.33}"#],
            fullDocumentText: "Total 333.33")
        #expect(merged.json == #"{"total":333.33}"#)
        #expect(merged.conflicts.isEmpty)
    }

    @Test("a clash of shapes stays reported when a better grounded scalar wins")
    func shapeClashSurvives() throws {
        let merged = ChunkJSONMerger.merge(
            partialJSONObjects: [#"{"total":111}"#, #"{"total":{"value":222}}"#, #"{"total":333}"#],
            fullDocumentText: "Total 333")
        #expect(merged.json == #"{"total":333}"#)
        #expect(try #require(merged.conflicts.first).values == ["111", #"{"value":222}"#, "333"])
    }

    @Test("a rounded number is not evidence for the number it was rounded from")
    func roundingIsNotEvidence() {
        let merged = ChunkJSONMerger.merge(
            partialJSONObjects: [#"{"value":12.54}"#, #"{"value":12.5}"#], fullDocumentText: "Total 12.5")
        #expect(merged.json == #"{"value":12.5}"#)
        #expect(merged.conflicts.isEmpty)
    }
}
