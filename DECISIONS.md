# Engineering Decisions — swift-extract

This log records architectural choices and intentional deviations from the original
product brief. Read it before changing public API shape.

## Tools version & concurrency

- **Swift tools-version `6.1`** (brief asked for 6.0). Package traits and the
  `huggingface/AnyLanguageModel` dependency require 6.1+. Language mode remains
  Swift 6 with `-strict-concurrency=complete`.
- Platforms: **iOS 17+ / macOS 14+**. Apple Intelligence / Foundation Models
  paths are gated with `#available(iOS 26, macOS 26, *)`.

## Dependency strategy

- **LLM surface**: only `AnyLanguageModel`. We never ship provider HTTP clients.
- **Package traits** mirror AnyLanguageModel: `MLX`, `CoreML`, `Llama`. Default
  trait set is empty so the default product stays lightweight (text + PDFKit +
  Vision + cloud/Apple backends already available without traits).
- **SPM trait graph bug** (swiftlang/swift-package-manager#9286 /
  AnyLanguageModel#135): documented in the README. Consumers who enable traits
  must also declare the underlying packages explicitly.
- **Macros**: `swift-syntax` only, via a `.macro` target. It is required as
  `"600.0.0"..<"700.0.0"`, not `from: "600.0.0"`: swift-syntax bumps its major
  version with every compiler, so `from:` capped the graph at 600.x. That locked
  AnyLanguageModel at 0.8.0, whose successors need 602, and refused any app that
  had another macro package on a newer swift-syntax (0.17.0). The macro target
  uses no Foundation, so it builds the same way against every version in that
  range.
- **CI builds on both ends of the range** (0.17.0): Xcode 16.4, the oldest
  toolchain the tools-version admits, and a current Xcode. Each resolves
  different dependency versions, since AnyLanguageModel 0.15+ needs Swift 6.3.
  0.11.0–0.16.0 shipped not compiling on Xcode 16.4, because CI went red and the
  releases went out anyway.
- No CocoaPods, no Xcode project for the library; the demo app is a multiplatform
  SwiftUI package product under `Examples/`.

## Session & model abstraction

- Public `ExtractionSession` takes `any LanguageModel` (AnyLanguageModel’s
  protocol) and wraps it with `LanguageModelSession` at call time.
- Generation defaults to **temperature 0** via `GenerationOptions`.
- `ExtractionSession.default` resolves `SystemLanguageModel.default` when
  Foundation Models is importable and available; otherwise extraction fails with
  `ExtractionError.modelUnavailable` and an actionable message. We do **not**
  crash on accessing `.default`.
- For unit tests and the offline CLI path we inject a `MockLanguageModel`
  conforming to `LanguageModel`, or use the package-internal
  `ExtractionGenerating` seam so the extraction loop is free of network.

## Macros vs Apple `@Generable`

| Concept | FoundationModels / AnyLanguageModel | swift-extract |
| --- | --- | --- |
| Type marker | `@Generable` | `@Extractable` |
| Field hint | `@Guide(description:)` | `@Guide("...")` |
| Schema | `generationSchema` / guided gen | `extractionSchema` (JSON-Schema-like) |
| Protocol | `Generable` | `Extractable: Codable & Sendable` |
| Primary use | On-device structured generation | Document → typed value (OCR + repair) |

Schemas are intentionally close (object/properties/required/enum/array/optional)
so a future bridge that maps `ExtractionSchema` → `GenerationSchema` /
`DynamicGenerationSchema` is straightforward. We do **not** re-export or depend
on `@Generable` for extractable types — extraction needs lenient decode and
repair loops that guided generation alone does not provide.

### `@Guide` naming

Both packages export a `@Guide` macro. Ours is a **peer** macro taking a single
string literal (`@Guide("ISO 8601")`). If a module imports both, qualify or
avoid dual import at file scope. Documented as a known friction; renaming would
break the brief’s API surface.

### Schema generation

Macros only — **no `Mirror`**. Unsupported stored-property types emit a compile-time
diagnostic from the macro, not silent `Any` / empty schema nodes.

### Lenient decoding

Custom `init(from:)` generated in an extension (preserves memberwise init):

- `Date`: ISO-8601 (with/without fractional seconds) + common human formats
  (`yyyy-MM-dd`, `MM/dd/yyyy`, `dd/MM/yyyy`, `MMM d, yyyy`, etc.).
- `Decimal`: JSON number **or** numeric string.
- `String`: trim whitespace.
- Locale hint from `ExtractionOptions.locale` influences number/date parsing where
  relevant.

## Extraction loop

1. Ingest → internal `ExtractedDocument` (ordered text blocks + optional
   page / bounding-box provenance).
2. Prompt: system persona + JSON schema render + guides + locale + document.
3. Prefer constrained/JSON generation when the backend supports it; otherwise
   plain string generation. v0.1 always sends schema in the prompt and requests
   a single JSON object (works with all backends).
4. Strip markdown fences; decode with the lenient decoder.
5. On failure: retry with previous output + machine-generated field errors
   (Instructor-style), up to `maxRetries`.
6. Chunking (`.automatic`): if estimated tokens exceed a soft budget, extract
   per chunk then **deterministically merge** partial JSON trees (objects key-wise,
   arrays concat → drop text entries unsupported by the full document → dedupe,
   scalar conflicts → grounding rank against the full document, equal rank → first
   wins + `MergeConflict`). An LLM merge pass was measured to invent line items and
   drop headers; structural merge keeps the repair loop only for decode/invariant
   failure on the merged tree. “First occurrence wins” alone was measured to prefer
   early-chunk totals that never saw the real figure; grounding arbitration prefers
   document-supported values over hallucinations without encoding layout rules like
   “totals are at the bottom”. Per-chunk ranking was measured to demote correct early
   values; full-document rank matches public field signals.

## Adapters

- `ExtractionSource`: `text`, `pdf`, `image(CGImage)`, `fileURL` (UTType sniff).
- PDF: PDFKit text layer first; if average extractable characters/page &lt; 10,
  rasterize pages and run Vision OCR.
- OCR: Vision only (`VNRecognizeTextRequest`; `RecognizeDocumentsRequest` when
  available). Reading order from Vision’s built-in ordering — no layout engine
  in v0.1.
- Image conveniences: `URL`, `Data`, `UIImage`/`NSImage` behind `#if`.

## CLI

- Product name: `extract-cli` (executable target).
- Offline CI path: `--mock` (or `EXTRACT_USE_MOCK=1`) drives a deterministic
  mock model so CI needs no network or Apple Intelligence.
- `--schema` accepts a path used for documentation / validation messaging; the
  CLI embeds known schema types (`Invoice`, `Receipt`) that match
  `Examples/schemas/*.swift`. Runtime Swift compilation of arbitrary schema
  files is out of scope for v0.1 (would require embedding a compiler).

## Demo app

- Multiplatform SwiftUI under `Examples/ReceiptScanner`.
- Real public API only — no hardcoded extraction success path.
- When no backend is configured/available, show a clear setup screen.
- Bundled fixtures: digital PDF invoice, photographed receipt image, email
  screenshot. Zero-config happy path requires Apple Intelligence; otherwise
  user pastes a cloud key or enables a local model.

## Testing policy

- Macro tests: `assertMacroExpansion` via swift-syntax macros test support.
- Core loop: `MockLanguageModel` / mock generator — happy path, repair, fence
  strip, lenient decode, chunk-merge.
- Adapters: tiny PDF fixture (generated or committed); OCR tests skip cleanly
  when Vision is unavailable.
- **No network** in automated tests.

## License & package identity

- **License:** Apache License 2.0 (with `NOTICE`). Chosen for patent grant clarity
  and alignment with AnyLanguageModel / SwiftSyntax licensing norms.
- **Package name:** `swift-extract` (library product `Extract`). Checked 2026-07
  against GitHub search and Swift Package Index — no published SPM package of the
  same name for structured LLM document extraction. Import remains `import Extract`.

## Deviations from the brief

1. **Swift tools 6.1** instead of 6.0 (traits + AnyLanguageModel).
1b. **License Apache-2.0** instead of MIT (user request; better patent grant).
2. **CLI does not JIT-compile** arbitrary `.swift` schema files; it matches
   embedded types to the example schema sources.
3. **Generation path is plain `String` respond.** AnyLanguageModel’s
   `respond(to:schema:)` currently discards the schema and targets
   `GeneratedContent` (placeholder schema), which can break cloud
   `response_format`. We therefore always call `respond(to:options:)` for
   `String` and put the full JSON Schema in the prompt via `PromptBuilder`.
   `SchemaBridge` (`ExtractionSchema` → `GenerationSchema`) remains for a
   future bridge once ALM passes the schema through correctly.
4. **No `isAvailable` pre-check on generate.** Lazy backends (MLX) report
   `.notLoaded` until the first successful `respond`; pre-checking would
   permanently block them. Permanent unavailability (Apple FM off) is handled
   at `ExtractionSession.default` resolution and by errors from `respond`.
5. **Temperature**: `ExtractionOptions.temperature` is `Double?` (`nil` by
   default). Resolved as `options.temperature ?? session.temperature` so
   `ExtractionSession(model:temperature:)` is honored unless the call site
   overrides.
4. Demo is an SPM multiplatform executable/library target rather than a full
   `.xcodeproj` when possible; if Xcode project files are needed for iOS device
   camera flows, they live only under `Examples/`.
5. `@Guide` takes a positional `String` (brief’s sample) rather than
   FoundationModels’ `description:` label — closer to the hero snippet.

## Future bridge notes

Mapping sketch for `@Extractable` → guided generation:

```text
ExtractionSchema.object → GenerationSchema / DynamicGenerationSchema object
ExtractionSchema.string(enum:) → string enum node
ExtractionSchema.array → array node with items
@Guide text → Guide description
```

When that lands, `Extract` can short-circuit the JSON parse path for backends
that return typed `Generable` values directly.

That mapping now exists (`SchemaBridge.toDynamicGenerationSchema`), and it has been
tried end to end. It did not land — see *Guided (constrained) JSON generation* under
measured negatives for what blocks it and what a repeat attempt should know.

## Response length is the caller's to bound

`GenerationOptions.maximumResponseTokens` existed upstream from the start; this library simply
never passed it. That was fine while extraction was something a person watched, and stopped
being fine when a caller ran it unattended: the only remaining bound on a looping generation
was the HTTP request timeout, which turns one bad page into a stalled queue rather than a
failed document.

The knob is on `ExtractionOptions`, not on `ExtractionSession`, for the same reason
`temperature` can be on either: a cap belongs to *this extraction* — a header-only pass and a
twelve-column line-item page want different numbers — while the session carries the default.
`nil` means "leave the backend alone", so no existing behaviour changes.

Introducing `GenerationSettings` rather than a fifth parameter is a deliberate cost paid once.
The seam is `package`-visible, so no external code breaks, and the next knob will not force
another edit across six conformances.

## Measured negatives (things we tried and did not ship)

Recording these so they are not retried blind.

### Tuning `@Guide` wording to fix seller-vs-buyer confusion — no effect

On German letter layouts the letterhead and the address window interleave in the
extracted text, and the model can return the addressee where the seller was asked
for. We A/B-tested three `@Guide` phrasings for the seller field — the existing one
plus two candidates naming the seller as the issuing party / letterhead and
explicitly excluding the recipient — over 76 Factur-X invoices with embedded EN16931
ground truth, Qwen2.5 7B 4-bit via MLX, `temperature = 0`, everything else held.

Result: **the returned seller string was identical across all three arms on every
file.** Wording moved nothing. One candidate also cost 2.7 pp on `invoice_number`,
so it would have been a net loss. Nothing shipped.

Inspecting the three remaining seller misses individually mattered more than the
aggregate:

| Case | What actually happened |
| --- | --- |
| Both party names printed | Model returned the buyer — a genuine confusion |
| Ground-truth seller absent from the page | Model returned the printed letterhead; the XML names a company the document never prints, so this was never a model error |
| Hallucinated a supplier name | Returned a name not present in the source at all — the kind of thing `ExtractionResult.signals` flags as `absent` |

So measured seller accuracy is ~97% rather than the 96% the raw score suggested, and
the residue is not a prompt-wording problem.

### Guided (constrained) JSON generation — the engine is not ready, the question is still open

Read the conclusion precisely: **AnyLanguageModel 0.8.0's constrained JSON generator
is unusable for extraction.** That is *not* the same as "constrained decoding hurts
extraction" — we never managed to measure the technique at all, and writing it off
would close a promising direction on a false basis.

AnyLanguageModel does implement token-level constrained JSON
(`ConstrainedJSONGenerator` + a per-backend `TokenBackend`, wired into MLX, Core ML
and llama.cpp). It is unreachable for us: `LanguageModelSession.respond(to:schema:)`
accepts a `GenerationSchema` and then discards it, forwarding to `GeneratedContent`,
whose static schema is a placeholder string node. Our schemas are built at runtime,
so no static `Generable` type can carry them. We patched the clone to pass a runtime
schema through, then measured on 30 Factur-X documents (arithmetic invariant off on
both arms, identical prompts, equal token budgets, `temperature = 0`).

Four measurements, four artifacts — none of them a property of constrained decoding:

| Reading | What it turned out to be |
| --- | --- |
| −41.4 pp | Optional properties were included by a **hash of the field name** mod 2 — constant per field across every document |
| −44.3 pp | Array length came from `totalTokenBudget / divisor`; the model could not choose how many line items to emit |
| −83.8 pp (7B guided **0.0%**) | With no required properties, `{}` is schema-valid; 7B at temperature 0 took it every time, in two tokens |
| −67.2 pp | The decimal point was excluded from the number mask (Qwen encodes `473.00` as `4` `7` `3` `.` `0` `0`), so amounts padded to `4.73e+31`; and the `null`-vs-string branch collapses strings |

Each artifact had a **fingerprint**, and the fingerprints are the transferable part:

- A field at exactly **−100 pp across all documents** means it is never emitted —
  a schema/engine decision, not a model weakness. Predicting parity from the field
  names in advance correctly called which fields would collapse (`currency`,
  `taxTotal`, `issueDate`) and which would survive (`invoiceNumber`, `grandTotal`).
- **The guided arm running faster than the unconstrained one** (68 s vs 115 s over
  30 files, where the same pair was 2.5× slower on the smaller model) means it is
  terminating early, not decoding carefully.
- **Numbers working while strings collapse** (`grandTotal` −13 pp against
  `invoiceNumber`/`issueDate`/`sellerName` all ≈ −95 pp) points at branch selection,
  not at capability — a model that reads 87% of grand totals correctly is not
  "preferring null" for the invoice number.

Two process notes worth keeping. The 7B run was added only as a guard against a
small-model artifact — the precedent being table injection, which was −11.4 pp on
1.5B and +0.8 pp on 7B — and it is what exposed the `{}` collapse; a single model
would have produced a coherent and entirely false story. And one fix we specified
ourselves (allow `}` once required properties are satisfied) is what *made* the
empty object legal: the previous code was wrong, and its wrongness had been hiding
the hole.

Four of the five defects are fixed, with tests, in
`Tools/EvalHarness/experiments/anylanguagemodel-runtime-schema-constrained-generation.patch`
on the `experiment/guided-generation` branch — intended for upstream, since they
reproduce outside our scenario. The fifth (the `null`-vs-string branch bias) is
diagnosed but unfixed. Also worth knowing before any repeat attempt: ~85% of a
corpus run's wall clock goes to `NaiveStreamingDetokenizer`, which re-decodes the
whole token array each step — quadratic in output length, and enough on its own to
make a full-corpus run on a local model impractical.

Revisit when upstream takes the fixes or the generator matures. The design question
worth carrying over: **optional-in-Swift is not optional-in-JSON for constrained
decoding.** The shape that works is the one strict structured-output modes converged
on — every key required to appear, absence expressed as `null` — so the model can
neither skip everything nor be forced to invent a value.

### Stopping the repair loop at a byte-identical fixed point — never fires

Measured that repair retries driven by the arithmetic invariant cost 47% wall clock
(116s → 171s on 30 Factur-X documents, Qwen2.5-7B-4bit, `temperature = 0`) while
producing **identical field scores** to the invariant-off run. The inference was that
the model reaches a fixed point: told the line items do not sum to the total, it
re-emits the same numbers. So we implemented the provable version — if a repair
attempt reproduces the previous attempt's raw output verbatim, and temperature is 0,
the next prompt would be identical and further attempts cannot differ, so stop.

It never fires. On the same 30 documents, **zero files got faster** (169s → 167s, noise).

The inference was wrong, and the mistake is worth naming: identical *field scores* are
not identical *raw output*. The model varies formatting, ordering, and fields that no
metric scores, while the scored values land the same. A byte-identical fixed point does
not occur, so a rule predicated on one is dead code.

Not shipped, because the costs were real where the benefit was not: a source-breaking
fourth associated value on `ExtractionError.validationFailed` (payload-binding switches
stop compiling), a changed repair prompt, and tests to maintain.

Comparing *decoded values* instead of raw text would fire — but that is a heuristic, not
a proof: the prompt genuinely differs between those attempts, so the model could answer
differently next time. This project spends its effort removing arbitrary decision rules,
not adding them.

The transferable conclusion: **the repair loop cannot fix arithmetic.** The model
re-derives the same numbers from the same document because it does not consider them
wrong. The lever is not stopping more cleverly — it is not asking the model to do
arithmetic. That is what `InvariantPolicy.reportViolations` provides, and why line items
reconstructed from detected table geometry are the more promising direction.

### General caution on this corpus

Several synthetic ZUGFeRD/Factur-X samples disagree with their own visual layer: a
1997 invoice prints `Währung DEM` while its XML says `EUR`; credit notes typed
EN16931 code 381 carry positive amounts in the XML against negatives on the page.
A document-reading library that follows the page is *correct* in those cases, so
ground-truth mismatches cap measurable accuracy and should be reported separately
rather than chased as defects.

## Streaming partials (`Extract.stream`)

### Why `Partial` is a separate generated type

`Extractable` gains `associatedtype Partial: Decodable & Sendable = Self`. The
default keeps hand-written conformances (string enums, custom schemas) compiling
without changes — the protocol doc has always allowed those.

The `@Extractable` macro synthesizes a nested `Partial` struct where every stored
property is optional, nested extractables use *their* `Partial`, and arrays become
arrays of the element partial. That shape is what UI code needs: “not yet known”
is `nil`, which collides with neither a decoded value nor JSON `null` once the
token is complete.

Using `Self` with all-optional decoding, or a single shared “partial JSON
dictionary”, would either break required-field types mid-stream or force callers
into untyped maps. A generated sibling type is the smallest addition that keeps
the non-streaming path byte-stable and the streaming path fully typed.

### Why half-tokens are withheld

A partial snapshot must never show a value that a later snapshot contradicts
*within the same token*. While the model is still writing `473.00`, surfacing
`47` puts a wrong total on screen — worse than an empty field. The assembler
(`CompletedTokenJSON`) therefore emits a scalar only when its JSON token is
provably complete: closing quote for strings, a delimiter (`,`, `}`, `]`, or
whitespace) after a number, full keyword for `true`/`false`/`null`. Nested
objects used as property values or array elements surface only when closed;
arrays themselves may grow element by element as each element completes.

This is a deliberate trade of latency for truthfulness. Do not “optimise” it by
streaming half-tokens.

### Generation seam and honesty over cleverness

`ExtractionGenerating` has a streaming counterpart with a default implementation
that calls `generate` once and yields — so `MockLanguageModel` and every existing
test conformance keep working. The real `LanguageModelBackend` path uses
AnyLanguageModel’s `LanguageModelSession.streamResponse`.

Repair retries stream partials from the **first** attempt only; retries are
one-shot and the stream still ends with `.final` (or throws). Chunked documents
emit no `.partial` updates: per-chunk snapshots are incoherent before the
deterministic merge. Signals, provenance, grounding, and tables attach to
`.final` only — a partial is a preview, not an evidenced result.

## Invariant policy (`InvariantPolicy`)

0.4.0 documented the cost of `validateInvariants()`: on single-pass runs the
sum-equals-total check took correct grand totals from 96.0% to 61.3%, with 24
outright failures where there had been none, because a correct total dies when
the line items come back messy. The check was doing its job. The missing piece
was a way for the caller to say "give me the value, tell me what did not add
up, I will decide."

### What we shipped

`ExtractionOptions.invariantPolicy` is `.strict` by default — repair, then throw
`ExtractionError.validationFailed`. Byte-identical to today. `.reportViolations`
keeps the same retry budget and, when it is exhausted, returns the last
successfully decoded value with the existing `InvariantIssue` list on
`ExtractionResult.invariantViolations`. Decode failures still throw: there is
no value to hand back. A later repair attempt that fails to decode does not
discard an earlier decoded-but-invalid value.

Violations reuse `InvariantIssue` / `InvariantValidationError` rather than a
new type. Field-level repair (re-asking the model for only the failing fields)
is out of scope; this change is measurable on its own.

### Why `Extract.from` still throws

`Extract.from` returns a bare `T`. Under `.reportViolations` that value can have
failed its invariants, and the convenience path has nowhere to say so. Two
options were acceptable: keep `from` throwing, or rewrite the headline
guarantee so the opt-in is in the sentence.

We kept `from` throwing. The guarantee in `Extractable.swift` and the README
then stays true for every value that API can produce, and `detailed` / `stream`
are the surfaces that can carry `invariantViolations`. Silently weakening the
promise — returning a broken `T` from `from` — is the option that was not
acceptable.

`Extract.stream` matches `detailed`: under `.reportViolations` the terminal
`.final` carries the result with the issues listed; under `.strict` the stream
throws. A partial is still a preview and is not invariant-checked.

### Harness

The existing `invariant=` key is a three-way, not a second switch:

| Value | Arithmetic check | Library policy |
| --- | --- | --- |
| `true` (default) | on | `.strict` |
| `false` | off | n/a |
| `report` | on | `.reportViolations` |

An A/B of `invariant=true` vs `invariant=report` measures the gate against a
scored extract on the same documents. `true`/`false` labels are unchanged so
historical reports stay comparable.

## Orientation is measured, never inferred

A scan fed sideways is a page with `/Rotate = 0` whose content lies on its side, and it has
to be turned before OCR order means anything. Until 0.8.3 the detector rendered two
candidates — upright and one quarter turn — scored the axis from line geometry, and then
picked between 90° and 270° from the x-order of recognised characters.

Three indirect signals were measured on a six-page scanned invoice, comparing the two ends of
the winning axis: character x-order, mean recognition confidence, and how strongly line edges
align. **None of them separated upright from upside-down.** Vision reads dense small print
almost as well either way (0.979 against 0.986 mean confidence), character order pointed at
the wrong end on all three sideways pages, and edge alignment picked the wrong end on two of
them — the strongest column on that invoice is right-aligned, so "text is left-aligned" is not
a property of documents in general.

The signal that did work is the obvious one: **render the turn and read it.** The upright turn
scored 8.8× to 12.4× the upside-down one on every sideways page. So every quarter turn is
rendered and read at the probe DPI, and the best-reading one wins. Four cheap probes per page
replace two probes and a guess, measured at 2.1 s per page against roughly three minutes of
model time for the same page.

Clean print is where this gets uncomfortable. On a synthetic page of invoice rows the two
directions scored 1711 and 1728 — the same text, read either way round, no signal at all. So
the decision carries its margin, an indistinguishable direction is **marked ambiguous**, and
the document settles it: pages the probe could not settle take their direction from pages that
were decisive **on the same axis**, because a stack of sheets goes through a scanner the same
way round. A page with no confident peer keeps its own best reading and stays marked. Guessing
quietly is what the old detector did; guessing out loud is the most that can honestly be done.

Three rules keep it honest:

- A turn must read **1.5× better** than leaving the page alone. A nearly blank page — a
  footer, a faded stamp — scored 234 upright and 297 upside-down; that is noise, and turning
  a page that already reads would have been wrong.
- `OrientationDecision` carries the gain and the margin, so a caller can tell a decisive turn
  from a close call rather than being handed a bare angle.
- Cross-page resolution only ever moves a page along the axis it is already on. That page one
  is upright says nothing about which way page three fell.

Why this matters more than it looks: a wrongly turned page is not garbled, it is *readable
in the wrong order*. OCR returns the footer first and every row is stitched to the wrong
cells — 16 of 86 line items lost and 8 invented on the document above, 60% cell accuracy
against ground truth where the upright pages scored 97%. Silent, plausible, wrong.

### Word order settles what the scores cannot (0.13.0)

A coin toss that is marked is still a coin toss. On clean print the probe marked the page and
guessed, and the guess was wrong often enough to see: a sheet scanned upside down was reported
as needing no turn, one scanned at 270° as needing 270°. Vision read those pages anyway — right
text, right boxes — so nothing looked wrong until a caller laid the text back over the page,
and every word landed at the mirrored end of its line.

Word order was measured again on 2026-09-23, on macOS 27, and this time it separates the two
ends of an axis cleanly. This Vision reports a box per **word** for any character range inside
it, and a space at x = 0. Leave the spaces out, leave out lines lying down the page — their
words share an x-centre give or take noise — and compare the first word's centre with the
last's against the direction the script is written in:

| | upright turn | its opposite |
| --- | --- | --- |
| clean synthetic print, 36 lines | 36 upright | 36 upside down |
| customer invoice, 300 DPI, per page | 25–47 upright, 0 upside down | 0 upright, 23–49 upside down |
| customer invoice, 72 DPI probe, per page | 14–32 upright, 0 upside down | a few short lines misread as upright — 38 characters against 450 on the worst page |

At 300 DPI the scores on that invoice cannot tell direction at all — page two scored 1992
upright and 2109 upside down — and the order still can. At the probe's 72 DPI the scores
decide every page, but with less room than the note above suggests on this OS: page six came
out at 1.41 on one run and 1.19 — ambiguous — on the next, page five at 1.22.

What the old detector did wrong is not known for certain. It averaged the first and last three
positions of a line, spaces included, and read lines that were never filtered for lying down
the page. What is known is that the order, read this way, now agrees with the score on every
page where the score is decisive.

So the lines settle a direction, **only where the scores leave it a coin toss**:

- Each probe is a witness: lines upright at a turn speak for it, lines upside down at its
  opposite speak for it too. The winner needs three times the characters of the loser and at
  least three witnesses — one legible line gives two, so a heading or a stamp settles nothing.
- A settled page is no longer ambiguous and votes in cross-page resolution like any decisive
  page.
- A direction the scores settle is never reopened. On the customer invoice the two agree on
  every page, and extraction accuracy was measured on those turns. Inspected with its document
  type's settings before and after this change, that invoice keeps the same turns, the same
  1151 blocks in the same boxes, and text identical to one run of the old engine — Vision's text
  is not identical run to run: four runs of the old engine gave three versions, a character or
  two apart. At 600 DPI 244 of its lines read upright, 907 give no order, and none reads
  upside down.
- Right-to-left scripts are judged by their own direction: an upright Arabic line has its first
  word at the right. The direction is the first letter's, the rule Unicode and CoreText use.

The same judgement is published per line as `PositionedBlock.lineOrientation`. A page is turned
before it is read, so almost every line is `.upright`; a line that is not is one a caller laying
text back over the page has to lay half a turn round — which is what happens to every line when
orientation is switched off, and to every line of an image that lies on its side and does not
say so in its EXIF orientation, since a picture is not probed.

## A file of several pictures is several pages (0.14.0)

A fax, a scanner's multi-page TIFF and an animated GIF hold several pictures, and image ingest
read the first. The rest were not misread; they were absent — no text, no boxes, no page source,
and nothing in the result to say so.

- **Every frame is a page**, frame `n` page `n`. There is no telling a scanned
  page from a frame of animation by looking at the file, and a frame read that should not have
  been is visible in the result where a frame dropped is not. A frame is read the way up its
  orientation tag says, and never turned beyond that.
- **What is not a frame.** Measured on macOS 27: a JPEG and a HEIC written with an ISO HDR gain
  map each report one image to ImageIO; the gain map is auxiliary data. A phone photo stays one
  page.
- **A frame that cannot be decoded fails the file.** Skipping it would be the same silent hole,
  one page wide.
- **The one-picture conveniences refuse, rather than grow a case.** `ExtractionSource.image(data:)`
  and `image(url:)` decode to `.image(CGImage)`, one picture. A new `ExtractionSource` case for a
  frame list would break every exhaustive `switch` over the enum; keeping frame 0 is the defect.
  So they throw for more than one frame and name `fileURL`, which reads them all.

## Refuse rather than glue digits together (Unreleased)

The lenient number parser kept the digits of a string and dropped the rest, which turned `120 m2`
into 1202. A wrong amount that looks right is the worst thing this library can return, and a
refused one costs a repair attempt.

- **Digits join only across what groups one number:** `.` and `,`, a space or an apostrophe before
  exactly three digits, and the invisible marks PDF text carries. Anything else between two digits
  means two numbers. The document's text is searched for evidence by the same rule.
- **A number becomes a string only with the digits the JSON has.** `JSONDecoder` hands over
  `2024.10` as 2024.1 and `1.0` as 1, so the digits are taken from the text, at the field's own
  place in it: by value, a field could get those of an equal number elsewhere. An exponent leaves
  digits out and is refused. The merge of chunks writes numbers anew, so each chunk's answer is
  given the types of the schema before it.
- **A two-digit year is not guessed in a locale with another calendar.** `67` in Thailand is 1967
  or 2567, and nothing in the string says which.

## Boxes are in the frame a person sees (Unreleased)

OCR rendered a page with its `/Rotate` applied and returned boxes in that frame; the text layer
returned them in the frame the page is stored in, where the lines of a landscape page run down
the page and could not be put in order. Both now use the displayed frame, and a photo's EXIF
orientation is applied before it is read for the same reason. An orientation tag is a statement
by the file, not an inference, so this does not reopen "Orientation is measured, never inferred".

## A page shown as a picture is not split (Unreleased)

Chunks of a `.page(text:images:)` source used to be sent without the images. Sending every image
with every chunk would multiply the cost and let each chunk answer from the whole page; nothing
says which picture a piece of text belongs to. So the source goes out whole.
