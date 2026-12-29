import CoreGraphics
import Foundation

// MARK: - Public signal types

/// How a single extracted leaf relates to the source document text.
///
/// These are **informational signals, not a calibrated confidence score**.
/// There is no probability attached; do not threshold them for auto-accept.
///
/// - ``verbatim``: the value appears literally in the source.
/// - ``normalized``: the value appears after case / whitespace / diacritic / punctuation
///   folding (punctuation is treated as word boundaries so comma-joined multi-line
///   fields still match).
/// - ``reformatted``: the leaf was type-converted (date, number, bool, null), so a
///   literal substring match is not meaningful, *or* a date/number encoding was not
///   found as text (still not proof of error).
/// - ``absent``: not found in the source text — the model may have inferred or
///   hallucinated the value. Prompt to look, not proof of error.
///
/// ## When ``absent`` can fire
///
/// In practice **``absent`` only ever fires for string leaves**. Numeric and date-time
/// leaves never report ``absent``: when no source match is found they return
/// ``reformatted`` instead.
///
/// - **Numbers:** deliberate and conservative. Small integers like `quantity: 2` would
///   otherwise match spuriously throughout free text, so a fabricated number is never
///   flagged as ``absent``.
/// - **Dates:** the model routinely rewrites human forms (`15 MAR 1990`) to ISO
///   (`1990-03-15`); treating unmatched dates as ``absent`` would make the signal noise.
/// - **Booleans / nulls:** not groundable against free text; always ``reformatted``.
public enum Grounding: String, Sendable, Equatable, CaseIterable {
    /// Found as an exact substring of the source text.
    case verbatim
    /// Found after normalizing case, whitespace, diacritics, and punctuation.
    case normalized
    /// Type conversion makes a literal match meaningless (dates, decimals, bools, nulls),
    /// or the canonical encoding was not located as text.
    ///
    /// Numeric and date leaves that fail to match the source also land here — never
    /// ``absent``. See the ``Grounding`` type docs for why.
    case reformatted
    /// Not found in the source text (inferred or hallucinated). Look before trusting.
    ///
    /// Only string leaves produce this case. Numbers and dates use ``reformatted`` when
    /// unmatched; see the ``Grounding`` type docs.
    case absent
}

/// Where an extracted leaf was located on the source page or image.
///
/// Present only when the value was found in positioned geometry (PDF text layer or
/// Vision OCR). ``FieldSignal/provenance`` is `nil` for ``Grounding/reformatted`` and
/// ``Grounding/absent`` leaves, for plain-text sources without boxes, and whenever a
/// textual match cannot be localised to a rectangle — never a guessed box.
///
/// ## Coordinate convention
///
/// Both PDF text-layer ingestion and Vision OCR convert into **one** space:
///
/// | Property | Convention |
/// | --- | --- |
/// | Origin | **Top-left** of the page (PDF media box) or image, the way up it is displayed |
/// | X axis | Increases to the **right** |
/// | Y axis | Increases **downward** |
/// | Units | **Normalised** to the page/image size: `x`, `y`, `width`, `height` ∈ `[0, 1]` |
/// | Page | ``pageIndex`` is **0-based**; each provenance refers to a **single** page |
///
/// PDFKit’s native character bounds use a bottom-left origin in points; the PDF adapter
/// flips and normalises them, and turns them by the page's `/Rotate`. Vision’s `boundingBox` is bottom-left normalised; the OCR
/// adapter flips Y the same way. Callers can map a box to pixels as
/// `(x * W, y * H, width * W, height * H)` with a top-left image origin.
///
/// ## Multi-block and multi-page values
///
/// A value that spans several blocks on the **same** page (multi-word PDF fragments,
/// multi-line address lines) resolves to the **axis-aligned union** of those blocks’
/// boxes on that page.
///
/// When a value spans **pages**, a single `CGRect` cannot represent the full extent.
/// Provenance then uses the **lowest ``pageIndex``** that contributes matching blocks
/// and unions **only that page’s** boxes; later pages are omitted rather than guessed.
/// Prefer table-cell geometry when the value matches a reconstructed cell — cell rects
/// are tighter than the enclosing text blocks.
public struct FieldProvenance: Sendable, Equatable {
    /// Zero-based page index (an image is page `0`; frame `n` of a multi-frame image is page `n`).
    public let pageIndex: Int
    /// Normalised top-left bounding box (see type docs).
    public let boundingBox: CGRect

    public init(pageIndex: Int, boundingBox: CGRect) {
        self.pageIndex = pageIndex
        self.boundingBox = boundingBox
    }
}

/// Grounding evidence for one leaf field of an extraction result.
///
/// One row carries both **whether** the value was found (``grounding``) and **where**
/// (``provenance``). Callers must not zip two parallel lists by index.
public struct FieldSignal: Sendable, Equatable {
    /// Dotted / indexed path, e.g. `total`, `items[0].name`.
    public let path: String
    /// How this leaf relates to the source document text.
    public let grounding: Grounding
    /// Page + box when the value was localised in positioned geometry; otherwise `nil`.
    ///
    /// Always `nil` for ``Grounding/reformatted`` and ``Grounding/absent``. Also `nil`
    /// when the source has no boxes or the match could not be tied to a rectangle.
    public let provenance: FieldProvenance?
    /// Agreement of the OCR block this leaf was located in, when the source was
    /// rasterised more than once. Nil when there was no geometry to score.
    public let agreement: OCRAgreement?

