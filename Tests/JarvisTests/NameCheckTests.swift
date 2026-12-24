import XCTest
@testable import JarvisCore

/// "Alfred, open flights" is for Alfred; "Alfred is really good at finding flights" is about it.
final class NameCheckTests: XCTestCase {
    private func address(_ live: String, woke: Bool = true) -> SpokenAddress {
        SpokenAddress(live: live, wakeWord: "alfred", wokeAlfred: woke)
    }

    func testTheSentenceIsPutBackTogether() {
        XCTAssertEqual(address("alfred is really good at").sentence(command: "is really good at finding flights."),
                       "Alfred is really good at finding flights.")
        XCTAssertEqual(address("yeah so alfred basically").sentence(command: "basically clicks things for you"),
                       "yeah so Alfred basically clicks things for you")
        XCTAssertEqual(address("alfred").sentence(command: "open my email"), "Alfred open my email")
        XCTAssertEqual(address("Alfred's really quick now").sentence(command: "really quick now"), "Alfred's really quick now")
    }

    func testOnlyAFewWordsBeforeTheNameAreKept() {
        let before = (1...40).map { "word\($0)" }.joined(separator: " ")
        let lead = address(before + ". alfred open my email").lead.split(separator: " ")
        XCTAssertEqual(lead.count, SpokenAddress.maxLeadWords)
        XCTAssertEqual(lead.last, "word40.")
        XCTAssertFalse(lead.contains("word1"))
    }

    /// Alfred is awake and the live transcript wrote "bans" for its name; the final pass has it right.
    func testANameOnlyTheFinalWordingHasIsCheckedToo() {
        func sentence(_ text: String) -> String? {
            let command = TranscriptHelpers.cleanRefinedTranscript(text, wakeWord: "alfred", capturedViaWakeWord: false)
            return SpokenAddress(openMic: text, wakeWord: "alfred")?.sentence(command: command)
        }
        XCTAssertEqual(sentence("Alfred can sort out your photos."), "Alfred can sort out your photos")
        XCTAssertEqual(sentence("Okay, Alfred, add milk to the list"), "Okay, Alfred add milk to the list")
        XCTAssertNil(sentence("Add milk to the list"))
        XCTAssertNil(sentence("Play the song Bohemian Rhapsody"))
    }

    func testOtherNamesForTheAssistant() {
        XCTAssertEqual(SpokenAddress(live: "so friday can you", wakeWord: "friday", wokeAlfred: false).sentence(command: "can you see this"),
                       "so Friday can you see this")
    }

    func testTheQuestionGoesToAnOpenRouterEndpointThatKeepsNothing() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubJevServer.self]
        StubJevServer.last = nil
        let triage = await JevClient(session: URLSession(configuration: config)).classifyVoiceUtterance(
            "Alfred is really quick", wakeWord: "Alfred", frontmostApp: "Notes", access: .openRouter(key: "test-key")
        )
        let (request, body) = try XCTUnwrap(StubJevServer.last)
        XCTAssertEqual(request.url?.absoluteString, "https://openrouter.ai/api/v1/decisions")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-key")
        XCTAssertEqual(body["model"] as? String, "typesafe/jev-1.16")
        XCTAssertEqual(body["state"] as? String, "Assistant name: Alfred\nActive macOS app: Notes\nTranscript: Alfred is really quick")
        let provider = try XCTUnwrap(body["provider"] as? [String: Any])
        XCTAssertEqual(provider["data_collection"] as? String, "deny")
        XCTAssertEqual(provider["zdr"] as? Bool, true)
        let answer = try XCTUnwrap(triage)
        XCTAssertTrue(answer.isLikelySideChatter)
        XCTAssertEqual(try XCTUnwrap(answer.costUSD), 0.000008, accuracy: 0.0000001)
    }

    /// The live transcript often has the name first and its 's a moment later.
    func testAnApostropheThatArrivesLateStillCounts() {
        func name(_ heard: String, _ then: String) -> String {
            let live = WakeAndSTTManager.transcriptWithName(heard, then: then, wakeWord: "alfred")
            return SpokenAddress(live: live, wakeWord: "alfred", wokeAlfred: true).sentence(command: "really quick")
        }
        XCTAssertEqual(name("Alfred", "Alfred's really quick"), "Alfred's really quick")
        XCTAssertEqual(name("yeah so Alfred", "yeah so Alfred\u{2019}s really quick"), "yeah so Alfred's really quick")
        XCTAssertEqual(name("Alfred", "Alfred open what's new"), "Alfred really quick")
        XCTAssertEqual(name("Alfred", "I think Alfred's really quick"), "Alfred really quick", "other words in front: another sentence")
        XCTAssertEqual(WakeAndSTTManager.transcriptWithName("", then: "Alfred's quick", wakeWord: "alfred"), "", "the name was never heard")
    }

    @MainActor
    func testAnOpenRouterKeyIsUsedOnlyWhileTheModelRunsThere() {
        let state = AppState.shared
        let provider = state.providerChoice
        defer { state.providerChoice = provider }
        state.providerChoice = .anthropic
        if !state.hasJevKey { XCTAssertNil(state.nameCheckAccess) }
    }
}

final class StubJevServer: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var last: (URLRequest, [String: Any])?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        var data = Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4_096)
            while case let n = stream.read(&buffer, maxLength: buffer.count), n > 0 { data.append(contentsOf: buffer[..<n]) }
            stream.close()
        }
        Self.last = (request, (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:])
        let reply = #"{"answers":{"addressed_to_assistant":{"noul":0.02},"wants_sleep":{"noul":0.01}},"usage":{"input_tokens":380,"cost":0.000008}}"#
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
