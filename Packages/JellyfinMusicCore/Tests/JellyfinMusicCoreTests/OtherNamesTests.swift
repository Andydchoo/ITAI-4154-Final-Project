import Foundation
import Testing
@testable import JellyfinMusicCore

/// Phase 32, R27-5: the Latin readings that make a name's other-names text. Made-up names.
/// Kana, Hangul, Cyrillic and Greek are read by rule; kanji by the Japanese tokenizer's
/// dictionary, so only a few very common words are asserted for them.
@Suite("Other names")
struct OtherNamesTests {
    @Test(arguments: [
        ("ほしぞら", "hoshizora hoshi zora"),  // hiragana the tokenizer splits: joined and in pieces
        ("ホシゾラ", "hoshizora hoshi zora"),  // katakana, the same
        ("さくらの うみ", "sakurano umi sakura no"),  // two words; the particle splits off the first
        ("ゆうやけ", "yuuyake yuyake"),  // and the short-vowel form
        ("하늘바다", "haneulbada"),  // Hangul: ICU's reading and the Revised Romanization agree
        ("푸른 밤", "puleun bam pureun"),  // ICU writes ㄹ "l", the Revised Romanization "r" before a vowel
        ("노래", "nolae norae"),
        ("바람", "balam baram"),
        ("Тихая Река", "tihaa reka tikhaya"),  // Cyrillic: the general conversion, then the English-style one
        ("Жук", "zuk zhuk"),
        ("Щука", "suka shchuka"),
        ("Їжак", "izak izhak"),  // a letter the English-style conversion leaves goes through the general one
        ("Любовь", "lubov lyubov"),  // ь becomes a modifier letter (ʹ), dropped from the reading
        ("Тень Объект", "ten obekt obyekt"),  // ʹ and ʺ (ъ)
        ("علم", "lm"),  // Arabic: ʿ dropped, every other letter kept
        ("עולם", "wlm"),  // Hebrew: ʻ dropped
        ("สวัสดี", "swasdi"),  // Thai: marks folded
        ("Γαλάζιο Φως", "galazio phos"),  // Greek, accents folded
    ])
    func scriptsReadByRule(_ name: String, _ expected: String) {
        #expect(OtherNames.text(names: [name]) == expected, "\(name)")
    }

    @Test func kanjiIsReadAsJapanese() {
        #expect(OtherNames.text(names: ["東京夜行"]) == "toukyouyakou toukyou yakou tokyoyako tokyo yako")
        let person = OtherNames.text(names: ["山田花子"]) ?? ""
        let words = person.split(separator: " ")
        #expect(words.contains("yamada") && words.contains("hanako"), "\(person)")
        #expect(!words.contains("shan") && !words.contains("tian"), "not the Chinese reading")
        #expect(OtherNames.text(names: ["北京の朝"]) == "pekinnoasa pekin no asa", "kanji and kana mixed")
    }

    @Test func latinNamesGetNothing() {
        let latin = OtherNames.text(names: ["Brá Hæðir", "Øster Vík", "Wasn't Here", "Œuvre Lente", "Ǆemal"], sortName: "brá hæðir")
        #expect(latin == nil)
        #expect(!OtherNames.needsReading("Brá Hæðir") && !OtherNames.needsReading("1999 (Live)"))
        let spelledOut = OtherNames.text(names: ["Brá Hæðir"], sortName: "Bra Haedir")
        #expect(spelledOut == "haedir", "a sort name that spells a letter out is a word the name lacks")
        #expect(OtherNames.needsReading("Москва") && OtherNames.needsReading("ー"))
    }

    @Test func emptyAndSymbolOnlyNamesGetNothing() {
        #expect(OtherNames.text(names: [""]) == nil)
        #expect(OtherNames.text(names: [nil, "♪♪ ★", "１２３", "…"]) == nil)
        #expect(OtherNames.text(names: []) == nil)
    }

    @Test func aMixedNameGetsReadingsOfItsOtherScriptOnly() {
        #expect(OtherNames.text(names: ["Neon 夜行"]) == "yakou yako", "neon is a word of the name already")
        #expect(OtherNames.text(names: ["Neon夜行"]) == "neonyakou neon yakou neonyako yako", "one word: joined and in pieces")
        #expect(OtherNames.text(names: ["Moon ほしぞら"]) == "hoshizora hoshi zora", "a Latin word gets no short form")
    }