    public init(
        path: String,
        grounding: Grounding,
        provenance: FieldProvenance? = nil,
        agreement: OCRAgreement? = nil
    ) {
        self.path = path
        self.grounding = grounding
        self.provenance = provenance
        self.agreement = agreement
    }
}

/// Explainable extraction evidence (not a confidence score).
///
/// Produced on every ``Extract/detailed(from:as:using:options:)`` run. Each entry in
/// ``fields`` is an independently checkable fact about one leaf. There is **no**
/// aggregate probability; ``absent`` means "not found in the source text", which is a
/// prompt to inspect, not proof of error.
///
/// **Limitation:** ``absentFieldPaths`` (and ``Grounding/absent`` generally) only ever
/// lists **string** leaves. Fabricated numbers and unmatched dates are reported as
/// ``Grounding/reformatted``, not ``absent`` — see ``Grounding``.
public struct ExtractionSignals: Sendable, Equatable {
    /// Total model generation attempts used for this result (partials + repairs).
    /// Deterministic chunk merge does not count as an attempt.
    public let attempts: Int
    /// Number of document chunks that contributed to the result.
    public let chunksUsed: Int
    /// Per-leaf grounding facts, in schema / encode walk order.
    public let fields: [FieldSignal]
    /// Scalar disagreements between chunk partials that were **equally grounded**.
    ///
    /// Empty on single-chunk runs. When candidates differ in grounding rank (verbatim /
    /// normalized / ungrounded against the full document), the better-grounded value
    /// wins without a conflict row. Equal ranks keep the first occurrence and append a
    /// ``MergeConflict`` (path + competing compact JSON values; no confidence score).
    /// Inspect these rather than treating the winner as authoritative.
    public let mergeConflicts: [MergeConflict]

    public init(
        attempts: Int,
        chunksUsed: Int,
        fields: [FieldSignal],
        mergeConflicts: [MergeConflict] = []
    ) {
        self.attempts = attempts
        self.chunksUsed = chunksUsed
        self.fields = fields
        self.mergeConflicts = mergeConflicts
    }

    /// Paths whose values were not found in the source text.
    ///
    /// Only string leaves appear here. Numeric and date fields that fail to match are
    /// ``Grounding/reformatted``, not ``absent`` — see ``Grounding``.
    public var absentFieldPaths: [String] {
        fields.filter { $0.grounding == .absent }.map(\.path)
    }
}

// MARK: - Computation

/// Builds ``ExtractionSignals`` by encoding the value and walking it with the schema.
enum FieldGrounding {
    /// Per-`compute` call counters (thread-safe for concurrent tests).
    final class ComputeStats: @unchecked Sendable {
        private let lock = NSLock()
        private var _normalizeForSearchCalls = 0
        private var _numericSkeletonCalls = 0

        var normalizeForSearchCalls: Int {
            lock.lock()
            defer { lock.unlock() }
            return _normalizeForSearchCalls
        }

        var numericSkeletonCalls: Int {
            lock.lock()
            defer { lock.unlock() }
            return _numericSkeletonCalls
        }

        func recordNormalize() {
            lock.lock()
            _normalizeForSearchCalls += 1
            lock.unlock()
        }

        func recordSkeleton() {
            lock.lock()
            _numericSkeletonCalls += 1
            lock.unlock()
        }
    }

    /// Positioned fragment used for provenance location.
    private struct PositionedFragment {
        let text: String
        let pageIndex: Int
        let box: CGRect
        /// True when this fragment is a reconstructed table cell (preferred over blocks).
        let isTableCell: Bool
        let agreement: OCRAgreement?
    }

    /// Precomputed source views shared across every leaf of one ``compute`` call.
    ///
    /// Without this, each string leaf re-folds the full source (case / diacritic /
    /// punctuation) and each number leaf rebuilds the numeric skeleton — making
    /// mandatory signal generation O(N×M) and able to appear hung on large
    /// chunk-merged documents.
    private struct SourceIndex {
        let raw: String
        let normalized: String
        let numericSkeleton: String
        let stats: ComputeStats?
        /// Table cells first, then blocks, for location. Empty when no geometry.
        let fragments: [PositionedFragment]
        /// Blocks (non-cell) grouped by page in reading order for multi-block unions.
        let blocksByPage: [Int: [PositionedFragment]]

        init(
            sourceText: String,
            stats: ComputeStats?,
            blocks: [ExtractedDocument.Block],
            tables: [ExtractedTable]
        ) {
            raw = sourceText
            self.stats = stats
            normalized = FieldGrounding.normalizeForSearch(sourceText, stats: stats)
            numericSkeleton = FieldGrounding.numericSkeleton(sourceText, stats: stats)

            var cells: [PositionedFragment] = []
            for table in tables {
                for cell in table.cells {
                    guard let box = cell.boundingBox else { continue }
                    let text = cell.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { continue }
                    cells.append(
                        PositionedFragment(
                            text: text,
                            pageIndex: table.pageIndex,
                            box: box,
                            isTableCell: true,
                            agreement: nil
                        )
                    )
                }
            }

            var blockFragments: [PositionedFragment] = []
            for block in blocks {
                guard let box = block.boundingBox, let page = block.pageIndex else { continue }
                let text = block.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                blockFragments.append(
                    PositionedFragment(
                        text: text,
                        pageIndex: page,
                        box: box,
                        isTableCell: false,
                        agreement: block.agreement
                    )
                )
            }

            // Prefer cells when locating: they appear first in `fragments`.
            fragments = cells + blockFragments
            blocksByPage = Dictionary(grouping: blockFragments, by: \.pageIndex).mapValues {
                FieldGrounding.sortedReadingOrder($0)
            }
        }

