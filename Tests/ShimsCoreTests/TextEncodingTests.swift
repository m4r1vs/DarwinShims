import Testing
@testable import ShimsCore

@Suite struct TextEncodingTests {
    @Test func addsUTF8OnlyWithoutALocale() {
        #expect(TextEncoding.missingLocale(in: ["PATH": "/bin"]) == "en_US.UTF-8")
        #expect(TextEncoding.missingLocale(in: ["LANG": ""]) == "en_US.UTF-8")
        for name in ["LC_ALL", "LC_CTYPE", "LANG"] {
            #expect(TextEncoding.missingLocale(in: [name: "de_DE.UTF-8"]) == nil)
        }
    }
}
