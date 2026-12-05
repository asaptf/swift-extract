import Extract
import Testing

@Extractable
struct GuideLiterals {
    @Guide("Say \"hi\", then a tab:\tand a backslash: \\") let escaped: String
    @Guide(#"Raw "quotes" and a \ stay"#) let raw: String
    @Guide(
        """
        First line
          indented second line
        """
    )
    let multiline: String
    @Guide("Unicode \u{00E9}t\u{00E9}, real é") let unicode: String?
}

/// A guide is the text the Swift literal means, not the characters that spell it in source:
/// the model reads `Say "hi"`, never `Say \"hi\"`.
@Suite("@Guide literals")
struct GuideLiteralTests {
    let properties = GuideLiterals.extractionSchema.properties

    @Test("an escape in a guide reaches the schema as the character it stands for")
    func escapes() {
        #expect(properties?["escaped"]?.description == "Say \"hi\", then a tab:\tand a backslash: \\")
    }

    @Test("a raw string guide reaches the schema as written")
    func rawString() {
        #expect(properties?["raw"]?.description == #"Raw "quotes" and a \ stay"#)
    }

    @Test("a multi-line guide loses its source indentation, as the literal does")
    func multiline() {
        #expect(properties?["multiline"]?.description == "First line\n  indented second line")
    }

    @Test("a unicode escape is the character it names")
    func unicode() {
        #expect(properties?["unicode"]?.description == "Unicode été, real é")
    }
}