        var hasGeometry: Bool { !fragments.isEmpty }
    }

    private struct LeafOutcome {
        let grounding: Grounding
        let provenance: FieldProvenance?
    }

    private static func signal(path: String, outcome: LeafOutcome, source: SourceIndex) -> FieldSignal {
        FieldSignal(
            path: path,
            grounding: outcome.grounding,
            provenance: outcome.provenance,
            agreement: agreement(for: outcome.provenance, source: source)
        )
    }

    /// Agreement of the OCR fragments whose boxes sit on this provenance.
    ///
    /// A leaf located on a disagreed line inherits that disagreement; a union of
    /// several fragments takes the weakest score among them. Fragments without a
    /// score (table cells, a text layer) contribute nothing.
    private static func agreement(for provenance: FieldProvenance?, source: SourceIndex) -> OCRAgreement? {
        guard let provenance else { return nil }
        let overlapping = source.fragments.compactMap { fragment -> OCRAgreement? in
            guard fragment.pageIndex == provenance.pageIndex else { return nil }
            guard fragment.box.intersects(provenance.boundingBox) else { return nil }
            return fragment.agreement
        }
        return OCRAgreement.weakest(overlapping)
    }

    /// Compute per-leaf grounding of `value` against `sourceText`.
    static func compute<T: Extractable>(
        value: T,
        sourceText: String,
        attempts: Int,
        chunksUsed: Int
    ) -> ExtractionSignals {
        compute(
            value: value,
            sourceText: sourceText,
            attempts: attempts,
            chunksUsed: chunksUsed,
            blocks: [],
            tables: [],
            stats: nil
        )
    }

    /// Compute grounding with optional positioned geometry for provenance.
    static func compute<T: Extractable>(
        value: T,
        sourceText: String,
        attempts: Int,
        chunksUsed: Int,
        blocks: [ExtractedDocument.Block],
        tables: [ExtractedTable]
    ) -> ExtractionSignals {
        compute(
            value: value,
            sourceText: sourceText,
            attempts: attempts,
            chunksUsed: chunksUsed,
            blocks: blocks,
            tables: tables,
            stats: nil
        )
    }

    /// Package-test helper: same as ``compute(value:sourceText:attempts:chunksUsed:)``
    /// but records how many times source-scale normalisations ran.
    static func compute<T: Extractable>(
        value: T,
        sourceText: String,
        attempts: Int,
        chunksUsed: Int,
        stats: ComputeStats?
    ) -> ExtractionSignals {
        compute(
            value: value,
            sourceText: sourceText,
            attempts: attempts,
            chunksUsed: chunksUsed,
            blocks: [],
            tables: [],
            stats: stats
        )
    }

    /// Full compute entry used by ``Extract`` and tests.
    static func compute<T: Extractable>(
        value: T,
        sourceText: String,
        attempts: Int,
        chunksUsed: Int,
        blocks: [ExtractedDocument.Block],
        tables: [ExtractedTable],
        stats: ComputeStats?
    ) -> ExtractionSignals {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom(encodeDate)
        encoder.outputFormatting = []

        guard let data = try? encoder.encode(value),
            let root = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        else {
            return ExtractionSignals(attempts: attempts, chunksUsed: chunksUsed, fields: [])
        }

        let source = SourceIndex(
            sourceText: sourceText,
            stats: stats,
            blocks: blocks,
            tables: tables
        )
        var fields: [FieldSignal] = []
        walk(
            json: root,
            schema: T.extractionSchema,
            path: "",
            source: source,
            fields: &fields
        )
        return ExtractionSignals(attempts: attempts, chunksUsed: chunksUsed, fields: fields)
    }

    // MARK: Tree walk

