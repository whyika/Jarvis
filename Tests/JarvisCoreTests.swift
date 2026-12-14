import XCTest

final class JarvisCoreTests: XCTestCase {
    private let decoder = JSONDecoder()

    func testModeMapping() {
        for mode in JarvisMode.allCases {
            XCTAssertEqual(JarvisMode(engine: mode.engine, mode: mode.mode), mode)
        }
        XCTAssertEqual(JarvisMode.gptChat.engine, .codex)
        XCTAssertEqual(JarvisMode.claudeCode.mode, .code)
    }

    func testDecodeSendResponse() throws {
        let json = """
        {"conversationId":"abc","jobId":"j1","conversation":{"id":"abc","title":"Привет","engine":"claude","mode":"code",
        "project":"site","createdAt":"2026-12-15T10:00:00Z","updatedAt":"2026-12-15T10:00:00Z","busy":true,"lastMessage":"Привет"}}
        """
        let r = try decoder.decode(SendResponse.self, from: Data(json.utf8))
        XCTAssertEqual(r.jobId, "j1")
        XCTAssertEqual(r.conversation.jarvisMode, .claudeCode)
        XCTAssertEqual(r.conversation.project, "site")
    }

    func testDecodeJobAndConversation() throws {
        let job = try decoder.decode(Job.self, from: Data("""
        {"id":"j1","conversationId":"abc","status":"done","reply":"Готово","error":null,"progress":["▶ ls"],"progressCount":1,
        "startedAt":"x","finishedAt":"y"}
        """.utf8))
        XCTAssertTrue(job.isFinished)
        XCTAssertEqual(job.reply, "Готово")

        let conv = try decoder.decode(Conversation.self, from: Data("""
        {"id":"abc","title":"t","engine":"codex","mode":"chat","project":null,"createdAt":"a","updatedAt":"b",
        "messages":[{"role":"user","text":"hi","at":"a","source":"watch"},{"role":"assistant","text":"yo","at":"b","jobId":"j1"}],
        "busy":false,"activeJobId":null}
        """.utf8))
        XCTAssertEqual(conv.messages.count, 2)
        XCTAssertTrue(conv.messages[0].isUser)
    }

    func testSpeakableStripsMarkdownAndCode() {
        let text = "**Готово!** Изменил `index.html`.\n```js\nconsole.log(1)\n```\nПроверь [сайт](https://x.y)."
        let s = SpeechOutput.speakable(text)
        XCTAssertFalse(s.contains("**"))
        XCTAssertFalse(s.contains("console.log"))
        XCTAssertTrue(s.contains("сайт"))
        XCTAssertFalse(s.contains("https://"))
    }

    func testSpeakableLimit() {
        let long = String(repeating: "Это предложение. ", count: 100)
        XCTAssertLessThanOrEqual(SpeechOutput.speakable(long, limit: 100).count, 101)
    }

    func testLanguageDetection() {
        XCTAssertEqual(SpeechOutput.language(for: "Привет, как дела?"), "ru-RU")
        XCTAssertEqual(SpeechOutput.language(for: "Hello there"), "en-US")
        XCTAssertEqual(SpeechOutput.language(for: "Привіт, як справи? Їжа"), "uk-UA")
    }
}
