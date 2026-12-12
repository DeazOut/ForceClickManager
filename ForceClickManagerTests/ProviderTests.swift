import XCTest

final class ProviderTests: XCTestCase {
    func testOllamaUsesOnlyLoopback() {
        let c = OllamaClient(port: 11434, model: "qwen3:4b")
        XCTAssertEqual(c.base.host, "127.0.0.1")
        XCTAssertEqual(c.base.scheme, "http")
    }

    func testOllamaNotRunningGivesClearError() async {
        // Порт 9 (discard) на loopback заведомо закрыт.
        let c = OllamaClient(port: 9, model: "qwen3:4b", timeout: 3)
        do {
            _ = try await c.answer(task: .auto, text: "cat", context: nil, language: "русский")
            XCTFail("должна быть ошибка")
        } catch let e as AnswerError {
            XCTAssertEqual(e, .ollamaNotRunning(9))
            XCTAssertTrue(e.errorDescription!.contains("ollama serve"))
        } catch {
            XCTFail("неожиданная ошибка \(error)")
        }
        do {
            _ = try await c.listModels()
            XCTFail("должна быть ошибка")
        } catch let e as AnswerError {
            XCTAssertEqual(e, .ollamaNotRunning(9))
        } catch {
            XCTFail("неожиданная ошибка \(error)")
        }
    }

    func testOllamaWithoutModelDoesNotSendRequest() async {
        let c = OllamaClient(port: 9, model: "")
        do {
            _ = try await c.answer(task: .auto, text: "cat", context: nil, language: "русский")
            XCTFail("должна быть ошибка")
        } catch let e as AnswerError {
            XCTAssertEqual(e, .ollamaModelNotChosen)
        } catch {
            XCTFail("неожиданная ошибка \(error)")
        }
    }

    @MainActor
    func testMissingKeyAndConsent() {
        let s = AppSettings.shared
        let saved = (s.provider, s.cloudConsent)
        defer { s.provider = saved.0; s.cloudConsent = saved.1 }

        // Облако без явного выбора — ничего не отправляется.
        s.cloudConsent = []
        s.provider = .zai
        XCTAssertThrowsError(try AnswerProviderFactory.make(settings: s)) { e in
            XCTAssertEqual(e as? AnswerError, .noConsent("Z.ai"))
        }

        // Выбран, но ключа нет.
        if KeychainStore.key(for: .openai) == nil {
            s.grantConsent(.openai)
            s.provider = .openai
            XCTAssertThrowsError(try AnswerProviderFactory.make(settings: s)) { e in
                XCTAssertEqual(e as? AnswerError, .missingKey("OpenAI"))
            }
        }

        // Локальные источники не требуют согласия.
        s.provider = .dictionary
        XCTAssertNoThrow(try AnswerProviderFactory.make(settings: s))
    }

    func testOpenAIEndpointBuilding() throws {
        let c = OpenAICompatibleClient(providerName: "x", baseURL: "https://api.z.ai/api/paas/v4/", model: "glm-4.7-flash", apiKey: nil)
        XCTAssertEqual(try c.endpoint().absoluteString, "https://api.z.ai/api/paas/v4/chat/completions")
        let bad = OpenAICompatibleClient(providerName: "x", baseURL: "not a url", model: "m", apiKey: nil)
        XCTAssertThrowsError(try bad.endpoint())
    }

    func testDefaultsArePrivate() {
        XCTAssertFalse(ProviderID.dictionary.isCloud)
        XCTAssertFalse(ProviderID.ollama.isCloud)
        XCTAssertEqual(ProviderID.zai.defaultModel, "glm-4.7-flash")
        XCTAssertEqual(ProviderID.openai.defaultModel, "gpt-6-luna")
    }

    func testCloudNeedsNoKeyAndHasStableDevice() {
        XCTAssertEqual(ProviderID.cloud.kind, .cloud)
        XCTAssertFalse(ProviderID.cloud.needsKey)
        XCTAssertTrue(ProviderID.cloud.isCloud)
        XCTAssertTrue(CloudConfig.endpoint.hasPrefix("https://"))
        let id = CloudClient.deviceID
        XCTAssertEqual(id, CloudClient.deviceID)
        XCTAssertGreaterThanOrEqual(id.count, 16)
    }

    func testDictionaryRejectsPhrases() async {
        do {
            _ = try await DictionaryClient().answer(task: .auto, text: "this is a long sentence with many words", context: nil, language: "русский")
            XCTFail()
        } catch let e as AnswerError {
            XCTAssertEqual(e, .dictionaryTooLong)
        } catch { XCTFail() }
    }
}