    private static func walk(
        json: Any,
        schema: ExtractionSchema,
        path: String,
        source: SourceIndex,
        fields: inout [FieldSignal]
    ) {
        switch schema.type {
        case .object:
            guard let object = json as? [String: Any] else { return }
            let properties = schema.properties ?? [:]
            let order = schema.propertyOrder ?? Array(properties.keys).sorted()
            var seen = Set<String>()
            for key in order {
                guard let childSchema = properties[key] else { continue }
                let childPath = path.isEmpty ? key : "\(path).\(key)"
                // Macro-generated `encodeIfPresent` omits nil optionals entirely.
                // Documented behaviour is that null leaves are `reformatted`; emit
                // an explicit row so callers can distinguish considered-null from
                // a missing signal.
                guard let childJSON = object[key], !(childJSON is NSNull) else {
                    fields.append(
                        FieldSignal(path: childPath, grounding: .reformatted, provenance: nil, agreement: nil))
                    seen.insert(key)
                    continue
                }
                seen.insert(key)
                walk(json: childJSON, schema: childSchema, path: childPath, source: source, fields: &fields)
            }
            for (key, childJSON) in object where !seen.contains(key) {
                guard let childSchema = properties[key] else { continue }
                let childPath = path.isEmpty ? key : "\(path).\(key)"
                if childJSON is NSNull {
                    fields.append(
                        FieldSignal(path: childPath, grounding: .reformatted, provenance: nil, agreement: nil))
                } else {
                    walk(json: childJSON, schema: childSchema, path: childPath, source: source, fields: &fields)
                }
            }

        case .array:
            guard let array = json as? [Any] else { return }
            let itemSchema = schema.items ?? .string()
            for (index, element) in array.enumerated() {
                let childPath = "\(path)[\(index)]"
                walk(json: element, schema: itemSchema, path: childPath, source: source, fields: &fields)
            }

        case .string:
            if schema.format == "date-time" || schema.format == "date" {
                let outcome = dateGrounding(json: json, source: source)
                fields.append(signal(path: path, outcome: outcome, source: source))
            } else if let string = json as? String {
                let outcome = stringGrounding(string, source: source)
                fields.append(signal(path: path, outcome: outcome, source: source))
            } else {
                // Encoded non-string for a string schema (unusual) — treat as reformatted.
                fields.append(FieldSignal(path: path, grounding: .reformatted, provenance: nil, agreement: nil))
            }

        case .number, .integer:
            let outcome = numberGrounding(json: json, source: source)
            fields.append(signal(path: path, outcome: outcome, source: source))

        case .boolean:
            // Booleans are not groundable against free text; report reformatted.
            fields.append(FieldSignal(path: path, grounding: .reformatted, provenance: nil, agreement: nil))

        case .null:
            // Explicit null is not groundable; report reformatted.
            fields.append(FieldSignal(path: path, grounding: .reformatted, provenance: nil, agreement: nil))
        }
    }

    // MARK: Leaf grounding

    private static func stringGrounding(_ value: String, source: SourceIndex) -> LeafOutcome {
        if value.isEmpty {
            // Empty string has no informative substring; treat as absent.
            return LeafOutcome(grounding: .absent, provenance: nil)
        }
        if source.raw.contains(value) {
            let provenance = locate(
                value: value,
                mode: .verbatim,
                source: source
            )
            return LeafOutcome(grounding: .verbatim, provenance: provenance)
        }
        let normalizedValue = normalizeForSearch(value, stats: source.stats)
        if !normalizedValue.isEmpty, source.normalized.contains(normalizedValue) {
            let provenance = locate(
                value: value,
                mode: .normalized,
                source: source
            )
            return LeafOutcome(grounding: .normalized, provenance: provenance)
        }
        return LeafOutcome(grounding: .absent, provenance: nil)
    }

    private static func dateGrounding(json: Any, source: SourceIndex) -> LeafOutcome {
        // Prefer string encodings produced by our custom date encoder.
        if let string = json as? String {
            if source.raw.contains(string) {
                return LeafOutcome(
                    grounding: .verbatim,
                    provenance: locate(value: string, mode: .verbatim, source: source)
                )
            }
            // Also try date-only prefix of an ISO timestamp.
            if string.count >= 10 {
                let prefix = String(string.prefix(10))
                if prefix.contains("-"), source.raw.contains(prefix) {
                    return LeafOutcome(
                        grounding: .verbatim,
                        provenance: locate(value: prefix, mode: .verbatim, source: source)
                    )
                }
            }
            let normalized = normalizeForSearch(string, stats: source.stats)
            if !normalized.isEmpty, source.normalized.contains(normalized) {
                return LeafOutcome(
                    grounding: .normalized,
                    provenance: locate(value: string, mode: .normalized, source: source)
                )
            }
        } else if let number = json as? NSNumber {
            let string = number.stringValue
            if source.raw.contains(string) {
                return LeafOutcome(
                    grounding: .verbatim,
                    provenance: locate(value: string, mode: .verbatim, source: source)
                )
            }
        }
        // Schema-declared date-time: model reformats human dates → ISO. Not absent.
        return LeafOutcome(grounding: .reformatted, provenance: nil)
    }

    private static func numberGrounding(json: Any, source: SourceIndex) -> LeafOutcome {
        let candidates = numberSearchCandidates(json)
        for candidate in candidates where !candidate.isEmpty {
            // Sign-aware: positive `12.5` must not ground as `.verbatim` against
            // source `Refund: -12.50` just because the digits sit inside the
            // signed occurrence.
            if containsNumericCandidate(source.raw, candidate: candidate) {
                return LeafOutcome(
                    grounding: .verbatim,
                    provenance: locateNumeric(candidate: candidate, mode: .number, source: source)
                )
            }
        }
        // Currency / grouping variants: compare digit+separator runs (signs kept).
        // Same sign boundary rule as raw: unsigned skeleton `12.5` must not hit
        // inside source skeleton `-12.50`.
        for candidate in candidates {
            let skeleton = numericSkeleton(candidate, stats: source.stats)
            if !skeleton.isEmpty,
                containsNumericCandidate(source.numericSkeleton, candidate: skeleton)
            {
                return LeafOutcome(
                    grounding: .normalized,
                    provenance: locateNumeric(candidate: candidate, mode: .normalized, source: source)
                )
            }
        }
        // Unmatched numbers are reformatted, never absent. Small integers would match
        // spuriously across free text if we flagged missing digits as absent, so a
        // fabricated number is intentionally never reported as absent. See Grounding docs.
        return LeafOutcome(grounding: .reformatted, provenance: nil)
    }

    // MARK: Provenance location

