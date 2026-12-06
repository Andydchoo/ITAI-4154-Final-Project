@testable import JellyfinMusicCore
import Testing

/// Phase 32, R27-5: the Latin readings the package tests expect on macOS
/// (`OtherNamesTests`), on iOS, so a platform difference in Apple's text conversion or the
/// Japanese tokenizer shows up as a failing test. Made-up names.
@Suite("Other names on iOS")
struct OtherNamesDeviceTests {
    @Test(arguments: [
        ("ホシゾラ", "hoshizora hoshi zora"),
        ("さくらの うみ", "sakurano umi sakura no"),
        ("ゆうやけ", "yuuyake yuyake"),
        ("東京夜行", "toukyouyakou toukyou yakou tokyoyako tokyo yako"),
        ("北京の朝", "pekinnoasa pekin no asa"),
        ("하늘바다", "haneulbada"),
        ("노래", "nolae norae"),
        ("Тихая Река", "tihaa reka tikhaya"),
        ("Жук", "zuk zhuk"),
        ("Щука", "suka shchuka"),
        ("でぃすこ", "disuko de i suko"),
        ("Γαλάζιο Φως", "galazio phos"),
    ])
    func readingsMatchTheMac(_ name: String, _ expected: String) {
        #expect(OtherNames.text(names: [name]) == expected, "\(name)")
    }

    @Test func latinNamesGetNothing() {
        let latin = OtherNames.text(names: ["Brá Hæðir", "Øster Vík"], sortName: "brá hæðir")
        #expect(latin == nil)
    }
}