    /// The script is decided word by word: a Cyrillic word next to kanji gets both of its
    /// spellings. A kanji-only word is Japanese, also next to kana, unless the name has Hangul
    /// (then, as before, `.toLatin`).
    @Test func aNameMixingScriptsIsReadWordByWord() {
        #expect(OtherNames.text(names: ["東京 Жук"]) == "toukyou zuk zhuk tokyo")
        #expect(OtherNames.text(names: ["ほしぞら 東京"]) == "hoshizora toukyou hoshi zora tokyo")
        #expect(OtherNames.text(names: ["하늘 東京"]) == "haneul dongjing dong jing")
    }

    @Test func aRowGetsTheReadingsOfAllItsNamesOnce() {
        let text = OtherNames.text(names: ["Harbor Lights", "Marlow Quince", "東京夜行", "東京夜行", nil])
        #expect(text == "toukyouyakou toukyou yakou tokyoyako tokyo yako")
        let reader = LatinReader()
        let again = ["ホシゾラ", "하늘바다", "ホシゾラ"].map { OtherNames.text(names: [$0], reader: reader) }
        #expect(again == ["hoshizora hoshi zora", "haneulbada", "hoshizora hoshi zora"], "one reader for a batch")
    }

    /// The Revised Romanization's letter table, syllable by syllable: every initial, a spread
    /// of medials and finals (ㄹ is "r" first, "l" last; a final cluster is its first sound).
    @Test(arguments: [
        ("객", "gaek"), ("꽃", "kkot"), ("년", "nyeon"), ("되", "doe"), ("뜻", "tteut"), ("랴", "rya"), ("뭘", "mwol"),
        ("빕", "bip"), ("뾰", "ppyo"), ("싀", "sui"), ("쌈", "ssam"), ("웅", "ung"), ("제", "je"), ("쨰", "jjyae"),
        ("츌", "chyul"), ("쾅", "kwang"), ("퉤", "twe"), ("폪", "pyep"), ("휳", "hwit"), ("닭", "dak"), ("랄", "ral"),
    ])
    func hangulSyllablesFollowTheRevisedRomanizationTable(_ syllable: String, _ expected: String) {
        #expect(OtherNames.revisedRomanization(syllable) == expected)
    }

    @Test func theRevisedRomanizationGoesLetterByLetter() {
        #expect(OtherNames.revisedRomanization("바람의 노래") == "baramui norae", "no hyphen between syllables")
        #expect(OtherNames.revisedRomanization("김") == "gim", "family names as the table writes them")
        #expect(OtherNames.revisedRomanization("한국어") == "hangukeo", "no sound changes: written hangugeo")
        #expect(OtherNames.revisedRomanization("ㅋ Neon 하늘") == "ㅋ Neon haneul", "only whole syllables")
    }

    /// A word of kana without kanji is joined by the kana rule (`.toLatin`); the tokenizer
    /// still gives the pieces.
    @Test func aKanaWordIsJoinedByTheKanaRule() {
        #expect(OtherNames.text(names: ["でぃすこ"]) == "disuko de i suko", "the tokenizer reads de|~i|suko")
        #expect(OtherNames.text(names: ["ヴァイオリン"]) == "vuaiorin vu aiorin", "both read ヴァ as vu~a")
        #expect(OtherNames.text(names: ["コーヒー"]) == "kohi", "the long-vowel mark folds to the short form")
    }

    @Test(arguments: [
        ("toukyou", "tokyo"), ("oosaka", "osaka"), ("chuu", "chu"), ("yuuhi", "yuhi"), ("gakkou", "gakko"),
        ("ouu", "ou"), ("sakura", "sakura"), ("aoi", "aoi"), ("ooo", "oo"),
    ])
    func longVowelsHaveAShortForm(_ word: String, _ short: String) {
        #expect(OtherNames.shortVowels(word) == short)
    }

    @Test func sortNameWordsTheNamesLackAreAdded() {
        #expect(OtherNames.text(names: ["Lumen"], sortName: "Lumen Orchestra Collective") == "orchestra collective")
        #expect(OtherNames.text(names: ["The Quiet Fold"], sortName: "quiet fold") == nil, "only words the name has")
        #expect(OtherNames.text(names: ["Song 2"], sortName: "song 0000000002") == nil, "padded numbers are left out")
        #expect(OtherNames.text(names: ["Harbor", "Marlow Quince"], sortName: "Marlow Harbor") == nil, "a word of another name")
        #expect(OtherNames.text(names: ["山田花子"], sortName: "Hanako Y") == "yamadahanako yamada hanako y")
        #expect(OtherNames.text(names: ["花子"], sortName: "ハナコ") == "hanako ハナコ", "a sort name in kana: its words and reading")
    }

    @Test func aliasesAreAddedWithTheirReadings() {
        #expect(OtherNames.text(names: ["Marlow Quince"], aliases: ["MQ", "マーロウ"]) == "mq マーロウ marou maro")
    }
}