    private enum LocateMode {
        case verbatim
        case normalized
        /// As ``verbatim``, but the match has to be a whole number of the text.
        case number
    }

    /// Locate `value` in positioned geometry. Prefers table cells, then single blocks,
    /// then multi-block unions (same page). Cross-page matches report the first page only.
    private static func locate(
        value: String,
        mode: LocateMode,
        source: SourceIndex
    ) -> FieldProvenance? {
        guard source.hasGeometry, !value.isEmpty else { return nil }

        // 1. Table cells (exact equality preferred — tighter rect than blocks).
        if let cell = bestCellMatch(value: value, mode: mode, fragments: source.fragments) {
            return FieldProvenance(pageIndex: cell.pageIndex, boundingBox: cell.box)
        }

        // 2. Single block contains the value.
        if let block = bestSingleBlockMatch(value: value, mode: mode, source: source) {
            return FieldProvenance(pageIndex: block.pageIndex, boundingBox: block.box)
        }

        // 3. Multi-block window on each page (reading order); first page wins.
        if let multi = multiBlockMatch(value: value, mode: mode, source: source) {
            return multi
        }

        // 4. Cross-page span: union only the first page's contributing boxes.
        return crossPageMatch(value: value, mode: mode, source: source)
    }

    private static func locateNumeric(
        candidate: String,
        mode: LocateMode,
        source: SourceIndex
    ) -> FieldProvenance? {
        // Prefer raw candidate location; for normalized also try digit skeleton forms.
        if let found = locate(value: candidate, mode: mode, source: source) {
            return found
        }
        if mode == .normalized {
            // Currency in source often looks like "$12.50" while candidate is "12.5".
            // Block text may still contain the digits; try normalized locate with
            // skeleton-friendly variants already covered by multi-block contains.
            let skeleton = numericSkeleton(candidate, stats: source.stats)
            if !skeleton.isEmpty, skeleton != candidate {
                return locate(value: skeleton, mode: .normalized, source: source)
            }
        }
        return nil
    }

    private static func bestCellMatch(
        value: String,
        mode: LocateMode,
        fragments: [PositionedFragment]
    ) -> PositionedFragment? {
        let cells = fragments.filter(\.isTableCell)
        // Exact equality first.
        for cell in cells {
            if textMatches(cell.text, value: value, mode: mode, requireFullEquality: true) {
                return cell
            }
        }
        // Then cell text contains value (or value contains cell for short cells).
        for cell in cells {
            if textMatches(cell.text, value: value, mode: mode, requireFullEquality: false) {
                return cell
            }
        }
        return nil
    }

    private static func bestSingleBlockMatch(
        value: String,
        mode: LocateMode,
        source: SourceIndex
    ) -> PositionedFragment? {
        let blocks = source.fragments.filter { !$0.isTableCell }
        // Prefer the smallest box among matches (tightest highlight).
        var best: PositionedFragment?
        var bestArea = CGFloat.greatestFiniteMagnitude
        for block in blocks {
            guard textMatches(block.text, value: value, mode: mode, requireFullEquality: false)
            else { continue }
            let area = block.box.width * block.box.height
            if area < bestArea {
                bestArea = area
                best = block
            }
        }
        return best
    }

    private static func multiBlockMatch(
        value: String,
        mode: LocateMode,
        source: SourceIndex
    ) -> FieldProvenance? {
        let pages = source.blocksByPage.keys.sorted()
        for page in pages {
            guard let blocks = source.blocksByPage[page], blocks.count >= 2 else { continue }
            if let box = smallestMatchingWindow(blocks: blocks, value: value, mode: mode) {
                return FieldProvenance(pageIndex: page, boundingBox: box)
            }
        }
        return nil
    }

    private static func crossPageMatch(
        value: String,
        mode: LocateMode,
        source: SourceIndex
    ) -> FieldProvenance? {
        let pages = source.blocksByPage.keys.sorted()
        guard pages.count >= 2 else { return nil }

        // Flatten in page order; each fragment remembers its page.
        var ordered: [PositionedFragment] = []
        for page in pages {
            ordered.append(contentsOf: source.blocksByPage[page] ?? [])
        }
        guard ordered.count >= 2 else { return nil }

        // Find the smallest window whose joined text matches; report first page only.
        let n = ordered.count
        var bestStart: Int?
        var bestEnd: Int?
        var bestSpan = Int.max

        for start in 0..<n {
            var joined = ""
            for end in start..<n {
                if end > start { joined += " " }
                joined += ordered[end].text
                if textMatches(joined, value: value, mode: mode, requireFullEquality: false) {
                    let span = end - start
                    if span < bestSpan {
                        bestSpan = span
                        bestStart = start
                        bestEnd = end
                    }
                    break  // smallest end for this start
                }
                let maxLen = max(value.count * 4, value.count + 80)
                if joined.count > maxLen { break }
            }
        }

        guard let start = bestStart, let end = bestEnd else { return nil }
        let window = Array(ordered[start...end])
        let firstPage = window.map(\.pageIndex).min() ?? window[0].pageIndex
        let pageBoxes = window.filter { $0.pageIndex == firstPage }.map(\.box)
        guard let first = pageBoxes.first else { return nil }
        let union = pageBoxes.dropFirst().reduce(first) { $0.union($1) }
        return FieldProvenance(pageIndex: firstPage, boundingBox: union)
    }

