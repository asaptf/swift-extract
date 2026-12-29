import CoreGraphics
import Foundation
import PDFKit

enum PDFAdapter {
    static func ingest(url: URL, options: ExtractionOptions = .init()) throws -> ExtractedDocument {
        try ingest(url: url, options: options, engines: IngestContext())
    }

    static func ingest(
        url: URL,
        options: ExtractionOptions,
        engines: IngestContext
    ) throws -> ExtractedDocument {
        guard let document = PDFDocument(url: url) else {
            throw ExtractionError.unreadableSource(
                underlying: NSError(
                    domain: "Extract",
                    code: 2,
                    userInfo: [NSLocalizedDescriptionKey: "PDFKit could not open \(url.path)"]
                )
            )
        }
        return try ingest(
            document: document,
            sourceDescription: url.lastPathComponent,
            options: options,
            engines: engines
        )
    }

    static func ingest(document: PDFDocument, sourceDescription: String) throws -> ExtractedDocument {
        try ingest(
            document: document,
            sourceDescription: sourceDescription,
            options: .init(),
            engines: IngestContext()
        )
    }

    static func ingest(
        document: PDFDocument,
        sourceDescription: String,
        options: ExtractionOptions,
        engines: IngestContext
    ) throws -> ExtractedDocument {
        let pageCount = document.pageCount
        guard pageCount > 0 else {
            throw ExtractionError.emptyDocument
        }

        var blocks: [ExtractedDocument.Block] = []
        var usedOCRFallback = false
        // Recorded where each page is finished with, not where it is sent: a page routed to
        // OCR that comes back empty is read from its text layer after all, and a caller
        // stamping a text layer onto a scan has to be told which of those happened.
        var sources: [Int: PageTextSource] = [:]

        // Which way each scanned page fell is decided across the whole document before any of
        // it is read: a sheet whose direction its own probe cannot settle takes it from the
        // pages that were sure, because a stack goes through a scanner the same way round.
        var wantsOCR: [Int: Bool] = [:]
        for index in 0..<pageCount {
            try IngestExecutor.checkCancellation()
            guard let page = document.page(at: index) else { continue }
            wantsOCR[index] = TextLayerQuality.shouldOCR(
                text: page.string ?? "",
                policy: options.textLayerPolicy,
                threshold: options.textLayerQualityThreshold
            )
        }
        var rotations: [Int: Int] = [:]
        if options.autoOrient {
            var decisions: [Int: OrientationDecision] = [:]
            for (index, ocrThisPage) in wantsOCR where ocrThisPage {
                try IngestExecutor.checkCancellation()
                guard let page = document.page(at: index) else { continue }
                decisions[index] = OCRAdapter.orientation(
                    page: page, ocr: engines.ocr, renderer: engines.renderer,
                    languages: options.recognitionLanguages,
                    correctsLanguage: options.usesLanguageCorrection)
            }
            rotations = OrientationDetector.resolve(decisions).mapValues(\.rotation)
        }

        for index in 0..<pageCount {
            try IngestExecutor.checkCancellation()
            guard let page = document.page(at: index) else { continue }
            let raw = page.string ?? ""
            let useOCR = wantsOCR[index] ?? false

            if useOCR {
                let ocrBlocks = try ocrPasses(
                    page: page,
                    pageIndex: index,
                    options: options,
                    engines: engines,
                    rotation: rotations[index]
                )
                if !ocrBlocks.isEmpty {
                    blocks.append(contentsOf: ocrBlocks)
                    usedOCRFallback = true
                    sources[index] = .ocr
                    continue
                }
                if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    continue
                }
                // OCR produced nothing; fall back to the text layer if any.
            }

            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                continue
            }

