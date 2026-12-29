# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.18.0] — 2026-12-29

An audit of the whole library, most of it about answers that came back wrong with nothing to say
so: amounts and dates read as other amounts and dates, turned pages and photos read out of order,
numbers changed by the merge of a long document. Four of the bugs crashed the app.

### Fixed

**Crashes**

- **A stream that paused after a comma and a space crashed.** So did a model stuck on opening
  brackets, a chunked document holding `9223372036854775807`, and `maxRetries: .max`.

**Amounts and dates**

- **Text around an amount no longer becomes part of it.** `Rs. 500` was read as 0.5 and `Fr. 100`
  as 0.1, the full stop of the abbreviation taken for a decimal point. `120 m2` was 1202,
  `2 x 4.50` was 24.5, `3 12.50` was 312.50 and `12/2024` was 122024, their digits run together. The
  first two are now 500 and 100; digits that are not one number are refused, so the model is asked
  again. A space joins digits only before a group of three, as in `1 250`.
- **`"1.23e-127"` is refused.** It was read as 1.23e+129.
- **`CHF 100.-` and `5,-` are positive.** The dash stands for cents that are not there; it was
  read as a minus.
- **`(12.50` is refused and `(12.50) EUR` is negative.** Both were 12.50. `12.50EUR` was refused
  and is 12.50.
- **`03/05/24` is 2024.** It was the year 24. Two-digit years fall in 1950 to 2049.
- **A date is read in the Gregorian calendar in every locale.** Under `th_TH`, `05/03/2024` was
  1481, and Arabic, Persian and Japanese-calendar locales had the same fault. A year that makes
  sense only in the locale's own calendar, such as 2567 in Thailand, is still read in it. A
  two-digit year in such a locale could be either and is refused.
- **More dates are read:** English month names under any locale, `5. März 2024`, timestamps without
  seconds, and timestamps with an offset close to midnight, which were refused when their day in
  UTC was another one.
- **An answer cut short is an error.** `{"total":100,"item":{"total":2}` returned the inner object,
  with a total of 2.

**Pages and pictures**

- **The text layer of a turned page is read in order.** A page with `/Rotate`, as landscape pages
  usually have, was read in the frame it is stored in, and its lines came out as scrambled words.
- **A photo is read the way up its file says it is.** A phone stores a portrait photo on its side
  with an EXIF orientation. That was ignored, so the rows of a receipt could come out as one line.
  It applies to image files, `ExtractionSource.image(data:)`, `image(url:)` and a `UIImage`. A
  `CGImage` carries no orientation and is read as it is.
- **Words keep their own boxes in scripts such as Devanagari,** where one character is several
  UTF-16 units. They took their neighbours' and moved around the page.
- **A chunk of a PDF reads line by line.** Every word was on a line of its own and OCR lines could
  be out of order. Tables with cells of several words now reach their chunk too.
- **A second OCR pass adds a line the first missed even when the same text is printed elsewhere,**
  such as a repeated `10.00`. A line only later passes read keeps how many of them agreed and what
  the others read.
- **Blank pages no longer vote on which way up an unsure page is,** and a page read from its text
  layer after OCR found nothing is no longer listed in `pageRotations`.

**Long documents**

- **The merge keeps numbers digit for digit.** An integer past 2^53 or a long decimal came out with
  other last digits, and one number beyond `Decimal`, such as `1e200`, emptied the whole result.
  A fraction of 16 digits or more was rounded to a `Double`: 99999999999999.99 became
  99999999999999.98.
- **A nested field keeps its grounding,** so a worse value from a later chunk no longer replaces
  it. A conflict that a better grounded value settles is no longer reported.

**Streaming and the extraction loop**

- **Streaming shows the page to the model.** `Extract.stream` left page images out of its first
  request. It now sends them, and throws `cannotReadImages` for a model that cannot see.
- **Cancelling stops the work.** A cancelled extraction went on asking the model for repairs, and
  ingest read every remaining page. Both stop with `CancellationError`, ingest after the page it
  is on.
- **An empty stream throws `emptyModelResponse`,** as a plain extraction does.
- **A dynamic extraction answered with `null` is repaired,** not returned.
- **A dynamic extraction keeps the digits of a number.** In a string field `2024.10` became
  `"2024.1"` and `1.0` became `"1"`, and a long amount was rounded as in the merge. A number with an
  exponent is refused in a string field, since that leaves digits out.

**Evidence**

- **Only what is on the page counts.** `Page 1` was found in the headings this library adds, 12345
  in `12 units, reference 345`, 12.54 in `12.5`, and 12.5 in `12.54`. An amount printed with a
  decimal comma, `12,50`, is now evidence for 12.5 and no longer for 1250. More numbers are
  therefore reported `reformatted`, and a number's box is no longer that of a longer number.
- **A value that runs over a page break is found,** and a dynamic `date` field that was reformatted
  is no longer reported absent.
- **A long amount is found on the page.** 99999999999999.99 was looked for as 99999999999999.98.
- **`isApproximatelyEqual` is false for `Decimal.nan`,** which equalled everything.
- **A minus set apart from its amount in a table cell is kept.** `- 12.50` lost it as a bullet.
- **MRZ:** an unknown birth year (`<<0315`) is no longer read as 2000. A passport without a personal
  number may leave out its check digit. A timestamp is compared by the day it names. An impossible
  date no longer agrees with an empty field.

**`@Extractable`**

- **A property with `didSet` or `willSet` is part of the schema.** It was skipped as if computed.
- **A property named by a keyword, such as `` `default` ``, has its plain name in the schema.** The
  backticks were part of the key, which no answer could match.

### Changed

- **An `@Extractable` field takes a number written as a string, and a string written as a number.**
  `"invoiceNumber": 12345` for a `String`, or `"quantity": "2"` for an `Int` or a `Double`, cost a
  repair attempt though the answer was right. Both are read now, in arrays of primitives and in
  streamed partials too, and `[Decimal]` and `[Bool]` take what a single field of the type does.
  - A number becomes a string with the digits the model wrote, `2024.10` and 17-digit document
    numbers included. One with an exponent is refused, since that leaves digits out.
  - A string becomes a number by the rules for `Decimal`, in the document's locale. An integer field
    refuses one that is not whole or does not fit.
  - Strings in an array are trimmed, as single ones were.
  - In a long document each chunk's answer gets the types of the schema before the merge, so `"2"`
    and `2` are one value there, and a quoted number is weighed as a number.
- **Boxes of a `/Rotate` page's text layer are in the frame the page is displayed in,** as its OCR
  boxes always were. Code that turned them itself should stop.
- **Boxes of a photo with an EXIF orientation are in the upright picture,** not in the stored one.
- **A source with page images is never split into chunks.** The chunks went out without their
  pictures. If the text of such a page is too long for the model, send fewer pages at a time.

## [0.17.0] — 2026-12-05

0.11.0 through 0.16.0 did not compile on Xcode 16.4, the oldest toolchain the package claims to
support. This release builds there again, lets the package resolve alongside apps whose other
macro packages use a newer swift-syntax, and sends a `@Guide` to the model as the text it says.

### Fixed

- **The package builds on Xcode 16.4 again.** Swift 6.1's SDK does not declare `CIContext`
  `Sendable`, so the shared context that page sharpening added in 0.11.0 failed strict
  concurrency checking, and every release from 0.11.0 to 0.16.0 failed to compile with the
  toolchain the README names. Newer Xcodes were not affected. CI now builds on Xcode 16.4 and on
  a current Xcode, so a release can no longer break one end of the range unseen.

- **A `@Guide` reaches the model as the text it says.** `@Extractable` copied a guide's source
  text into the schema and escaped it again, so an escape sequence arrived in its escaped form:
  `@Guide("Say \"hi\"")` told the model `Say \"hi\"`, with the backslashes, and `\t` or
  `\u{00E9}` arrived as the characters that spell them. The macro now takes the value the literal
  stands for, so the model reads `Say "hi"`, a tab and `é`. A guide with no escapes, which is
  nearly all of them, produces the same schema as before; one with escapes gets a different
  description, and so may get different answers.

### Changed

- **swift-syntax may be any version from 600.0.0 up to, but not including, 700.0.0.** It was
  `from: "600.0.0"`, which allows only 600.x because swift-syntax takes a new major version with
  each compiler. An app that already used a macro package on swift-syntax 601 or later could not
  add swift-extract at all.