    /// Smallest consecutive reading-order window on one page whose joined text matches.
    private static func smallestMatchingWindow(
        blocks: [PositionedFragment],
        value: String,
        mode: LocateMode
    ) -> CGRect? {
        let n = blocks.count
        var bestBox: CGRect?
        var bestSpan = Int.max

        for start in 0..<n {
            var joined = ""
            var union: CGRect?
            for end in start..<n {
                if end > start { joined += " " }
                joined += blocks[end].text
                union = union.map { $0.union(blocks[end].box) } ?? blocks[end].box

                if textMatches(joined, value: value, mode: mode, requireFullEquality: false) {
                    let span = end - start
                    if span < bestSpan, let union {
                        bestSpan = span
                        bestBox = union
                    }
                    break
                }

                let maxLen = max(value.count * 4, value.count + 80)
                if joined.count > maxLen { break }
            }
        }
        return bestBox
    }

    private static func textMatches(
        _ haystack: String,
        value: String,
        mode: LocateMode,
        requireFullEquality: Bool
    ) -> Bool {
        switch mode {
        case .verbatim:
            if requireFullEquality {
                return haystack == value
            }
            return haystack.contains(value)
        case .number:
            return requireFullEquality ? haystack == value : containsNumericCandidate(haystack, candidate: value)
        case .normalized:
            let nh = normalizeForSearch(haystack, stats: nil)
            let nv = normalizeForSearch(value, stats: nil)
            guard !nh.isEmpty, !nv.isEmpty else { return false }
            if requireFullEquality {
                return nh == nv
            }
            return nh.contains(nv)
        }
    }

    private static func sortedReadingOrder(_ fragments: [PositionedFragment]) -> [PositionedFragment] {
        fragments.sorted { a, b in
            if !sameReadingLine(a.box, b.box) {
                return a.box.minY < b.box.minY
            }
            return a.box.minX < b.box.minX
        }
    }

    private static func sameReadingLine(_ a: CGRect, _ b: CGRect) -> Bool {
        let overlap = max(0, min(a.maxY, b.maxY) - max(a.minY, b.minY))
        let minH = min(a.height, b.height)
        if minH > 0, overlap / minH >= 0.25 {
            return true
        }
        let tol = max(max(a.height, b.height) * 0.6, 0.008)
        return abs(a.midY - b.midY) <= tol
    }

    /// Substring match that respects where a number begins and ends, and its sign.
    ///
    /// The match may not cut a run of digits: `12.5` is not found in `12.54`, nor `345` in
    /// `12345`. Zeros after a decimal point change nothing, so `12.5` is found in `12.50`.
    ///
    /// An unsigned candidate must not match when the occurrence is immediately
    /// preceded by a minus (Unicode-aware). A signed candidate already includes
    /// its leading minus in the search string, so a hit is polarity-correct.
    private static func containsNumericCandidate(_ source: String, candidate: String) -> Bool {
        guard !candidate.isEmpty else { return false }
        let candidateSigned = candidateHasLeadingMinus(candidate)
        var searchStart = source.startIndex
        while searchStart < source.endIndex,
            let range = source.range(of: candidate, range: searchStart..<source.endIndex)
        {
            if !candidateSigned, range.lowerBound > source.startIndex {
                let before = source[source.index(before: range.lowerBound)]
                if before.unicodeScalars.count == 1,
                    let scalar = before.unicodeScalars.first,
                    isMinusScalar(scalar)
                {
                    searchStart = range.upperBound
                    continue
                }
            }
            if !cutsDigits(of: source, at: range, candidate: candidate) { return true }
            searchStart = source.index(after: range.lowerBound)
        }
        return false
    }

    private static func cutsDigits(
        of source: String, at range: Range<String.Index>, candidate: String
    ) -> Bool {
        func isDigit(_ character: Character?) -> Bool {
            character.map { $0.isASCII && $0.isNumber } ?? false
        }
        if isDigit(candidate.first), range.lowerBound > source.startIndex,
            isDigit(source[source.index(before: range.lowerBound)])
        {
            return true
        }
        var rest = source[range.upperBound...]
        if candidate.contains(".") { rest = rest.drop { $0 == "0" } }
        return isDigit(rest.first)
    }

    private static func candidateHasLeadingMinus(_ candidate: String) -> Bool {
        guard let first = candidate.unicodeScalars.first else { return false }
        return isMinusScalar(first)
    }

    private static func numberSearchCandidates(_ json: Any) -> [String] {
        var result: [String] = []
        if let number = json as? NSNumber {
            let string = number.stringValue
            result.append(string)
            // Trailing-zero / two-decimal variants for money-like values — the same number
            // written another way, never one it rounds to: `12.5` is not evidence for `12.54`.
            let posix = Locale(identifier: "en_US_POSIX")
            let exact = Decimal(string: string, locale: posix)
            let doubleValue = number.doubleValue
            let isWhole = doubleValue == doubleValue.rounded(.towardZero)
            let variants = (isWhole ? ["%.0f", "%.2f"] : ["%.2f", "%.1f"]).map {
                String(format: $0, doubleValue)
            }
            result += variants.filter { Decimal(string: $0, locale: posix) == exact }
        } else if let string = json as? String {
            result.append(string)
        }
        // Deduplicate while preserving order.
        var seen = Set<String>()
        return result.filter { seen.insert($0).inserted }
    }