            let wordBlocks = wordBlocksFromTextLayer(
                page: page,
                pageIndex: index,
                document: document
            )
            if !wordBlocks.isEmpty {
                blocks.append(contentsOf: wordBlocks)
            } else {
                blocks.append(
                    ExtractedDocument.Block(text: trimmed, pageIndex: index, boundingBox: nil)
                )
            }
            sources[index] = .textLayer
        }

        return ExtractedDocument(
            blocks: blocks,
            sourceDescription: sourceDescription,
            usedOCRFallback: usedOCRFallback,
            // A page read from its text layer after all was not turned, whatever its probe said.
            pageRotations: rotations.filter { $0.value % 360 != 0 && sources[$0.key] == .ocr },
            pageSources: sources
        )
    }

    /// Run every resolved OCR pass over `page` and reconcile the lines by geometry.
    private static func ocrPasses(
        page: PDFPage,
        pageIndex: Int,
        options: ExtractionOptions,
        engines: IngestContext,
        rotation: Int?
    ) throws -> [ExtractedDocument.Block] {
        let passes = options.resolvedOCRPasses()
        var passBlocks: [[ExtractedDocument.Block]] = []
        passBlocks.reserveCapacity(passes.count)
        for pass in passes {
            try IngestExecutor.checkCancellation()
            var passOptions = options
            passOptions.rasterDPI = pass.rasterDPI
            passOptions.recognitionLanguages = pass.recognitionLanguages
            passOptions.usesLanguageCorrection = pass.usesLanguageCorrection
            passOptions.sharpen = pass.sharpen
            let blocks = try OCRAdapter.ocrPDFPage(
                page,
                pageIndex: pageIndex,
                options: passOptions,
                ocr: engines.ocr,
                renderer: engines.renderer,
                rotation: rotation
            )
            passBlocks.append(blocks)
        }
        return OCRReconciler.reconcile(passBlocks)
    }

    /// Extract per-word blocks with normalised top-left bounding boxes from a PDF text layer.
    ///
    /// Uses `PDFDocument` character-index selections (more reliable than
    /// `PDFPage.characterBounds(at:)` alone on many commercial PDFs). Words are split on
    /// whitespace / newlines in `page.string`, which is aligned with `numberOfCharacters`.
    ///
    /// Boxes are converted from PDFKit’s bottom-left **points** space into the library
    /// convention documented on ``FieldProvenance`` (top-left origin, y down, normalised
    /// `0...1` per page), then turned by the page's `/Rotate`: a landscape page is stored
    /// portrait, and in the stored frame its lines run down the page.
    static func wordBlocksFromTextLayer(
        page: PDFPage,
        pageIndex: Int,
        document: PDFDocument
    ) -> [ExtractedDocument.Block] {
        let pageBounds = page.bounds(for: .mediaBox)
        guard pageBounds.width > 0, pageBounds.height > 0 else { return [] }

        let characterCount = page.numberOfCharacters
        guard characterCount > 0, let fullString = page.string, !fullString.isEmpty else {
            return []
        }

        var blocks: [ExtractedDocument.Block] = []
        var stringIndex = fullString.startIndex
        var characterIndex = 0

        while stringIndex < fullString.endIndex, characterIndex < characterCount {
            let ch = fullString[stringIndex]
            // PDFKit counts UTF-16 units, as NSString does; a Devanagari syllable is several.
            if ch.isNewline || ch.isWhitespace {
                stringIndex = fullString.index(after: stringIndex)
                characterIndex += ch.utf16.count
                continue
            }

            let wordStart = characterIndex
            var wordEndIndex = stringIndex
            while wordEndIndex < fullString.endIndex, characterIndex < characterCount {
                let c = fullString[wordEndIndex]
                if c.isNewline || c.isWhitespace { break }
                wordEndIndex = fullString.index(after: wordEndIndex)
                characterIndex += c.utf16.count
            }

            let word = String(fullString[stringIndex..<wordEndIndex])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !word.isEmpty, wordStart < characterIndex {
                let lastChar = min(characterIndex, characterCount) - 1
                if let selection = document.selection(
                    from: page,
                    atCharacterIndex: wordStart,
                    to: page,
                    atCharacterIndex: lastChar
                ) {
                    let bounds = selection.bounds(for: page)
                    if bounds.width > 0 || bounds.height > 0 {
                        let normalized = turned(
                            normalizedTopLeft(bounds, pageBounds: pageBounds), by: page.rotation)
                        blocks.append(
                            ExtractedDocument.Block(
                                text: word,
                                pageIndex: pageIndex,
                                boundingBox: normalized
                            )
                        )
                    }
                }
            }

            stringIndex = wordEndIndex
        }

        return blocks
    }

    /// PDFKit uses bottom-left origin in points; expose top-left normalised boxes
    /// (``FieldProvenance`` convention).
    private static func normalizedTopLeft(_ rect: CGRect, pageBounds: CGRect) -> CGRect {
        let x = (rect.minX - pageBounds.minX) / pageBounds.width
        let y = 1.0 - ((rect.maxY - pageBounds.minY) / pageBounds.height)
        let w = rect.width / pageBounds.width
        let h = rect.height / pageBounds.height
        return CGRect(x: x, y: y, width: max(w, 0), height: max(h, 0))
    }

    /// Where a normalised box lands when its page is turned clockwise by `rotation` degrees.
    private static func turned(_ box: CGRect, by rotation: Int) -> CGRect {
        switch PDFKitRenderer.normalizedRotation(rotation) {
        case 90:
            return CGRect(x: 1 - box.maxY, y: box.minX, width: box.height, height: box.width)
        case 180:
            return CGRect(x: 1 - box.maxX, y: 1 - box.maxY, width: box.width, height: box.height)
        case 270:
            return CGRect(x: box.minY, y: 1 - box.maxX, width: box.height, height: box.width)
        default:
            return box
        }
    }
}
