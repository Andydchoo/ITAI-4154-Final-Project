import Foundation
import Testing
@testable import JellyfinMusicCore

@Suite("Redactor")
struct RedactorTests {
    static let secret = "s3cr3t-T0ken"

    @Test(arguments: ["api_key", "ApiKey", "API_KEY", "apikey", "AccessToken", "token"])
    func redactsSecretQueryItems(name: String) throws {
        let url = try #require(URL(string: "https://music.example.com/Audio/1/stream?\(name)=\(Self.secret)&Static=true"))
        let redacted = Redactor.redact(url)
        #expect(!redacted.contains(Self.secret))
        #expect(redacted.contains("\(name)=REDACTED"))
        #expect(redacted.contains("Static=true"))
    }

    @Test func redactsPercentEncodedQueryName() throws {
        let url = try #require(URL(string: "https://music.example.com/x?api%5Fkey=\(Self.secret)"))
        #expect(!Redactor.redact(url).contains(Self.secret))
    }

    @Test func redactsPasswordInURLUserInfo() throws {
        let url = try #require(URL(string: "https://user:\(Self.secret)@music.example.com/"))
        #expect(!Redactor.redact(url).contains(Self.secret))
    }

    @Test(arguments: ["Authorization", "authorization", "X-Emby-Authorization", "X-Emby-Token",
                      "x-mediabrowser-token", "X-MEDIABROWSER-TOKEN"])
    func redactsSecretHeaders(name: String) {
        let headers = [name: "MediaBrowser Client=\"FinMusic\", Token=\"\(Self.secret)\"", "Accept": "application/json"]
        let redacted = Redactor.redact(headers: headers)
        #expect(redacted[name] == Redactor.placeholder)
        #expect(redacted["Accept"] == "application/json")
    }

    @Test(arguments: [
        #"MediaBrowser Client="FinMusic", Token="TOKEN", DeviceId="abc""#,
        #"MediaBrowser Client=FinMusic, Token=TOKEN, DeviceId=abc"#,
        #"emby token = "TOKEN""#,
    ])
    func redactsTokenFragments(template: String) {
        let text = template.replacingOccurrences(of: "TOKEN", with: Self.secret)
        let redacted = Redactor.redact(text)
        #expect(!redacted.contains(Self.secret))
        #expect(redacted.contains(#""REDACTED""#))
    }

    @Test func keepsNonSecretHeaderFields() {
        let redacted = Redactor.redact(#"MediaBrowser Client="FinMusic", Token="\#(Self.secret)", DeviceId="abc""#)
        #expect(redacted == #"MediaBrowser Client="FinMusic", Token="REDACTED", DeviceId="abc""#)
    }

    @Test(arguments: ["Authorization", "X-Emby-Authorization", "X-Emby-Token", "X-MediaBrowser-Token"])
    func redactsHeaderLinesInFreeText(name: String) {
        let dump = "GET /Users/Me HTTP/1.1\r\n\(name): \(Self.secret)\r\nAccept: */*"
        let redacted = Redactor.redact(dump)
        #expect(!redacted.contains(Self.secret))
        #expect(redacted.contains("Accept: */*"))
    }

    @Test(arguments: ["Pw", "pw", "Password", "CurrentPw", "NewPw", "CurrentPassword", "NewPassword",
                      "AccessToken", "accessToken", "api_key", "ApiKey", "Token"])
    func redactsJSONFields(key: String) {
        let body = Data(#"{"Username":"listener","\#(key)": "\#(Self.secret)","Other":1}"#.utf8)
        let redacted = Redactor.redact(body: body)
        #expect(!redacted.contains(Self.secret))
        #expect(redacted.contains(#""Username":"listener""#))
        #expect(redacted.contains(#""\#(key)": "REDACTED""#))
    }

    @Test func redactsJSONValueWithEscapedQuotes() {
        let redacted = Redactor.redact(#"{"Pw":"a\"b\#(Self.secret)"}"#)
        #expect(!redacted.contains(Self.secret))
        #expect(redacted == #"{"Pw":"REDACTED"}"#)
    }

    @Test(arguments: ["pw", "password", "api_key", "ApiKey"])
    func redactsFormFields(name: String) {
        let redacted = Redactor.redact("username=listener&\(name)=\(Self.secret)&x=1")
        #expect(!redacted.contains(Self.secret))
        #expect(redacted.contains("username=listener"))
        #expect(redacted.contains("x=1"))
    }

    @Test func leavesHarmlessTextAlone() {
        let text = "GET https://music.example.com/System/Info/Public -> 200"
        #expect(Redactor.redact(text) == text)
    }

    @Test func isIdempotent() {
        let once = Redactor.redact(#"Token="\#(Self.secret)" ?api_key=\#(Self.secret) {"Pw":"\#(Self.secret)"}"#)
        #expect(Redactor.redact(once) == once)
    }
}