    /// The numbers of `text` in one comparable spelling, with a space between any two of them.
    ///
    /// `1,250.00`, `1 250.00` and `1'250.00` all become `1250.00`. The space is what keeps
    /// `Quantity 12 units, reference 345` from being evidence for 12345: digits are joined only
    /// across what groups the digits of one number, which for a gap means exactly three follow.
    ///
    /// Signs must participate: stripping them labels extracted `-12.5` as
    /// ``Grounding/normalized`` against source text `Total: 12.50`. Only a minus
    /// immediately before a digit is kept, so hyphenated prose does not pollute
    /// the skeleton.
    private static func numericSkeleton(_ text: String, stats: ComputeStats? = nil) -> String {
        stats?.recordSkeleton()
        let scalars = Array(text.unicodeScalars)
        var out = String.UnicodeScalarView()
        /// Digits since the last mark of any kind; a gap can only follow a group of up to three.
        var groupLength = 0
        /// Whether those digits are whole ones: `12.50 345` is two numbers.
        var isWholePart = true

        func isDigit(_ index: Int) -> Bool {
            scalars.indices.contains(index) && (48...57).contains(scalars[index].value)
        }
        func endNumber() {
            if let last = out.last, last != " " { out.append(" ") }
            groupLength = 0
            isWholePart = true
        }

        var index = 0
        while index < scalars.count {
            let scalar = scalars[index]
            if isDigit(index) {
                out.append(scalar)
                groupLength += 1
            } else if scalar == ".", isDigit(index + 1) {
                out.append(scalar)
                groupLength = 0
                isWholePart = false
            } else if scalar == ",", isDigit(index - 1), isDigit(index + 1) {
                // Grouping before exactly three digits, a decimal comma before any other number.
                let isGrouping = isDigit(index + 2) && isDigit(index + 3) && !isDigit(index + 4)
                if !isGrouping { out.append(".") }
                groupLength = 0
                isWholePart = false
            } else if isMinusScalar(scalar), isDigit(index + 1) {
                // Normalise every Unicode minus to ASCII so skeletons compare equal.
                endNumber()
                out.append("-")
            } else if isDigit(index - 1), isWholePart, groupLength <= 3, isGroupingGap(scalar),
                isDigit(index + 1), isDigit(index + 2), isDigit(index + 3), !isDigit(index + 4)
            {
                groupLength = 0
            } else {
                endNumber()
            }
            index += 1
        }
        if out.last == " " { out.removeLast() }
        return String(out)
    }

    /// A space (of any width, but not a line break) or an apostrophe: what stands between the
    /// thousands in `1 250` and `1'250`.
    private static func isGroupingGap(_ scalar: UnicodeScalar) -> Bool {
        scalar == "'" || scalar == "\u{2019}" || scalar.properties.generalCategory == .spaceSeparator
    }

    private static func isMinusScalar(_ scalar: UnicodeScalar) -> Bool {
        // ASCII hyphen-minus, Unicode minus, small hyphen-minus, fullwidth hyphen-minus.
        scalar == "-" || scalar == "\u{2212}" || scalar == "\u{FE63}" || scalar == "\u{FF0D}"
    }

    // MARK: Normalization

    /// Case-fold, strip diacritics, treat punctuation as word boundaries, collapse whitespace.
    ///
    /// **Punctuation choice:** non-alphanumeric characters (commas, hyphens, periods, etc.)
    /// become spaces rather than being deleted or kept. Kept punctuation caused false
    /// ``Grounding/absent`` signals on multi-line fields — e.g. an address the model returns
    /// as `"123 SAMPLE STREET, APT 4B, SPRINGFIELD, IL 62701"` against a source that prints
    /// the same content across newlines without those commas. Deleting punctuation without a
    /// separator would glue tokens (`"U.S."` → `"us"`) into accidental substrings; mapping
    /// it to spaces preserves token boundaries while still equating comma-joined and
    /// newline-separated forms. Only Unicode letters and digits survive as content.
    static func normalizeForSearch(_ text: String, stats: ComputeStats? = nil) -> String {
        stats?.recordNormalize()
        let folded =
            text
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
        let scalars = folded.unicodeScalars.map { scalar -> Character in
            if CharacterSet.alphanumerics.contains(scalar) {
                return Character(scalar)
            }
            // Whitespace and punctuation both become spaces (word boundaries).
            return " "
        }
        let collapsed =
            String(scalars)
            .split(separator: " ", omittingEmptySubsequences: true)
            .joined(separator: " ")
        return collapsed
    }

    // MARK: Date encoding (stable ISO for walk + optional literal match)

