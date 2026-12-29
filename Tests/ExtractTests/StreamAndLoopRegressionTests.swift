import Foundation
import Testing

@testable import Extract

@Extractable
private struct LoopAmount {
    let total: Int
}

private let loopSchema = ExtractionSchema.object(properties: ["total": .integer()], required: ["total"])
private let page = PageImage(data: Data([0x89, 0x50]), mediaType: "image/png", pageIndex: 0)

@Suite("Streaming and the extraction loop: regressions")
struct StreamAndLoopRegressionTests {
    /// Records whether the page reached the model, and answers `{"total":1}`.
    private final class SeeingBackend: ExtractionGenerating, @unchecked Sendable {
        private let lock = NSLock()
        private var _imageCounts: [Int] = []
        var imageCounts: [Int] { lock.withLock { _imageCounts } }
        var readsImages: Bool { true }

        func generate(
            system: String, user: String, settings: GenerationSettings, schema: ExtractionSchema?
        ) async throws -> String {
            lock.withLock { _imageCounts.append(0) }
            return #"{"total":1}"#
        }

        func generate(
            system: String, user: String, images: [PageImage], settings: GenerationSettings,
            schema: ExtractionSchema?
        ) async throws -> String {
            lock.withLock { _imageCounts.append(images.count) }
            return #"{"total":1}"#
        }
    }

    @Test("a stream that pauses after a comma and a space is a snapshot, not a crash")
    func commaThenSpace() {
        #expect(CompletedTokenJSON.snapshot(from: #"{"total":1, "#) == #"{"total":1}"#)
        #expect(CompletedTokenJSON.snapshot(from: "{\"a\":{\"b\":1,\n") == "{}")
    }

    @Test("a runaway of open brackets does not overflow the stack")
    func deepNesting() throws {
        let raw = #"{"total":1,"items":"# + String(repeating: "[", count: 200_000)
        let snapshot = try #require(CompletedTokenJSON.snapshot(from: raw))
        #expect(snapshot.count < 1_000)
        #expect(try LoopAmount.decodePartial(from: snapshot).total == 1)
    }

    @Test("streaming hands the page to a model that can see")
    func streamSendsImages() async throws {
        let backend = SeeingBackend()
        var final: LoopAmount?
        for try await update in Extract.stream(
            from: .page(text: "Total 1", images: [page]), as: LoopAmount.self,
            using: ExtractionSession(generator: backend))
        {
            if case .final(let result) = update { final = result.value }
        }
        #expect(final?.total == 1)
        #expect(backend.imageCounts == [1])
    }

    @Test("streaming refuses a page the model cannot see")
    func streamRefusesBlindModel() async {
        let stream = Extract.stream(
            from: .page(text: "Total 1", images: [page]), as: LoopAmount.self,
            using: .mock(MockLanguageModel(responses: [#"{"total":1}"#])))
        do {
            for try await _ in stream {}
            Issue.record("a text-only model accepted a page")
        } catch ExtractionError.cannotReadImages {
        } catch { Issue.record("unexpected \(error)") }
    }

    @Test("a page given as a picture keeps its picture however long its text is")
    func longPageKeepsImages() async throws {
        for strategy in [ChunkingStrategy.automatic, .fixed(characterBudget: 100)] {
            let backend = SeeingBackend()
            let result = try await Extract.detailed(
                from: .page(text: String(repeating: "Total 1\n", count: 2_000), images: [page]),
                as: LoopAmount.self, using: ExtractionSession(generator: backend),
                options: .init(chunkingStrategy: strategy))
            #expect(result.chunksUsed == 1)
            #expect(backend.imageCounts == [1])
        }
    }

    @Test("a stream that answers nothing says so, as a plain extraction does")
    func emptyStream() async {
        let stream = Extract.stream(
            from: "Total 42", as: LoopAmount.self, using: .mock(MockLanguageModel(streamingPieces: [])),
            options: .init(maxRetries: 0, maximumResponseTokens: 8192))
        do {
            for try await _ in stream {}
            Issue.record("an empty stream succeeded")
        } catch ExtractionError.emptyModelResponse(let cap) {
            #expect(cap == 8192)
        } catch { Issue.record("unexpected \(error)") }
    }

    @Test("a cancelled extraction stops instead of asking the model again")
    func cancellationStopsRepairs() async {
        let session = ExtractionSession.mock(
            MockLanguageModel { _, _, index in
                if index == 0 {
                    withUnsafeCurrentTask { $0?.cancel() }
                    return "invalid"
                }
                return #"{"total":42}"#
            })
        let job = Task { try await Extract.from("Total 42", schema: loopSchema, using: session) }
        await #expect(throws: CancellationError.self) { _ = try await job.value }
    }

    @Test("cancellation inside an invariant is cancellation, not a failed check")
    func cancellationInsideInvariant() async {
        let job = Task {
            try await Extract.from(
                "Total 42", schema: loopSchema,
                invariants: { _ in
                    withUnsafeCurrentTask { $0?.cancel() }
                    try Task.checkCancellation()
                },
                using: .mock(MockLanguageModel(responses: [#"{"total":42}"#])), options: .init(maxRetries: 0))
        }
        await #expect(throws: CancellationError.self) { _ = try await job.value }
    }

    @Test("a dynamic extraction answered with null is repaired, not returned")
    func dynamicRootNull() async throws {
        let result = try await Extract.detailed(
            from: .text("Total 42"), schema: loopSchema,
            using: .mock(MockLanguageModel(responses: ["null", #"{"total":42}"#])))
        #expect(result.attempts == 2)
        #expect(result.value["total"] == .number(42))
    }

    @Test("the largest retry count does not overflow")
    func maximumRetries() async throws {
        let value: LoopAmount = try await Extract.from(
            "Total 1", using: .mock(MockLanguageModel(responses: [#"{"total":1}"#])),
            options: .init(maxRetries: .max))
        #expect(value.total == 1)
    }
}