- **AnyLanguageModel can now resolve past 0.8.0.** The swift-syntax cap was also what held it
  there, since its later releases require swift-syntax 602. The requirement itself is unchanged,
  `from: "0.8.0"`, so a fresh resolve now picks the newest 0.x release your toolchain can build:
  0.16.x on Swift 6.3 or later, and an earlier one on Swift 6.1 and 6.2, since AnyLanguageModel
  0.15 and later need Swift 6.3. The test suite passes on 0.8.0 and on 0.16.0. Their own changes come along, such as MLX moving to mlx-swift-lm 3 and MLX
  honoring sampling options; see [AnyLanguageModel's releases](https://github.com/huggingface/AnyLanguageModel/releases).
  To stay on 0.8.0, require `exact: "0.8.0"` in your own package. Apps that follow the README's
  advice to declare mlx-swift-lm 2.x for the MLX trait stay on 0.8.x; that is unchanged.

## [0.16.0] — 2026-09-27

Under `TextLayerPolicy.auto` a well-read Chinese, Japanese or Korean page was thrown away for
OCR. The text-layer score took each unspaced run of CJK text for a single word, so one colon or
figure failed a whole line, and a page of them scored under 0.85.

### Fixed

- **A good text layer in Chinese, Japanese or Korean is kept.** Chinese and Japanese put no
  spaces between words, so a text layer gives a line of theirs back as one run, broken only
  between the page's cells, and the score took each run for one word. One colon or figure failed
  the whole line: `开票日期：2026年09月21日` counted as garbled, so did Korean `2026년`, and one
  character, such as `袋` or `위`, was too short to count at all. Under `TextLayerPolicy.auto` a
  well-read page failed and was OCR'd: measured on 2026-09-27, synthetic invoice pages as a text
  layer gives them back scored 0.78 in Chinese, 0.81 in Japanese, 0.80 in Korean and 0.69 in
  Japanese typed in full-width figures, a paragraph of Chinese prose 0.63, and a page whose text
  layer sets every character apart 0.51.

  A token holding a Han, kana or hangul letter that does not count as a word is now broken where
  a script with spaces would have put them, wherever a CJK letter meets punctuation, a currency
  sign, or a figure, Latin letter or sign in ASCII or its full-width forms, and it counts for the
  share of its pieces that are words. CJK letters of one writing system are a word down to a single one. So
  `开票日期：2026年09月21日` counts in full, and `請求番号：INV-2026-0042` counts half, its code
  failing as it would standing alone on a Latin page. Full-width figures take their full-width
  separators, so `１，２５０` is a number. The same pages now score 0.91, 0.90, 0.92, 0.89, 0.96
  and 0.92.

  A letter of any other script set against CJK letters is not a place to break, since a broken
  font map writes it and a language does not, so `发Ж票` and `Привет世界` still count for
  nothing. A token that counted already, or that holds no CJK letter and no full-width separator,
  is judged exactly as before, so no page scores lower. Checked against 0.15.0's scorer: the
  fixture invoice's text layer, 400,000 random Latin strings and every file and line of this
  repository without CJK or full-width text score identically, and 500,000 mixed-script strings
  never score lower. Garbage from a broken font map that scatters a word's letters over Latin
  Extended, Greek and Cyrillic scores as it did.

  This changes what `.auto` does with such pages: they used to be OCR'd, and now their text
  layer is read. Pass `textLayerPolicy: .never` to keep OCRing them. The score cannot tell one
  Chinese character from another, so a broken font map that lands most of a page's glyphs on Han
  still looks like Chinese, and with one character now a word it looks more so: in a simulation
  mapping each glyph of a page to a random code point below U+A000, 8% of the garbled pages pass
  the threshold, against 1% before.

## [0.15.0] — 2026-09-27

Under `TextLayerPolicy.auto` a PDF page keeps its own text only if that text scores as clean, and
a lot of clean text did not: a word counted only if it held one of a few Latin vowels, a number
only if its digits were ASCII, and one invisible format character capped the page at 0.3. A
well-read page in Arabic, Persian, Chinese, Czech or Vietnamese — or an English one with a soft
hyphen — was thrown away for OCR.

### Fixed

- **A good text layer in a script other than Latin is kept.** The text-layer score counted a
  word only if it had a Latin vowel, so no Arabic, Cyrillic, Greek, Hebrew or Chinese word ever
  counted, and under `TextLayerPolicy.auto` such a page always looked worse than OCR and was
  thrown away for it. The score ran backwards: measured on 2026-09-25, a correctly read Arabic
  invoice page scored 0.57, and the same page read as English, with every Arabic word dropped
  and only the Latin codes left, scored 0.68.

  A word in the letters of one script, marks included, now counts the way a Latin word with a
  vowel does. Kanji and kana count as one script, and so do hanja and hangul, because Japanese
  and Korean write them into one word. A word that mixes scripts, such as a Latin letter inside
  an Arabic word or the Cyrillic `А` of `Аcme`, no longer counts. Synthetic invoice pages in
  Arabic, Hebrew, Cyrillic, Greek, Chinese, Japanese, Korean, Thai and Devanagari scored 0.53 to
  0.63 and now score 0.89 to 0.98; the Arabic one went from 0.58 to 0.97.

  Latin words are still judged by the vowel rule, numbers and replacement-character cap; what the
  vowel rule counts is the next entry. Across the 143,076 words in this repository's sources, docs
  and the fixture invoice's text layer, telling scripts apart changed no Latin word's verdict, and
  no page without another script changed its score.

  This changes what `.auto` does with such pages: they used to be OCR'd, and now their text
  layer is read. Pass `textLayerPolicy: .never` to keep OCRing them. The score still cannot tell
  a real page from a broken font map that sends every Latin glyph to one other script. That page
  now looks like clean Cyrillic or Chinese and is kept.

- **A Latin word whose vowel carries a mark counts as a word.** The vowel rule knew a, e, i, o, u
  and y, and of their accented forms only ä ö ü à è é ì ò ù, so a word whose vowels were all
  others counted as garbled: Spanish `más`, Portuguese `já`, Czech `být`, Romanian `în`, Polish
  `są`, Hungarian `fő`, Swedish `på`, Danish `før`, Turkish `ılık`, Vietnamese `Được`. Pages in
  those languages scored lower than their text layer deserved, and under `TextLayerPolicy.auto`
  the ones that slipped under the threshold were OCR'd: measured on 2026-09-27, a synthetic
  Vietnamese invoice page scored 0.71 and an Azerbaijani one 0.846.

  A vowel now counts with its marks taken off by canonical decomposition, so á, ợ and ǿ are the
  a, o and ø under them, and a word counts the same whether its accents are precomposed letters
  or combining marks, which it did not. The vowels that are letters of their own count too: ı, ə,
  æ, ø, œ, ɛ, ɔ, ǝ, ɨ, ʉ, ɩ and ʊ, and their capitals, the vowels in CLDR's letter sets that no
  decomposition reaches. The Vietnamese page now scores 0.97 and the Azerbaijani one 0.92.

  The rule only ever counts more words, so no page scores lower. Across the 145,558 words in this
  repository's sources, docs and the fixture invoice's text layer, no verdict changed: the 26
  that hold a Latin letter outside ASCII already counted or fail for another reason. Across 5.3
  million words of macOS's own interface strings in 23 Latin-script languages, 215,350 went from
  malformed to well formed and none the other way. No page went down, and 898 of 23,277 rose past
  0.85, 779 of them Vietnamese; German, Slovenian, Indonesian and Malay did not move. A mark on a
  consonant does not make it a vowel, so `čšž` is as malformed as `xx`, and a word with no vowel
  letter, like Czech `vlk`, still does not count. Nor does a vowel only a compatibility mapping
  reaches: the ligature in `ﬁrst`, fullwidth `ＵＳＤ`, the `º` of `Nº`.

- **A format character no longer caps a page's text-layer score.** `TextLayerQuality.score(_:)`
  capped a page at 0.3 for any character in `CharacterSet.controlCharacters` other than
  whitespace, and on Apple platforms that set holds the format characters as well as the
  control codes. One right-to-left mark on an Arabic invoice, one zero-width non-joiner in a
  Persian word, one soft hyphen on an English invoice: measured, each clean page scored
  exactly 0.300, and `TextLayerPolicy.auto` OCR'd it.

  Format characters — bidi marks, embeddings and isolates, the joiners, soft hyphens,
  byte-order marks, word joiners — are now dropped before anything is counted, so a page
  scores as it would without them. U+FFFD and the C0 and C1 control codes cap the score as
  before, and a page without a format character scores exactly what it did.

- **A figure in Persian or Arabic-Indic digits counts as a number.** Only ASCII digits made a
  number, so `۱٬۲۵۰٬۰۰۰` and `٥٠٠٫٠٠` counted as garbled, and a page that is mostly figures
  fell under the threshold however cleanly it was read: measured, a Persian table of line
  items scored 0.696 and `TextLayerPolicy.auto` OCR'd it. A number may now be written in any
  script's decimal digits, with the Arabic decimal and thousands separators beside the ASCII
  ones, and that page scores 0.956.

  An ASCII figure is tested exactly as before, so no Latin page scores differently: the fixture
  invoice's text layer and 200 000 random Latin strings score what they did before this entry.

## [0.14.0] — 2026-09-27

A fax, a scanner's multi-page TIFF and an animated GIF are several pictures in one file, and an
image file was read as its first. The pages after it were not misread; they were not there — no
text, no boxes, no page source, and nothing in the result to say anything was missing.

### Fixed

- **Every frame of an image file is read as a page.** `ExtractionSource.fileURL` over a TIFF,
  GIF, PNG or HEIC holding several frames reads frame `n` as page `n`: its own OCR, its own
  blocks and boxes, its own `--- Page n+1 ---` in the text, and `.ocr` in
  `DocumentInspection.pageSources`. A frame that yields no text is absent from the page
  sources and the frames after it keep their numbers, as a blank PDF page does. Frames are
  read as stored and never turned, like any picture. A frame that cannot be decoded fails the
  file rather than leaving a hole in it.

  An image of one frame reads exactly as before. A photo's HDR gain map is not a frame:
  measured on macOS 27, a JPEG and a HEIC written with an ISO gain map each report one image.

### Changed

- **`ExtractionSource.image(data:)` and `image(url:)` refuse a file of several frames.** Each
  decodes to one picture, which is one page, and they kept the first frame without a word. They
  now throw `unreadableSource`, naming the frame count and `ExtractionSource.fileURL`, which
  reads every frame. A file of one frame decodes as it did.

## [0.13.0] — 2026-09-23

A page read upside down reads perfectly well: the right words, the right boxes, and every
line's words running the other way along its box. On clean print that happened whenever the
orientation probe guessed wrong, and nothing said so until a caller laid the text back over the
page and every word landed at the mirrored end of its line — about 100 pt off on a Letter page.

### Added

- **Which way up each line was read.** `PositionedBlock.lineOrientation` is `.upright`,
  `.upsideDown` or `.unknown`, told from the order of the line's words along its box against
  the direction its script is written in — so an upright Arabic line, whose first word is at
  the right, is upright. A line of one word, a line lying down the page, and a text layer's
  words are `.unknown`.

  A page is turned before it is read, so almost every line is `.upright`. The ones that are
  not are what a caller building a searchable text layer has to lay half a turn round: every
  line of a page read with `autoOrient` off, and of an image, which is never turned.

  Additive: the member defaults to `.unknown`, and nothing that read the blocks before reads
  them differently.

### Fixed

- **A clean page scanned upside down or sideways is turned the right way up.** Its two
  readings along an axis score within 1% of each other, and the probe used to mark the page
  ambiguous and keep whichever scored higher: a sheet scanned at 180° was read as it stood,
  one scanned at 270° was turned 270°, and both were read footer first. The order of the
  words now settles such a page — read the right way up they run as written, read upside down
  they run backwards — and it counts as decided, so pages whose own probe could not tell
  follow it.

  Only a direction the scores leave a coin toss is looked at again. Measured on macOS 27 on
  the six-page scanned invoice, inspected with its document type's settings: the same turns,
  the same 1151 blocks in the same boxes, and text identical to a run of 0.12.0. On that
  invoice the word order agrees with the scores on every page, at the probe's 72 DPI and at
  300 DPI, where the scores themselves can no longer tell the two ends of an axis apart.

## [0.12.0] — 2026-09-23

A scan can be given a searchable text layer only by a caller that knows which of its pages
were scanned. This release says so, page by page.

### Added

- **Which pages were OCR'd, page by page.** `DocumentInspection.pageSources` maps a page
  index to `.textLayer` or `.ocr`. The gate that decides this has always run per page;
  only its answer was missing. `usedOCRFallback` says that *some* page of the document was
  OCR'd, and a caller that wants to give a scan a searchable text layer cannot act on that:
  on the merge an office printer produces — a digital cover sheet bound in front of scanned
  pages — it would stamp recognised text over the cover's own text and double it.

  Recorded where a page is finished with, not where it is sent. A page routed to OCR that
  comes back with nothing falls through to its text layer, and says `.textLayer`. A page
  that yielded no text at all is absent. An image is page zero, read by OCR.

  Additive: the member defaults to empty, `usedOCRFallback` is unchanged, and no existing
  caller reads differently.

## [0.11.0] — 2026-09-16

macOS 27's text recogniser reads a scanned barcode worse than its predecessor did, and a
document type can now do something about it. On a six-page scanned invoice its 86 barcodes
went from read to wrecked: `4051428062848` came back as `4051428062848ŘšÍ`, the bars under
the digits read as accented letters, and `4051428063364` as `105142806331`. Reading the same
page more than once, and letting the caller see where the readings differ, is what recovers
them.

A wrong cell looks exactly like a right one. Of the 15 wrong cells on the best run of
a six-page scanned invoice, all 15 were verbatim-grounded, because OCR is what got
them wrong. Grounding proves fidelity to OCR, not to the page — there was no signal
that separated a misread from a good reading.

Different OCR settings fail differently on that document. 300 DPI with language
correction glued `S1PL ESD` into `SIPLESD` and read the tariff `64039993900` as
`54039993900`; the same DPI with correction off got the part number and still missed
the tariff; 400 DPI got the tariff and dropped a weight token. No single setting is
best, and the failures do not overlap.

### Added

- **Several OCR passes over the same page.** `ExtractionOptions.additionalOCRPasses`
  describes extra ingest settings (DPI, language correction, languages). Empty — the
  default — is today's single pass, so every existing caller is unchanged. Two passes
  with the same settings are dropped: they cannot disagree.

  Reconciliation is per line, by geometry. Lines that agree become one block with
  full agreement. Lines that disagree both survive; silently picking a winner would
  recreate the problem this exists to solve. A pass that returns nothing for a page
  is a failed pass, not a vote against it.

  `ExtractedDocument.Block`, `PositionedBlock` and `FieldSignal` carry `OCRAgreement`
  (how many passes produced this reading, out of how many actually read that part of
  the page).

- **What the other passes read reaches the caller.** `PositionedBlock.alternatives` carries
  the readings that lost, so a caller that knows what a field is supposed to look like can
  settle a disagreement its own way. They stay out of `fullText`: putting both readings in the
  page text doubled it — 13 388 characters against 11 769 — and the model read the doubled
  page at 84.21% where one pass reads 97.38%. Measured: the sharpened 600 DPI pass, the best
  single reader of that invoice's barcodes, reads the article number `633140` as `63314` and a
  description ending `FO HRO SR` as `FO HRO SRI`, while a plain 300 DPI pass reads both
  correctly at the same geometry.

- **`ExtractionOptions.sharpen` and `OCRPass.sharpen` — an unsharp mask before the read.**
  `UnsharpMask(radius:intensity:)`, off by default. A scan has soft edges and a barcode's
  digits are printed small directly under its bars, and macOS 27's recogniser reads that
  softness as noise: one whole article block came back as nothing but its size numbers, no
  barcode, country, weights or prices. Of the 86 barcodes a plain 600 DPI render yields 75 and
  the same render at radius 2.5, intensity 1.5 yields 82, including two rows that had read as
  blank. It is not free in either direction — radius 4 and above reads *worse* than not
  sharpening — which is why it is a setting with numbers behind it rather than a default.

### Changed

- **The DPI ceiling is 1200, not 400.** A caller that asked for 600 was quietly handed 400.
  Of the same 86 barcodes, 300 DPI reads 63, 400 reads 69, 600 reads 73, and 1200 falls back
  to 68 — finer rendering keeps helping until the scan's own grain starts being read as text.
  The ceiling is now where the measurements stop helping rather than where they stopped being
  taken.

- **A line only a later pass read is added to the page when the first pass has nothing there.**
  A reading that sits on top of a line the primary pass already read is still a second reading
  of it and stays evidence; a reading with nothing under it is a gap, and gaps are what a
  second pass is for.

- **A pass restricted to Latin-script languages no longer returns Cyrillic or Greek letters.**
  The country of origin `KH` came back as `KН` — Latin `K` then U+041D CYRILLIC CAPITAL LETTER
  EN, drawn identically. It failed the caller's ISO 3166 check, the model dropped the field
  rather than emit it, and three single-row articles lost their country. Such a pass had no
  Cyrillic model loaded to read a Cyrillic letter with, so one in its output is a glyph it
  confused. Only characters drawn the same are mapped, and a pass that asks for Arabic,
  Russian or Greek — or asks for nothing and lets the recogniser choose — is untouched.

### Fixed

- **One line of a table is one row, whatever shape OCR boxed it.** A garbled barcode came back
  boxed three line-heights tall — 0.0262 where its neighbours are 0.0087 — and such a box
  overlaps two rows equally well, so every word of both joined it. One size ended up alone on
  its own line and the next line carried two rows' worth of values; downstream, that shifted a
  block's weights, quantities and amounts by one row. Growing the line's box as words were
  admitted made it worse: a line that had swallowed a token half a row down was then measured
  as a line and a half tall and swallowed the row below that. A block is now placed by the
  middle of its first line's worth of box, with the line height taken as the page's median,
  and each line is measured against its first word. The sort is a total order too — "on the
  same line" is not transitive, so it could not be the comparator.

## [0.10.0] — 2026-09-14

The model can look at the page now, not only at what OCR made of it.

### Added

- **A page can now be read as a picture.** `ExtractionSource.page(text:images:)` hands the model
  the page raster while grounding and provenance keep working off the text, and `PageImage`
  carries the bytes. Why: OCR is where the stubborn errors live — a tariff `64039993900` read as
  `54039993900`, a part number `S1PL ESD` glued into `SIPLESD` — and a model only copies what
  OCR handed it, which is why two models three sizes apart made exactly the same mistakes
  (97.29% and 97.38% on the same document). A 3 GB vision model reading the page image got both
  right, in twenty seconds a page.

  `ExtractionGenerating` gains `readsImages` and an images-aware `generate`. An engine that
  cannot see is **refused** the page rather than handed one it would ignore: falling back to the
  text a caller asked not to rely on is the kind of wrong that looks right.

- **`ExtractionError.emptyModelResponse(cap:)` — a model that answers nothing now says so.**
  Measured: a reasoning model (Qwen3.6-27B) spent its whole response cap on hidden thinking and
  returned an empty `content` with `finish_reason: "length"`. The engine passed that empty
  string to the decoder, which reported that the data was not in the correct format, retried
  twice more, and abandoned a six-page document — fifty-five minutes to produce an error
  pointing at the schema instead of at the cap. The message now names the cap in force and the
  two things that cause this.

## [0.9.0] — 2026-09-12

Saying nothing about a page's script now means find out, not assume English.

### Changed

- **`ExtractionOptions.recognitionLanguages` empty means detect.** It used to mean whatever
  Vision defaults to, which is English only — so an Arabic invoice came back as confident
  Latin nonsense with nothing to say a script had been missed. Measured on a synthetic
  Arabic invoice, clean print and a 300-dpi scan alike: read as English, 0 Arabic characters
  and 63.3% of cells right; with the script found, 195 Arabic characters and 100%. Vision's
  confidence is no guide either — the wrong reading scored 0.817 and the right one 0.517, so
  a low-confidence rule would flag the good run and pass the garbage.

  **State the scripts when you know them.** Detection weighs every script it supports, so on
  dense small print a smudge can become a character from a script the page does not contain:
  on one scanned invoice it read the article number `644610` as `544610` and produced
  fragments of CJK. Naming a script is measurably better than detecting it, and detecting it
  is far better than assuming. A caller that already passes `recognitionLanguages` is
  unaffected.

  This is a behaviour change for any caller that passed nothing and relied on English: pass
  `["en-US"]` to keep exactly what you had.

## [0.8.5] — 2026-09-12

Ingest now says how far it turned each page before reading it.

### Added

- **`DocumentInspection.pageRotations`.** Boxes come back in the frame the text reads upright
  in, not the frame the page is stored in — a page fed sideways into a scanner is turned
  before it is read. Ingest knew the turn and kept it, so an application rendering the page
  for a person to look at had no way to turn it the same way: every box it drew over such a
  page landed somewhere the value was not. Measured on a six-page scanned invoice, three of
  whose pages are on their side: all sixty-three boxes on one of them fell in the margins and
  over unrelated text; with the turn applied to the render, all sixty-three land on their
  values.

  Keyed by page index, in clockwise degrees. A page that was read as it stands is **absent**
  rather than zero, so a caller cannot rotate by a phantom turn.

## [0.8.4] — 2026-09-11

A page can now say what alphabet it is printed in.

### Added

- **`ExtractionOptions.recognitionLanguages` and `usesLanguageCorrection`.** Vision recognises
  English unless it is told otherwise, and it does not refuse a script it was not asked for —
  it approximates it. Measured: the Arabic line `الكمية 12 الوزن 1,285` came back as
  `1,285 ja|| 12 tall`, plausible and wrong, with nothing to say a script had been missed;
  with `["ar-SA", "en-US"]` both that line and the Latin one came back exactly. The scripts
  reach every path that reads pixels — PDF pages, standalone images, and the orientation probe,
  which would otherwise score four turns of the same garbage. Empty keeps the engine's own
  default, so nothing changes for a caller that says nothing. Note that Arabic exists only at
  the `.accurate` recognition level, which is the one this library uses.

  `OCRRecognizing` gains `recognize(image:languages:correctsLanguage:)` with a default
  implementation that forwards to the old method, so an engine written before this keeps
  working.

## [0.8.3] — 2026-09-11

A page fed sideways is now turned the way that actually reads.

### Fixed

- **A page lying on its side was turned the wrong way.** The detector rendered only the page
  upright and one quarter turn, then decided between 90° and 270° from the x-order of
  recognised characters. Measured on a six-page scanned invoice: that signal carries nothing —
  Vision reads dense small print almost as well upside-down as upright (mean confidence 0.979
  against 0.986), and the character order pointed the wrong way on every sideways page. The
  cost was not a garbled page but a page read **from its footer upwards**: rows stitched to the
  wrong cells, 16 of 86 line items lost and 8 invented, and 60% cell accuracy against ground
  truth. Every quarter turn is now rendered and read, and the one that reads best wins — on
  that document the upright turn scored 8.8× to 12.4× the alternative. A turn has to read
  decisively better (1.5×) than leaving the page alone, so a nearly blank page that scored 234
  upright against 297 upside-down is left where it is. With this, the same document reads at
  **95.8%** and its line items sum exactly to the printed invoice total.

  Clean print is the awkward case: on a synthetic page of invoice rows the two directions
  scored 1711 and 1728 — a 1% difference, which is no evidence. `OrientationDecision` now
  carries that margin, so a direction the probe cannot tell apart is **marked ambiguous**
  instead of being presented as a finding, and the PDF ingest settles such a page from the
  other pages of the same document that were decisive **on the same axis** — a stack goes
  through a scanner the same way round. A page with no confident peer keeps its own best
  reading and stays marked, because inventing agreement would hide the one case a caller
  needs to see.

  Cost: four probe renders at 72 DPI per page instead of two — measured at 2.1 s per page
  against roughly three minutes of model time for the same page.

## [0.8.2] — 2026-09-10

A caller can finally bound how long a model may talk.

### Added

- **`ExtractionOptions.maximumResponseTokens`, passed through to the model.** The generation
  seam sent only `temperature`, so nothing a caller could set would stop a model that will not
  stop: a repair-prone page generates until the request times out. Measured downstream, one
  twelve-column page on a local 14B model was still generating after fifteen minutes and a
  six-page run never finished — on an unattended machine that is a queue wedged behind one
  document. `nil` keeps every backend's own default, so existing behaviour is unchanged.

### Changed

- **The generation seam takes `GenerationSettings` instead of a bare `temperature`.** This is
  the second sampling knob; threading each new one through the `package` protocol and all six
  conformances is how a seam becomes hard to extend. `ExtractionOptions.resolvedGeneration(session:)`
  resolves temperature and the cap together, so every path — single, chunked, repair and
  streaming — sends the same thing. `resolvedTemperature(session:)` is unchanged for callers
  that only need the number.

## [0.8.1] — 2026-09-09

### Fixed

- **`positionedBlockCount` is derived, not stored.** The 0.8.0 initializer took the count as
  its own parameter while `positionedBlocks` defaulted to empty, for source compatibility —
  so a caller using the old signature produced a nonzero count beside an empty array,
  contradicting the equality documented one line above it. The count is now computed from
  the blocks and the initializer requires them, making the invariant structural instead of
  promised. Source-breaking only for code constructing `DocumentInspection` by hand.
  Reported by external review.


## [0.8.0] — 2026-09-09

Provenance you can check without running an extraction — and it now exists for images.

### Added

- **`inspect` publishes the positioned blocks, not just a count.** `DocumentInspection`
  gains `positionedBlocks: [PositionedBlock]` — text, page, and a normalised top-left box,
  the same convention as `FieldProvenance`. Previously only `positionedBlockCount` was
  exposed, so a caller could not verify or draw per-page provenance without paying for a
  full extraction. `PositionedBlock` is a narrow new type rather than making the internal
  `ExtractedDocument` public; `positionedBlockCount` stays as its own field so metrics-only
  callers can report a count without holding document text.

### Fixed

- **Image sources had no provenance at all.** `OCRAdapter.recognize` defaulted `pageIndex`
  to `nil` and the ingest path never passed one for images, so image blocks carried boxes
  but no page. Provenance requires both, so every image source silently produced none
  despite Vision returning geometry — `fixtures/receipt.png` yields **18 positioned blocks
  and reported no provenance**. Images are page `0`, which is the convention
  `FieldProvenance` already documents.

  The existing OCR coordinate test passed `pageIndex: 0` explicitly, exercising a parameter
  production never used, which is why this stayed invisible. The new tests go through the
  public `Extract.inspect` / `Extract.detailed` and were verified to fail against the old
  default.

  Worth knowing when writing grounding tests: linearisation injects page separators into
  `fullText`, so a value matched against those is grounded `verbatim` with nowhere to point.
  Draw expected values from `positionedBlocks`, not from `fullText`.


## [0.7.2] — 2026-09-09

Fixes the deadlock listed as a known issue in 0.7.1.

### Fixed

- **Concurrent extraction no longer deadlocks.** PDFKit rasterisation and
  `VNImageRequestHandler.perform` are synchronous, and the ingest path called them straight
  from `async` code. That parks a cooperative-pool thread for the whole operation, and the
  pool holds about one thread per core — so enough concurrent extractions park every thread
  and nothing is left to run the work that would release them. Measured on a 15-core
  machine: 8 concurrent OCR extractions finished in 1.3s, **16 never finished**.

  Moving the blocking section off the pool exposed a second limit: Vision dispatches
  synchronously onto its own capacity-limited queue (`VNControlledCapacityTasksQueue`) and
  oversubscribing that wedges just as hard — **64 hung**. Blocking ingest work now runs on
  a queue bounded to `activeProcessorCount`. That bound is not a tuning constant picked by
  feel: OCR is CPU-bound, so more in-flight requests than cores buys no throughput and only
  starves Vision. 64 and 256 concurrent extractions now finish in 7.8s and 30.7s.

  A lock around PDFKit and a lock around Vision were both tried first and neither helps —
  they move where the blocking happens without taking it off the cooperative pool.

  CI is back to plain `swift test`: the `--no-parallel` stopgap from 0.7.1 is no longer
  needed, and the full suite now completes in parallel in 6.9s. Before this it hung forever,
  which is why the 0.7.0 Build & Test job was cancelled on timeout and that release went out
  unverified.


## [0.7.1] — 2026-09-09

Rasterised PDF pages were mirrored. **Do not use 0.7.0 (or 0.6.0) for scanned PDFs.**

### Fixed

- **Rasterised PDF pages are no longer mirrored.** `PDFKitRenderer` translated by the
  bitmap height and negated y before drawing — the recipe for a flipped UIKit/AppKit
  context. A `CGBitmapContext` and PDF user space are both y-up and `makeImage()` already
  accounts for row order, so the transform mirrored every page. Vision read a probe page
  back as `380Я9 ИОІТАТИЗІЯО` instead of `ORIENTATION PROBE`.

  The same flip was in `OCRAdapter` as far back as 0.6.0, so **every OCR'd PDF page has
  been mirrored for two releases** — anything that fell back to OCR (scans, garbled text
  layers) returned garbage. The typed and dynamic extraction paths on documents with a
  clean text layer were unaffected.

  The suite stayed green because the mixed-PDF fixture mirrored its own scanned page
  before writing it into the PDF: two mirrors cancelled, so the assertion passed on
  synthetic input while real scans came out backwards. The fixture now draws straight, and
  `RasterOrientationTests` renders a known line, runs Vision, and asserts both the text and
  where the line sits — the three existing rasteriser tests assert only pixel dimensions,
  which a flip and a mirror both preserve.

### Known issues

- **Concurrent extraction of PDFs that need OCR can deadlock.** The ingest path calls
  Vision synchronously from `async` code, so parallel callers block Swift's cooperative
  thread pool and exhaust Vision's capacity-limited internal queue. CI now runs
  `swift test --no-parallel` for the same reason; the 0.7.0 Build & Test job was cancelled
  on timeout, which is why that release went out unverified. Locks on PDFKit and on Vision
  do not help — the blocking is on the cooperative pool itself. The fix needs an async seam
  for the non-`Sendable` `CGImage` / `PDFPage` work and is the next piece of work.


## [0.7.0] — 2026-09-08

Runtime schemas, and PDF ingest that does not trust a bad text layer.

The typed `@Extractable` path is unchanged. Callers that only have a field list at
run time pass an `ExtractionSchema` and get `JSONValue`. PDF pages with a garbled
OCR text layer are re-read at 300 DPI with `/Rotate` and scan orientation applied.
OCR and PDF rasterisation sit behind protocols so a later Linux build can inject
other engines without forking the loop.

### Added

- **Dynamic schema API.** `Extract.from` / `detailed` / `stream` now accept a runtime
  `ExtractionSchema` and return `JSONValue` instead of a compile-time `@Extractable`
  type. Lenient coercion (decimals, dates, bools, enums) walks the schema with the
  same parsers the macro uses. Optional `invariants: (JSONValue) throws -> Void`
  is the dynamic equivalent of `validateInvariants()`. Grounding still runs against
  that schema. Existing typed `Extract.from<T: Extractable>` is unchanged.

- **PDF ingest quality and orientation.** Per-page text-layer quality gate
  (`TextLayerPolicy.auto`, threshold 0.85) OCRs garbled layers instead of trusting
  character count. Rasterisation honours `/Rotate`, defaults to 300 DPI (cap 400),
  and auto-orients scans (0°/90° axis score, 180° from character x-order).
  Configure via `ExtractionOptions.textLayerPolicy`, `rasterDPI`, `autoOrient`.

- **Ingest engine protocols.** `OCRRecognizing` (default `VisionOCR`) and
  `PDFRendering` (default `PDFKitRenderer`) are public. Pass them through
  `IngestContext` on `Extract.from` / `detailed` / `stream` / `inspect`. No new
  engines yet — this is the injection seam for tests and later Tesseract/PDFium.

## [0.6.0] — 2026-08-24

Stop throwing away extractions that were good enough.

One opt-in feature and one recorded failure. The feature lets a caller keep a decoded
value whose cross-field invariants could not be reconciled, with the violations listed
instead of an exception — measured to recover **9 of 23** documents on the Factur-X
corpus. The failure is an optimisation proposed on the strength of that measurement,
implemented, measured, and dropped because it never fires.

### Added

- **Opt-in invariant policy (`InvariantPolicy`).** `validateInvariants()` still couples the fields
  it names — that is the point of the check — but the caller can now say what should happen when
  retries cannot reconcile them. Default `ExtractionOptions.invariantPolicy` is `.strict`: repair,
  then throw `ExtractionError.validationFailed`. Same value, same error, same attempt count as
  0.5.0. Opt into `.reportViolations` and `Extract.detailed` / `Extract.stream` return the last
  decoded value with the remaining `InvariantIssue`s on `ExtractionResult.invariantViolations`
  (the existing field-addressable type; not a parallel representation). The repair loop still
  runs the same number of attempts; only exhaustion changes.

  `Extract.from` still throws under either policy. It returns a bare `T` with nowhere to attach
  the issues, and handing one back silently would make the documented guarantee — *if you received
  a value, those invariants held* — a lie. The doc comment, README, and `DECISIONS.md` spell that
  out.

  Harness: the existing `invariant=` key grows a third value rather than a second switch.
  `true` / `false` keep their meaning; `invariant=report` turns the check on and uses
  `.reportViolations`, so an A/B can compare the gate against a scored extract on the same
  documents.

### Documented

- **Stopping the repair loop at a byte-identical fixed point — never fires.** The
  invariant measurement showed repair retries costing 47% wall clock (116s → 171s on 30
  Factur-X documents, Qwen2.5-7B-4bit, `temperature = 0`) while producing *identical field
  scores* to the invariant-off run. The inference: the model reaches a fixed point, since
  told the line items do not sum to the total it re-emits the same numbers. So the provable
  version was implemented — if an attempt reproduces the previous attempt's raw output at
  temperature 0, the next prompt would be identical and a deterministic model cannot
  differ.

  On the same 30 documents, **zero files got faster** (169s → 167s, noise). The inference
  was wrong: identical *field scores* are not identical *raw output*. The model varies
  formatting, ordering, and fields no metric scores while the scored values land the same,
  so a byte-identical fixed point never occurs.

  Not shipped. The costs were real where the benefit was not — a source-breaking fourth
  associated value on `ExtractionError.validationFailed`, a changed repair prompt, and
  eleven tests. Comparing *decoded values* instead would fire, but that is a heuristic
  rather than a proof, and this project spends its effort removing arbitrary decision rules.
  The transferable conclusion is that **the repair loop cannot fix arithmetic** — the lever
  is not stopping more cleverly, it is not asking the model to do arithmetic at all. Details
  in `DECISIONS.md`.

## [0.5.0] — 2026-08-10

Streaming partial results, and two changes to how this project reports its own numbers.

The feature is `Extract.stream`. The theme underneath it is the same one as 0.4.0 — say
what is actually known, and when. A partial result withholds half-written values; the
accuracy report stops hiding extractions that failed outright; and a direction we
investigated at length is recorded as a negative about the *engine* rather than about the
idea, because those are not the same claim.

### Added

- **Streaming partials for `@Extractable` (`Extract.stream`).** One
  `AsyncThrowingStream<ExtractionUpdate<T>, Error>` whose terminal element is `.final`
  carrying the same `ExtractionResult<T>` that `detailed` returns, so a caller never needs
  a second call.

  ```swift
  for try await update in Extract.stream(from: pdfURL, as: Receipt.self, using: session) {
      switch update {
      case .partial(let p):   // Receipt.Partial — every field optional
      case .final(let r):     // ExtractionResult<Receipt>
      }
  }
  ```

  **A partial never shows a value that a later snapshot contradicts within the same
  token.** While the model is writing `473.00`, the caller does not see `47` — a wrong
  total on screen is worse than an empty field. A scalar surfaces only once its JSON token
  is provably complete: closing quote for strings, a delimiter after a number, the full
  keyword for `true`/`false`/`null`. This trades latency for truthfulness on purpose.
  Pinned as a table so the boundary is visible in one place:

  | Buffer | Snapshot |
  | --- | --- |
  | `{"total":473` | `{}` |
  | `{"total":473.00` | `{}` |
  | `{"total":473.00}` | `{"total":473.00}` |
  | `{"name":"Ada","total":47` | `{"name":"Ada"}` |
  | `{"lineItems":[{"sku":"A","qty":1` | `{"lineItems":[]}` |
  | `{"lineItems":[{"sku":"A","qty":1}` | `{"lineItems":[{"sku":"A","qty":1}]}` |

  Arrays grow element by element as each element completes.

  Limits, stated rather than papered over: **chunked documents emit no `.partial`**, only
  `.final`, because per-chunk snapshots are incoherent before the deterministic merge;
  **signals, provenance, grounding and tables attach to `.final` only** — a partial is a
  UI preview, not an evidenced result; and **repair retries are not streamed** — partials
  come from the first attempt, and the stream still ends with `.final` or throws exactly
  as `detailed` does.

  Additive throughout: `Extractable` gains `associatedtype Partial: Decodable & Sendable =
  Self`, so hand-written conformances keep compiling, and the macro generates a real
  `Partial` (nested extractables use *their* `Partial`, arrays become arrays of the element
  partial). The package-internal generation seam gains a streaming method whose default
  implementation calls the existing one once, so `MockLanguageModel` and every existing
  test conformance are untouched.

- **Hard extraction failures are visible in harness accuracy.** A failed extraction used to
  contribute *nothing* to the denominator — so a run where every file failed printed
  `0.0% (0/0)`, which reads as "very low accuracy" but means "nothing was scored at all",
  and a run where half the files failed silently reported the accuracy of the survivors.
  Both mislead in the same direction. Hard failures are now counted, shown as a share, and
  listed with their errors, and a **failure-inclusive accuracy** scores every
  ground-truth-bearing field on a failed file as incorrect.

  The existing `overallAccuracy` / `presentAccuracy` keep their definition, because the
  numbers published for 0.3.0 and 0.4.0 were computed with it and silently changing what
  those names mean would make this project's own history incomparable. Every row in the
  report now states which definition it uses. In compare reports, a field the baseline got
  right and the other arm never produced was previously an invisible Δ 0; it is now a
  visible −1.

- **Run-level switch for the harness arithmetic invariant** (`invariant=true|false` on a
  compare arm, `--invariant` on the accuracy path; default unchanged). The
  sum-equals-total check rejects nearly every extraction from a small model — measured on
  Factur-X, 6 of 6 files ended in `validationFailed` and the report scored nothing — which
  makes an A/B measure the gate instead of the extractor. The mode is always printed in the
  report label.

- **Per-file progress on stderr during harness runs** (`[arm i/n] path (elapsed s)`).
  Model-backed runs print nothing until the end, which makes a slow run indistinguishable
  from a hung one; one corpus run here was left going for seven hours before that became
  clear. Reports stay metrics-only — progress never goes into them.

### Documented

- **Guided (constrained) JSON generation, recorded as a measured negative about the
  engine.** AnyLanguageModel 0.8.0 does implement token-level constrained JSON, but
  `respond(to:schema:)` discards a runtime schema, so it is unreachable for schemas built
  at runtime. We patched around that and measured on 30 Factur-X documents. Four readings
  — −41.4, −44.3, −83.8 (7B guided at **0.0%**) and −67.2 pp — were each an artifact of a
  distinct defect in the generator, not a property of constrained decoding: optional
  properties chosen by a hash of the field *name*; array length derived from the token
  budget; `{}` being schema-valid when nothing is required; and the decimal point missing
  from the number mask, so `473.00` became `4.73e+31`.

  So the honest statement is that **the engine is not usable for extraction**, and the
  original question — whether constrained decoding helps a small model — is still
  unanswered. Recording the stronger-sounding claim would close a promising direction on a
  false basis. `DECISIONS.md` keeps the fingerprints that separated artifact from result,
  since those transfer: a field at exactly −100 pp across all documents is never being
  emitted; a guided arm running *faster* than the unconstrained one is terminating early;
  numbers working while strings collapse points at branch selection, not capability. Four
  of the five defects are fixed with tests in `Tools/EvalHarness/experiments/`, intended
  for upstream.

## [0.4.0] — 2026-08-08

Measurement, provenance, and a merge that no longer asks a model to do arithmetic.

The theme is verifiability. The evaluation harness moves into the repository, so the
numbers in these notes can be reproduced rather than trusted. Per-field provenance says
*where* on the page each value came from, so a human can check a result instead of
re-reading the document. And chunked extraction merges deterministically.

Two design rules of mine were measured and thrown out along the way, and the most
useful finding is about a feature shipped in 0.2.0 — see the invariant note under
**Changed**. Where something did not improve, it says so.

### Changed

- **Deterministic chunk merge (no LLM merge pass).** Multi-chunk runs still extract each
  partial with the model, then merge raw JSON trees structurally: objects key-wise;
  arrays concatenate, drop entries whose text is unsupported by the full document
  (verbatim/normalized match or ≥50% significant-token coverage), then equality de-dupe
  (string trim + structural equality — not soft description match); scalars take the
  sole / agreeing value. Disagreeing scalars are arbitrated by **grounding rank against
  the full document** (`verbatim` > `normalized` > ungrounded) — same source text as
  public field signals. Only equal ranks keep the first occurrence and record a
  ``MergeConflict`` on ``ExtractionSignals/mergeConflicts`` (path + competing compact
  JSON values; no confidence score). Short 1–2 digit integers are treated as ungrounded
  for this ranking only (they match free text too freely); distinctive numerics need
  ≥3 digits or a decimal separator. Root `null` / non-object partials contribute nothing
  instead of failing the run. The lenient decoder, invariant check, and repair loop still
  run once on the merged tree (repair uses the full document). Table-to-chunk assignment
  uses **cell-text containment** (drops the page-index broadcast and the “attach all
  tables to chunk 0” fallback). Hard-splits prefer line boundaries, then whitespace,
  within a window so tokens are not cut mid-word when avoidable. Docs:
  [API](docs/API.md#chunk-merge-deterministic), README limitations.

  Measured on 75 Factur-X invoices, Qwen2.5 7B 4-bit, `temperature = 0`, chunking forced
  with a 400-character budget:

  | | single pass | LLM merge | deterministic |
  | --- | ---: | ---: | ---: |
  | invoice number | 98.7% | 26.5% | **97.3%** |
  | issue date | 93.2% | 32.8% | **91.8%** |
  | grand total | 96.0% | 45.6% | 18.9% |
  | duplicate line descriptions | 2 | 25 | **14** |
  | hard failures | 0 | 7 | **0** |

  Stated plainly because it is the part that matters: **chunking costs real accuracy and
  no merge rule recovers it.** Totals collapse because no single chunk holds both the line
  items and the totals block, and a merge can only choose among what the partials produced.
  Two rules were measured and discarded on the way here — "keep the first occurrence" is
  deterministic but reliably wrong, since totals print at the end and the first chunk's
  guess wins; grounding as arbiter fails too, because the dominant error is a wrong number
  that genuinely appears in the document (a line amount used as a total). Avoid chunking
  when the document fits.

- **Documented what an invariant costs.** `validateInvariants()` couples the fields it
  names, so the least reliable one decides the fate of all of them — and the README only
  told the flattering half of that ("if you got a value, the invariants held"). Measured
  with the documented sum-equals-total check on the same 75 invoices: on **chunked** runs
  it roughly doubles correct totals (18.9% → 38.7%), because the total is what goes wrong
  there. On **single-pass** runs it makes matters worse in absolute terms — grand total
  96.0% → 61.3%, with 24 outright failures where there had been none — because a correct
  total is discarded whenever the line items come back messy. The check is behaving
  exactly as designed; the cost is that a usable extract dies with it. No behaviour change,
  only honest documentation: couple fields of comparable reliability, expect extra
  attempts, and decide deliberately whether a partial answer beats no answer.

### Added

- **Per-field provenance** on `FieldSignal.provenance` (`FieldProvenance`: page index +
  bounding box). Extends the existing grounding row so each leaf answers both *was it
  found* and *where* — no parallel array to zip. Geometry is resolved per positioned
  block (and prefers a reconstructed **table-cell** rect when the value matches a cell).
  Multi-block values on one page use the axis-aligned **union**; cross-page values report
  the **first page only** (a single `CGRect` cannot span pages). `reformatted` / `absent`
  leaves and sources without boxes carry `nil` provenance rather than a guess. Coordinate
  convention (PDF text layer and Vision OCR): **top-left origin, y down, normalised
  `0…1`, per page** — documented on `FieldProvenance` and in [API](docs/API.md). Debug
  PNGs (test / harness helpers only, not public library API) can overlay boxes on
  `fixtures/invoice.pdf` and `fixtures/receipt.png`. Docs: README trust section,
  [API signals](docs/API.md#extraction-signals-grounding).

- **Evaluation harness** (`Tools/EvalHarness/`). Separate SPM package (not linked
  from the root package) that path-depends on `Extract` so library consumers never
  pull measurement code into their graph. Modes: **survey** (ingest timing, char
  counts, OCR fallback, table shape/density, line-item-shaped share), **accuracy**
  (Factur-X / ZUGFeRD EN16931 CII ground truth via `mutool extract`, pairing guard,
  overall + present-in-text field accuracy), **A/B compare** (named configs only),
  and **anchors** (named documents with required properties — the defence against
  aggregate metrics improving while tables fragment). Default backend is the
  deterministic mock; MLX is opt-in via package trait and fails loudly rather than
  falling back to mock. Corpus path from `--corpus` / `EXTRACT_EVAL_CORPUS` (never
  committed); reports are metrics-only unless `--include-content`. Seed anchors
  cover `fixtures/invoice.pdf` and `fixtures/receipt.png`; corpus anchors skip
  cleanly when the corpus is absent. Public `Extract.inspect` + `DocumentInspection`
  expose ingestion metrics and geometric tables without a model call (minimal
  surface for the harness). CI runs survey + accuracy over `fixtures/` with mock
  and anchors. See [`Tools/EvalHarness/README.md`](Tools/EvalHarness/README.md).

## [0.3.0] — 2026-07-30

Structural tables: documents are no longer flattened before the model sees them.
Everything here was tuned against a 314-file corpus of real invoices and then
measured for accuracy against 76 Factur-X documents with embedded EN16931 ground
truth, rather than against intuition. Two of those measurements changed the design
and one stopped a change from shipping — details inline.

### Fixed

- **Trailing-minus accounting notation in `LenientDecoding.parseDecimal`.** SAP /
  German invoice amounts print the sign after the digits (`"1,12 -"`, `"12-"`), and
  a real corpus document does exactly that. Those forms now decode as negatives
  (−1.12, −12) instead of being rejected. Optional whitespace before the sign is
  allowed; a trailing `+` is accepted as an explicit positive. Two-sign forms
  (`-12-`, `12--`, `+12-`, parenthesised-plus-trailing) stay rejected, as do the
  existing multi-dot / multi-sign / junk-exponent hardenings, pinned as a table so
  the boundary is visible in one place. Parenthesised negatives and the scientific
  path are unchanged.

### Added

- **Structural tables surface to the model and callers (stage 2).** Detected tables
  from geometric reconstruction are returned on `ExtractionResult.tables` and may be
  appended to the extraction prompt as a labelled Markdown section (linear document
  text is left unchanged — additive, not a substitute). When no tables are found or
  `tableDetection` is `.off`, the prompt is byte-identical to the pre-feature shape.
  Chunked runs assign whole tables by page (never a half table); if page filtering
  would drop every table, the full set is attached to the first chunk. Docs:
  [API](docs/API.md), [Examples](docs/Examples.md), [README limitations](README.md).

### Changed

- **Schema-gated table prompt injection under `.automatic`.** Always appending
  detected tables to the prompt hurt header-field accuracy on types without
  collections (measured −11.4 pp header accuracy on 76 invoices) while helping
  line-item structure when the schema has arrays. `.automatic` still runs geometric
  detection and always exposes grids on `result.tables`; the prompt section is
  included only when the target `extractionSchema` contains a collection (array)
  anywhere, including nested. Header-only types get a prompt byte-identical to
  `.off`. No new enum case; callers who need grids without line items still use
  `result.tables`.

  Measured on 76 Factur-X invoices with embedded EN16931 ground truth, same local
  MLX model per run, `temperature = 0`, tables `.automatic` vs `.off`:

  | | Qwen2.5 1.5B 4-bit | Qwen2.5 7B 4-bit |
  | --- | ---: | ---: |
  | header accuracy, tables off | 62.7% | 95.2% |
  | header accuracy, tables on | 51.3% | 95.8% |
  | Δ on the files where tables were injected | **−11.4 pp** | **+0.8 pp** |
  | Δ line description | −1.0 pp | **+7.1 pp** |

  So the distraction is a **small-model artefact, not a property of the approach**:
  at 7B the table section no longer costs header accuracy and clearly helps line
  descriptions. Schema gating is kept because it is exactly right for weak models
  and for header-only schemas, and costs a strong model nothing. On header-only
  types the two arms produced **byte-identical extractions on all 76 documents** —
  only the reported `tables` count differs, which is the intended behaviour.
- **Table detection precision against real invoices.** `TableDetector` now splits
  multi-column regions on large vertical gaps (line items vs totals), bridges short
  single-column description lines under items, keeps only “spine” rows (numeric /
  header-like) when clustering columns, drops sparse and all-empty columns, and
  requires fill density ≥ 0.55 before emission. On a 314-file invoice corpus this
  raised median density from ~0.71 to 1.0, cut `pdf/` average tables/file from 3.4
  to 1.8, and eliminated all-empty columns, while preserving line-item recall on
  Coolblue, Sammy Maystone, `fixtures/invoice.pdf`, and `fixtures/receipt.png`.
  Unit tests cover a Coolblue-style merged-region layout and an empty-column case.
- **Recursive XY-cut (horizontal column bands).** Before row grouping, the detector
  splits a page on a vertical whitespace corridor — the largest mid-X gap between
  blocks — when the gap is ≥ 0.06, ≥ 1.25× each band’s internal mid-X structure,
  both bands have ≥ 2 multi-column rows, and their Y-ranges overlap (≥ 25% of the
  shorter band). Each band then runs the existing vertical region split. This
  recovers side-by-side documents that previously merged into one sparse mega-grid
  (or density-rejected to zero), e.g. `hard/invoice_table_detect_img1.jpg`, without
  bisecting single-document line-item tables (Coolblue, Sammy). Unit test covers two
  independent 3-column grids separated by a wide corridor.
- **XY-cut corridor vs table-gutter discrimination.** Width alone cannot tell a
  vertical region boundary from a table’s inter-column gutter, so pure XY-cut
  shattered genuine line-item grids (e.g. Kostenrechnung `4×6` → six half-width
  fragments; Hetzner `8×4` → `8×2`/`4×2`/`11×2`). A candidate corridor is now kept
  only when multi-column row baselines across the gap largely fail to align: the cut
  is refused when the shorter multi-col side’s mid-Y match is ≥ 0.80 (strong
  co-tabular signal, even if one side has extra chrome rows) or when both directed
  matches are ≥ 0.50 (balanced shared grid). Side-by-side documents with unrelated
  line positions still split (`hard/invoice_table_detect_img1.jpg` → `4×4` + `6×5`).
  On the 90-file `pdf/` set, line-item-shaped grids (rows ≥ 3, cols 3–6, density
  ≥ 0.80) recover to 36/90 (40%) from 32/90 under pure XY-cut, matching the
  pre-horizontal-cut tightening rate, while median density stays 1.0, p90 columns
  5, and `pdf/` avg tables/file 1.79. Unit test pins a dense 6-column grid staying
  one table against two misaligned 3-column grids staying two.

## [0.2.0] — 2026-07-29

Everything in this release was reviewed twice by an independent model and attacked
by property-based and adversarial tests before tagging. That process found a
process-killing trap, a hang, several silent numeric coercions, and two guarantees
the documentation stated but the code did not keep — none of which the
example-based suite or ThreadSanitizer had caught. Details under **Fixed**.

### Added

- **Cross-field invariants wired into the repair loop.** Callers override
  `Extractable.validateInvariants()` (default no-op — existing types and macro
  conformances compile unchanged) and throw `InvariantValidationError` with
  field-addressable `InvariantIssue`s. Violations are formatted like decode errors,
  retried on both the single-chunk and chunk-merge paths, and surface as
  `ExtractionError.validationFailed` after retries are exhausted. Money comparisons
  use `Extract.isApproximatelyEqual(_:to:tolerance:)` with an explicit default of
  `Extract.defaultMoneyTolerance` (`0.01`) so legitimate receipt rounding does not
  thrash the model. Docs:
  [API](docs/API.md#cross-field-invariants),
  [Examples](docs/Examples.md#9-cross-field-invariants-repair-loop).
- **ICAO 9303 MRZ parser** (`MRZParser`) for TD1 / TD2 / TD3, verifying every check
  digit including the composite. A failed digit does **not** throw: the structure
  still parses and per-field results come back in `MRZCheckResult`, because a
  document with one bad digit is worth surfacing and those flags are the trust
  signal. `findAndParse(in:)` locates an MRZ inside a page of OCR text.
  `MRZResult.crossCheck(against:)` compares MRZ fields with values from any other
  source, keyed by a typed `MRZField`; the caller supplies the mapping, so the
  library stays domain-agnostic. For these fields the result is arithmetic rather
  than model inference. Docs: [Examples](docs/Examples.md).
- **Per-field grounding signals** (`ExtractionResult.signals`). For each leaf,
  whether that value was found in the source text — `verbatim`, `normalized`,
  `reformatted` or `absent` — plus `attempts` and `chunksUsed`. Deliberately **not**
  a confidence score: nothing behind it is calibrated, and a single number invites
  auto-accept thresholding. Known and documented limit: `absent` only fires for
  string leaves, because small integers (`quantity: 2`) match spuriously against
  arbitrary text — cross-field invariants, not grounding, are what catch a
  confidently wrong number. Docs: [API](docs/API.md).
- **Identity-document recognition as a first-class product path.**
  - Published example schema [`Examples/schemas/IdentityDocument.swift`](Examples/schemas/IdentityDocument.swift) with field `@Guide`s for document type, full name, document number, date of birth, expiry/issue dates, nationality, issuing authority, optional sex/gender and address.
  - Synthetic offline fixture [`fixtures/identity_document.txt`](fixtures/identity_document.txt) (no real PII).
  - CLI support: `--type IdentityDocument` / `--schema Examples/schemas/IdentityDocument.swift` with deterministic `--mock` defaults.
  - Cookbook recipe and privacy guidance in [`docs/Examples.md`](docs/Examples.md); README links the ID path as a primary use case.
  - Offline unit tests driving shipped `Extract.from` + `ExtractionSession.mock` for the identity schema.

### Fixed

- **Pre-release review hardenings (numeric parsing, invariants, MRZ, signals):**
  - Scientific decimals bound the exponent to the defensible `Decimal` range
    (`±127`), reject non-finite results, and never trap on `Int.min` negation or
    hang on unbounded multiplications (`1e1000000000`).
  - Scientific mantissas normalise locale-aware separators (so `1,5e3` under
    `de_DE` is `1500`, not `15000`) and validate the original token instead of
    deleting interior characters (`1eUSD3` is rejected).
  - Parenthesised scientific values that already carry a minus (`(-1e3)`) stay
    negative instead of double-negating to a positive amount.
  - Same-separator grouping+decimal forms (`1.234.56`, `1,234,56`) are rejected;
    no locale uses one mark for both roles.
  - Public `Extractable.decodeExtracted(from:)` now runs `validateInvariants()`
    so the documented "value implies invariants held" guarantee is true on every
    decode path, not only the extraction loop. The extraction loop uses an
    internal decode-only entry point and validates once, so each returned value
    is checked exactly once on every path.
  - MRZ expiry century resolution keeps both bounds of the documented
    `[ref−50, ref+50]` window (raw `99…` under a 2026 reference → 1999, not 2099).
  - MRZ cross-check / date parsing validates calendar components for bare
    `yyyy-MM-dd` **and** full ISO timestamps so impossible days like
    `2012-04-31` / `2012-04-31T00:00:00Z` cannot agree via
    `ISO8601DateFormatter` rollover.
  - `MRZParser.findAndParse` prefers checksum-valid candidates over earlier
    MRZ-alphabet noise, and windows any run longer than the target format so a
    two-line TD3 after a noise line inside a three-line run is still found.
  - Grounding signals emit an explicit `reformatted` row for nil optional fields
    (macro `encodeIfPresent` drops the key), keep numeric signs in both raw
    substring and skeleton matching so opposite-sign amounts are not labelled
    `verbatim`/`normalized`, and cache source normalisation once per `compute`
    call (was O(N×M) per leaf).
  - Money approximate-equality lives on `Extract` (`isApproximatelyEqual` +
    `defaultMoneyTolerance`) rather than as a public `Decimal` extension, avoiding
    Foundation-type surface collisions with helpers such as swift-numerics.
- ReceiptScanner's Xcode project now bundles its sample fixtures. XcodeGen has no `resources:` target key, so that block in `project.yml` was silently ignored and every "Try a sample" tap failed with *"Fixture … is missing from the app bundle."* The fixtures are declared under `sources:` with `buildPhase: resources` instead.

### Testing

- 106 tests, clean under ThreadSanitizer, ~80% line coverage on `Sources/Extract`.
  Beyond example-based tests: fuzzed lenient decoders against a fixed-seed adversarial
  corpus; MRZ property tests that generate structurally valid TD1/TD2/TD3 with an
  independent check-digit oracle, round-trip them, then assert single-character
  mutations never come back all-clear; a corpus of malformed model responses (fences,
  prose, truncation, duplicate keys, null-for-required, sci-notation, RTL, multi-MB
  blobs) asserting every input ends in a correct value or a thrown error; 64 concurrent
  extractions including a shared session; and one regression test per review finding.

### Documentation

- README opens with a **"general-purpose extractor, not a receipt scanner"** section: the document-agnostic pipeline, a table of use cases (receipts, invoices, identity documents, email, forms, tickets, contracts), and the privacy/scope caveats for ID handling.
- Documented **multilingual document support** (Unicode text, Vision multi-script OCR including Chinese and Arabic, multilingual LLMs) with locale guidance and English-first prompt caveats.
- Added [`docs/demo.gif`](docs/demo.gif) — the ReceiptScanner flow running a real on-device MLX extraction (Qwen2.5 1.5B, 4-bit) — replacing the README placeholder.

### Notes

- MRZ check digits **are** verified as of this release, and cross-field invariants are
  enforced. Neither makes this a KYC or identity-verification product: there is still
  no NFC/chip ePassport reading, no biometrics, no forgery or liveness detection, and
  no certification. Check digits catch transcription and OCR errors; invariants catch
  internally inconsistent documents. Everything outside those two is typed OCR + LLM
  field extraction, and should be treated as model output that needs review.
- Install product remains **`Extract`** (SPM); license remains **Apache-2.0**.
