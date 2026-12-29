import CoreGraphics
import CoreText
import Foundation
import ImageIO
import PDFKit
import Testing
import UniformTypeIdentifiers

@testable import Extract

@Suite("Ingest: regressions")
struct IngestRegressionTests {
    static let rows = [
        "Invoice INV-2026-0042 from Acme Supplies", "Widget blue qty 3 price 12.50",
        "Gadget large qty 1 price 99.00", "Total due amount 136.50 EUR",
    ]

    /// A one-page PDF with a text layer. `rotation` is the page's `/Rotate`; the text is drawn so
    /// that it reads upright once the page is turned by it, as a landscape page is stored.
    static func pdf(rotation: Int, lines: [String] = rows, font: String = "Helvetica") throws -> PDFDocument {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let consumer = try #require(CGDataConsumer(data: data))
        let context = try #require(CGContext(consumer: consumer, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        switch rotation {
        case 90:
            context.translateBy(x: 612, y: 0)
            context.rotate(by: .pi / 2)
        case 180:
            context.translateBy(x: 612, y: 792)
            context.rotate(by: .pi)
        case 270:
            context.translateBy(x: 0, y: 792)
            context.rotate(by: -.pi / 2)
        default: break
        }
        let height: CGFloat = rotation % 180 == 0 ? 792 : 612
        let ctFont = CTFontCreateWithName(font as CFString, 14, nil)
        for (index, line) in lines.enumerated() {
            let text = NSAttributedString(
                string: line, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): ctFont])
            context.textPosition = CGPoint(x: 50, y: height - 60 - CGFloat(index) * 24)
            CTLineDraw(CTLineCreateWithAttributedString(text), context)
        }
        context.endPDFPage()
        context.closePDF()
        let document = try #require(PDFDocument(data: data as Data))
        document.page(at: 0)?.rotation = rotation
        return document
    }

    private func block(_ text: String, _ y: CGFloat, x: CGFloat = 0.1, page: Int = 0) -> ExtractedDocument.Block {
        .init(text: text, pageIndex: page, boundingBox: CGRect(x: x, y: y, width: 0.3, height: 0.02))
    }

    private func line(_ text: String, y: CGFloat = 0.2) -> RecognizedLine {
        .init(text: text, boundingBox: CGRect(x: 0.1, y: y, width: 0.5, height: 0.03), confidence: 1)
    }

    private func fixture(_ name: String) -> URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("fixtures/\(name)")
    }

    // MARK: Text layer

    @Test("a turned page's text layer reads in the order it is seen", arguments: [0, 90, 180, 270])
    func rotatedTextLayer(rotation: Int) throws {
        let document = try PDFAdapter.ingest(document: Self.pdf(rotation: rotation), sourceDescription: "x")
        #expect(document.pageSources[0] == .textLayer)
        #expect(document.fullText == "--- Page 1 ---\n" + Self.rows.joined(separator: "\n"))
        let first = try #require(document.blocks.first?.boundingBox)
        let width: CGFloat = rotation % 180 == 0 ? 612 : 792
        #expect(abs(first.minX - 50 / width) < 0.01)
        #expect(first.minY < 0.12 && first.width > first.height)
    }

    @Test("words after a character of several code units keep their own boxes")
    func utf16Offsets() throws {
        let document = try Self.pdf(
            rotation: 0, lines: ["बीजक संख्या INV-42", "कंपनी लिमिटेड दिल्ली", "कुल राशि 136.50", "धन्यवाद END"],
            font: "Kohinoor Devanagari")
        let string = try #require(document.page(at: 0)?.string)
        try #require(string.count != string.utf16.count)
        let read = try PDFAdapter.ingest(
            document: document, sourceDescription: "x", options: .init(textLayerPolicy: .always),
            engines: IngestContext())
        let expected = string.split(whereSeparator: \.isNewline)
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }.joined(separator: "\n")
        #expect(read.fullText == "--- Page 1 ---\n" + expected)
    }

    // MARK: Photos

    @Test("a photo is read the way up its file says it is", arguments: [1, 3, 6, 8])
    func exifOrientation(orientation: Int) async throws {
        let page = try #require(Self.pdf(rotation: 0).page(at: 0))
        // The stored picture is the upright one turned the other way, as a phone stores it.
        let turn = [1: 0, 3: 180, 6: 270, 8: 90][orientation] ?? 0
        let stored = try #require(PDFKitRenderer.render(page: page, dpi: 72, extraRotation: turn))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("exif-\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: url) }
        let destination = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(
            destination, stored, [kCGImagePropertyOrientation: orientation] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))

        let ocr = SizeOCR()
        _ = try await Extract.inspect(.fileURL(url), ingest: IngestContext(ocr: ocr))
        guard case .image(let picture) = try ExtractionSource.image(url: url) else {
            Issue.record("not a picture")
            return
        }
        let upright = try #require(PDFKitRenderer.render(page: page, dpi: 72))
        #expect(ocr.images.count == 1)
        for image in ocr.images + [picture] {
            #expect(image.width == upright.width && image.height == upright.height)
            // The text is at the top of the page: the top third is where the ink is.
            #expect(Self.ink(image, top: true) > 10 * max(Self.ink(image, top: false), 1))
        }
    }

    private final class SizeOCR: OCRRecognizing, @unchecked Sendable {
        var images: [CGImage] = []
        func recognize(image: CGImage) throws -> [RecognizedLine] {
            images.append(image)
            return [.init(text: "x", boundingBox: CGRect(x: 0, y: 0, width: 1, height: 1), confidence: 1)]
        }
    }

    private static func ink(_ image: CGImage, top: Bool) -> Int {
        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 255, count: width * height)
        pixels.withUnsafeMutableBytes { buffer in
            let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        let half = width * height / 2
        return (top ? pixels[..<half] : pixels[half...]).filter { $0 < 128 }.count
    }

    // MARK: Chunks

    @Test("a chunk reads its page line by line, in reading order")
    func chunkReadingOrder() throws {
        let document = try PDFAdapter.ingest(document: Self.pdf(rotation: 0), sourceDescription: "x")
        let chunks = document.chunks(budget: 80)
        #expect(chunks.count > 1)
        let text = chunks.map(\.fullText).joined(separator: "\n")
        for row in Self.rows { #expect(text.contains(row), "\(row)") }

        let filled = ExtractedDocument(
            blocks: [
                block("TOP", 0.1), block("BOTTOM", 0.8), block("MIDDLE", 0.4),
                block(String(repeating: "Z", count: 40), 0.1, page: 1),
            ], sourceDescription: "scan")
        #expect(filled.chunks(budget: 42)[0].fullText.contains("TOP\nMIDDLE\nBOTTOM"))
    }

    @Test("a document that fits one chunk after all keeps its boxes")
    func singleChunkKeepsProvenance() async throws {
        let document = ExtractedDocument(blocks: [block("Acme", 0.1)], sourceDescription: "x")
        let result = try await Extract.extract(
            from: document, as: JSONValueProbe.self,
            using: .mock(MockLanguageModel(responses: [#"{"value":"Acme"}"#])),
            options: .init(chunkingStrategy: .fixed(characterBudget: 4)))
        #expect(result.chunksUsed == 1)
        #expect(result.signals.fields.first?.provenance?.pageIndex == 0)
    }

    // MARK: OCR passes and orientation

    @Test("a second pass adds a line the first missed even when its text is printed elsewhere")
    func repeatedAmounts() {
        let result = OCRReconciler.reconcile([
            [block("10.00", 0.2)], [block("10.00", 0.2), block("10.00", 0.7)],
        ])
        #expect(result.count == 2)
        #expect(result.last?.agreement == OCRAgreement(matchingPasses: 1, observingPasses: 2))
    }

    @Test("a line only later passes read keeps what each of them read")
    func laterPassesKeepEvidence() throws {
        let result = OCRReconciler.reconcile([
            [block("HEADER", 0.1)], [block("1250", 0.6)], [block("1250", 0.6)], [block("1258", 0.6)],
        ])
        let amount = try #require(result.first { $0.text == "1250" })
        #expect(amount.agreement == OCRAgreement(matchingPasses: 2, observingPasses: 4))
        #expect(amount.alternatives == ["1258"])
    }

    @Test("blank pages do not vote on which way up the others are")
    func blankPagesDoNotVote() {
        let blank = OrientationDetector.choose(scores: [0: 0, 90: 0, 180: 0, 270: 0])
        let unsure = OrientationDetector.choose(scores: [0: 100, 180: 99])
        let sure = OrientationDetector.choose(scores: [0: 10, 180: 100])
        let result = OrientationDetector.resolve([0: unsure, 1: sure, 2: blank, 3: blank])
        #expect(result[0]?.rotation == 180)
        #expect(result[2]?.rotation == 0)
    }

    @Test("how sure a page is of its direction is measured on the axis it is left on")
    func marginOnChosenAxis() {
        let page = OrientationDetector.choose(scores: [0: 100, 90: 110, 180: 10, 270: 109])
        #expect(page.rotation == 0)
        #expect(!page.isAmbiguous)
    }

    @Test("a page read from its text layer after all is not reported as turned")
    func noPhantomRotation() async throws {
        let ocr = ScriptedOCR(queue: [[], [line("INVOICE TOTAL")], [], [], []])
        let inspection = try await Extract.inspect(
            .pdf(fixture("invoice.pdf")), options: .init(textLayerPolicy: .never), ingest: .init(ocr: ocr))
        #expect(inspection.pageSources[0] == .textLayer)
        #expect(inspection.pageRotations[0] == nil)
    }

    // MARK: Cancellation

    @Test("a cancelled inspection does not read the document")
    func cancelledBeforeStart() async {
        let job = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await Extract.inspect(.text("Invoice"))
        }
        await #expect(throws: CancellationError.self) { _ = try await job.value }
    }

    @Test("cancelling stops reading at the next frame")
    func cancelledBetweenFrames() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("frames-\(UUID()).tiff")
        defer { try? FileManager.default.removeItem(at: url) }
        let page = try #require(Self.pdf(rotation: 0).page(at: 0))
        let frame = try #require(PDFKitRenderer.render(page: page, dpi: 72))
        let destination = try #require(
            CGImageDestinationCreateWithURL(url as CFURL, UTType.tiff.identifier as CFString, 5, nil))
        for _ in 0..<5 { CGImageDestinationAddImage(destination, frame, nil) }
        #expect(CGImageDestinationFinalize(destination))

        let ocr = CancellingOCR()
        let job = Task { try await Extract.inspect(.fileURL(url), ingest: IngestContext(ocr: ocr)) }
        ocr.onFirstRead = { job.cancel() }
        ocr.ready.signal()
        await #expect(throws: CancellationError.self) { _ = try await job.value }
        #expect(ocr.reads == 1)
    }

    private final class CancellingOCR: OCRRecognizing, @unchecked Sendable {
        let ready = DispatchSemaphore(value: 0)
        var onFirstRead: () -> Void = {}
        var reads = 0
        func recognize(image: CGImage) throws -> [RecognizedLine] {
            if reads == 0 { ready.wait() }
            reads += 1
            onFirstRead()
            return [.init(text: "x", boundingBox: CGRect(x: 0, y: 0, width: 1, height: 1), confidence: 1)]
        }
    }
}

@Extractable
struct JSONValueProbe {
    let value: String
}