    private static func encodeDate(_ date: Date, _ encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let hour = components.hour ?? 0
        let minute = components.minute ?? 0
        let second = components.second ?? 0
        if let year = components.year, let month = components.month, let day = components.day,
            hour == 0, minute == 0, second == 0
        {
            try container.encode(
                String(format: "%04d-%02d-%02d", year, month, day)
            )
        } else {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime]
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            try container.encode(formatter.string(from: date))
        }
    }

    // MARK: - Merge arbitration (package)

    /// How well a scalar JSON value is grounded for chunk-merge winner selection.
    ///
    /// Higher wins. Equal ranks fall back to first-occurrence (deterministic) and
    /// record a ``MergeConflict``. This is **not** the public ``Grounding`` signal
    /// enum: merge only needs a total order, and short numerics are demoted (see
    /// ``isDistinctiveNumericCandidate(_:)``).
    enum MergeRank: Int, Sendable, Comparable {
        /// No usable source match (or weak short-numeric match).
        case ungrounded = 0
        /// Found after normalisation / numeric skeleton.
        case normalized = 1
        /// Exact substring / sign-aware numeric hit in the chunk text.
        case verbatim = 2

        static func < (lhs: MergeRank, rhs: MergeRank) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    /// Rank a scalar JSON value against a chunk (or document) text for merge arbitration.
    ///
    /// Objects and arrays return ``MergeRank/ungrounded`` (they are merged structurally,
    /// not ranked). Bools and nulls are not text-groundable → ungrounded.
    static func mergeRank(forJSONValue value: Any, in sourceText: String) -> MergeRank {
        if value is NSNull { return .ungrounded }
        if let string = value as? String {
            return stringMergeRank(string, in: sourceText)
        }
        if let number = value as? NSNumber {
            // Bool bridges as NSNumber; not text-groundable.
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return .ungrounded }
            return numberMergeRank(number, in: sourceText)
        }
        return .ungrounded
    }

    /// Whether an array entry should survive merge.
    ///
    /// Keep when any non-empty string leaf is supported by the full document:
    /// - **verbatim** / **normalized** containment (same as scalar merge rank), or
    /// - **token coverage**: at least half of the significant tokens (length ≥ 3 after
    ///   the usual search normalisation) appear in the normalised source.
    ///
    /// Token coverage is deliberately lenient so a slightly rephrased or re-spaced
    /// line description is not dropped, while pure hallucinations (tokens nowhere in
    /// the source) still fail. Entries with no non-empty string leaves (pure numbers /
    /// bools) are **kept** — numeric-only filtering is too weak for short quantities.
    /// Tax-table debris that literally appears in the source can still survive; there
    /// is no line-item-context classifier.
    static func isArrayEntryTextGrounded(_ entry: Any, in sourceText: String) -> Bool {
        let strings = collectNonEmptyStringLeaves(entry)
        if strings.isEmpty { return true }
        let normalizedSource = normalizeForSearch(sourceText)
        return strings.contains { string in
            if stringMergeRank(string, in: sourceText) > .ungrounded { return true }
            return tokenCoverageGrounded(string, normalizedSource: normalizedSource)
        }
    }

    /// Significant-token overlap against an already-normalised source.
    private static func tokenCoverageGrounded(_ value: String, normalizedSource: String) -> Bool {
        let normalizedValue = normalizeForSearch(value)
        guard !normalizedValue.isEmpty, !normalizedSource.isEmpty else { return false }
        let tokens = normalizedValue.split(separator: " ").map(String.init).filter { $0.count >= 3 }
        // No significant tokens (e.g. "S ( )" → "s"): require a real substring rank instead.
        guard !tokens.isEmpty else { return false }
        let hits = tokens.filter { normalizedSource.contains($0) }.count
        return hits * 2 >= tokens.count  // ≥ 50%
    }

    /// Short bare integers match almost any document. For **merge arbitration only**,
    /// a numeric candidate counts as grounded evidence only when it is distinctive:
    ///
    /// - at least **3 digit characters**, or
    /// - contains a decimal separator (`.` / `,`) and at least one digit
    ///
    /// Examples: `2` / `19` → not distinctive; `119` / `12.5` / `2,50` → distinctive.
    /// Public per-leaf ``Grounding`` signals are unchanged (still never `absent` for numbers).
    static func isDistinctiveNumericCandidate(_ candidate: String) -> Bool {
        let digits = candidate.filter(\.isNumber)
        guard !digits.isEmpty else { return false }
        if digits.count >= 3 { return true }
        if candidate.contains(".") || candidate.contains(",") { return true }
        return false
    }

    private static func stringMergeRank(_ value: String, in sourceText: String) -> MergeRank {
        if value.isEmpty { return .ungrounded }
        if sourceText.contains(value) { return .verbatim }
        let normalizedValue = normalizeForSearch(value)
        if !normalizedValue.isEmpty {
            let normalizedSource = normalizeForSearch(sourceText)
            if normalizedSource.contains(normalizedValue) { return .normalized }
        }
        return .ungrounded
    }

    private static func numberMergeRank(_ number: NSNumber, in sourceText: String) -> MergeRank {
        let candidates = numberSearchCandidates(number).filter(isDistinctiveNumericCandidate)
        guard !candidates.isEmpty else { return .ungrounded }

        for candidate in candidates where !candidate.isEmpty {
            if containsNumericCandidate(sourceText, candidate: candidate) {
                return .verbatim
            }
        }
        let skeletonSource = numericSkeleton(sourceText)
        for candidate in candidates {
            let skeleton = numericSkeleton(candidate)
            if !skeleton.isEmpty,
                isDistinctiveNumericCandidate(skeleton),
                containsNumericCandidate(skeletonSource, candidate: skeleton)
            {
                return .normalized
            }
        }
        return .ungrounded
    }

    private static func collectNonEmptyStringLeaves(_ value: Any) -> [String] {
        if value is NSNull { return [] }
        if value is NSNumber { return [] }
        if let string = value as? String {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? [] : [string]
        }
        if let object = value as? [String: Any] {
            return object.values.flatMap { collectNonEmptyStringLeaves($0) }
        }
        if let array = value as? [Any] {
            return array.flatMap { collectNonEmptyStringLeaves($0) }
        }
        return []
    }
}
