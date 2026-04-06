import XCTest
@testable import Voyage

// MARK: - AppServer Integration Tests

final class AppServerIntegrationTests: XCTestCase {

    // MARK: - AgentActor as AppServerClientDelegate end-to-end

    func test_agentActor_fullDelegateFlow_tokenUsageThenTurnCompleted() async {
        let store = MockCloudKitStore()
        let actor = AgentActor(agentId: UUID(), store: store)

        // 1. Token usage updated
        let snapshot = CodexTokenSnapshot(inputTokens: 100, outputTokens: 50, cachedInputTokens: 20)
        await actor.didReceiveTokenUsageUpdated(TokenUsageUpdatedEvent(tokenUsage: snapshot))

        // 2. Turn completed with final usage
        let finalUsage = CodexTokenSnapshot(inputTokens: 150, outputTokens: 75, cachedInputTokens: 30)
        await actor.didReceiveTurnCompleted(TurnCompletedEvent(turnId: "t1", usage: finalUsage))

        let count = await store.tokenUsageUpsertCount
        XCTAssertEqual(count, 2)
        let last = await store.lastTokenUsageUpserted
        XCTAssertEqual(last?.inputTokens, 150)
        XCTAssertFalse(last?.partial ?? true)

        let cached = await actor.lastKnownCumulativeUsage
        XCTAssertNil(cached)
    }

    func test_agentActor_sleepSignalDuringTurn_savesPartialUsage() async {
        let store = MockCloudKitStore()
        let actor = AgentActor(agentId: UUID(), store: store)

        let snapshot = CodexTokenSnapshot(inputTokens: 200, outputTokens: 80, cachedInputTokens: 40)
        await actor.didReceiveTokenUsageUpdated(TokenUsageUpdatedEvent(tokenUsage: snapshot))

        await actor.handleSleepSignal()

        let last = await store.lastTokenUsageUpserted
        XCTAssertEqual(last?.inputTokens, 200)
        XCTAssertTrue(last?.partial ?? false)
    }

    func test_agentActor_outputAndApprovalEvents_logAndInsert() async {
        let store = MockCloudKitStore()
        let actor = AgentActor(agentId: UUID(), store: store)

        await actor.didReceiveOutputDelta(OutputDeltaEvent(delta: "output text", turnId: "t1"))
        await actor.didReceiveApprovalRequest(
            RequestApprovalEvent(id: "ap-1", type: "commandExecution", turnId: "t1", command: "echo hello", filePath: nil)
        )

        let logCount = await store.logCount
        let approvals = await store.approvalRequests
        XCTAssertEqual(logCount, 1)
        XCTAssertEqual(approvals.count, 1)
    }

    func test_agentActor_rateLimitAboveThreshold_logsWarning() async throws {
        let store = MockCloudKitStore()
        let actor = AgentActor(agentId: UUID(), store: store)

        let resetsAt = ISO8601DateFormatter().string(from: Date().addingTimeInterval(3600))
        let json = """
        {"rateLimits":{"primary":{"usedPercent":91.0,"resetsAt":"\(resetsAt)"}}}
        """.data(using: .utf8)!
        let event = try JSONDecoder().decode(RateLimitsUpdatedEvent.self, from: json)
        await actor.didReceiveRateLimitsUpdated(event)

        let count = await store.logCount
        XCTAssertEqual(count, 1)
    }

    // MARK: - AppServerClient injectLineForTesting routes to delegate

    func test_appServerClient_injectLine_routesOutputDeltaToDelegate() async {
        let client = AppServerClient()
        let delegate = MockAppServerClientDelegate()
        await client.setDelegate(delegate)

        let json = """
        {"jsonrpc":"2.0","method":"outputDelta","params":{"delta":"injected","turnId":"t1"}}
        """
        await client.injectLineForTesting(json)

        XCTAssertEqual(delegate.outputDeltas, ["injected"])
    }

    func test_appServerClient_injectLine_routesTurnCompletedToDelegate() async {
        let client = AppServerClient()
        let delegate = MockAppServerClientDelegate()
        await client.setDelegate(delegate)

        let json = """
        {"jsonrpc":"2.0","method":"turn/completed","params":{"turnId":"turn-xyz"}}
        """
        await client.injectLineForTesting(json)

        XCTAssertEqual(delegate.turnCompletedEvents.count, 1)
        XCTAssertEqual(delegate.turnCompletedEvents.first?.turnId, "turn-xyz")
    }

    // MARK: - AnyCodable round-trip

    func test_anyCodable_roundtrip_string() throws {
        let original = AnyCodable("hello")
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(AnyCodable.self, from: data)
        XCTAssertEqual(decoded.value as? String, "hello")
    }

    func test_anyCodable_roundtrip_int() throws {
        let original = AnyCodable(42)
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(AnyCodable.self, from: data)
        XCTAssertEqual(decoded.value as? Int, 42)
    }

    func test_anyCodable_roundtrip_dict() throws {
        let original = AnyCodable(["key": "value"])
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(AnyCodable.self, from: data)
        let dict = decoded.dictionaryValue()
        XCTAssertEqual(dict?["key"] as? String, "value")
    }

    func test_anyCodable_roundtrip_nil() throws {
        let original = AnyCodable(nil)
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(AnyCodable.self, from: data)
        XCTAssertNil(decoded.value)
    }

    func test_anyCodable_roundtrip_bool() throws {
        let original = AnyCodable(true)
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(AnyCodable.self, from: data)
        XCTAssertEqual(decoded.value as? Bool, true)
    }
}
