import XCTest
@testable import Voyage

final class AgentActorTokenUsageTests: XCTestCase {

    func makeActor() -> (AgentActor, MockCloudKitStore) {
        let store = MockCloudKitStore()
        let actor = AgentActor(agentId: UUID(), store: store)
        return (actor, store)
    }

    // MARK: - didReceiveTokenUsageUpdated

    func test_didReceiveTokenUsageUpdated_upsertsCumulativeUsage() async throws {
        let (actor, store) = makeActor()
        let snapshot = CodexTokenSnapshot(inputTokens: 100, outputTokens: 50, cachedInputTokens: 10)
        let event = TokenUsageUpdatedEvent(tokenUsage: snapshot)
        await actor.didReceiveTokenUsageUpdated(event)

        let count = await store.tokenUsageUpsertCount
        XCTAssertEqual(count, 1)
        let last = await store.lastTokenUsageUpserted
        XCTAssertEqual(last?.inputTokens, 100)
        XCTAssertEqual(last?.outputTokens, 50)
        XCTAssertEqual(last?.cachedInputTokens, 10)
        XCTAssertFalse(last?.partial ?? true)
    }

    func test_didReceiveTokenUsageUpdated_storesLastSnapshot() async {
        let (actor, _) = makeActor()
        let snapshot = CodexTokenSnapshot(inputTokens: 200, outputTokens: 80, cachedInputTokens: 20)
        let event = TokenUsageUpdatedEvent(tokenUsage: snapshot)
        await actor.didReceiveTokenUsageUpdated(event)

        let stored = await actor.lastKnownCumulativeUsage
        XCTAssertEqual(stored?.inputTokens, 200)
    }

    // MARK: - didReceiveTurnCompleted with usage

    func test_didReceiveTurnCompleted_withUsage_upsertsFinalTokens() async {
        let (actor, store) = makeActor()
        let usage = CodexTokenSnapshot(inputTokens: 300, outputTokens: 150, cachedInputTokens: 60)
        let event = TurnCompletedEvent(turnId: "t1", usage: usage)
        await actor.didReceiveTurnCompleted(event)

        let last = await store.lastTokenUsageUpserted
        XCTAssertEqual(last?.inputTokens, 300)
        XCTAssertFalse(last?.partial ?? true)
    }

    // MARK: - didReceiveTurnCompleted without usage (falls back to lastKnown)

    func test_didReceiveTurnCompleted_withoutUsage_usesCachedSnapshot() async {
        let (actor, store) = makeActor()
        // First set a cached snapshot
        let snapshot = CodexTokenSnapshot(inputTokens: 500, outputTokens: 200, cachedInputTokens: 100)
        await actor.didReceiveTokenUsageUpdated(TokenUsageUpdatedEvent(tokenUsage: snapshot))

        // Then receive turn completed without usage
        let event = TurnCompletedEvent(turnId: "t1", usage: nil)
        await actor.didReceiveTurnCompleted(event)

        let count = await store.tokenUsageUpsertCount
        XCTAssertEqual(count, 2) // one from tokenUsageUpdated, one from turnCompleted
        let last = await store.lastTokenUsageUpserted
        XCTAssertEqual(last?.inputTokens, 500)
    }

    func test_didReceiveTurnCompleted_clearsLastKnownUsage() async {
        let (actor, _) = makeActor()
        let snapshot = CodexTokenSnapshot(inputTokens: 100, outputTokens: 50, cachedInputTokens: 10)
        await actor.didReceiveTokenUsageUpdated(TokenUsageUpdatedEvent(tokenUsage: snapshot))
        await actor.didReceiveTurnCompleted(TurnCompletedEvent(turnId: "t1", usage: nil))

        let stored = await actor.lastKnownCumulativeUsage
        XCTAssertNil(stored)
    }

    func test_didReceiveTurnCompleted_setsBusyFalse() async {
        let (actor, _) = makeActor()
        await actor.didReceiveTurnCompleted(TurnCompletedEvent(turnId: "t1", usage: nil))
        let busy = await actor.isBusy
        XCTAssertFalse(busy)
    }

    // MARK: - handleSleepSignal with partial=true

    func test_handleSleepSignal_withCachedUsage_upsertsPartial() async {
        let (actor, store) = makeActor()
        let snapshot = CodexTokenSnapshot(inputTokens: 400, outputTokens: 160, cachedInputTokens: 80)
        await actor.didReceiveTokenUsageUpdated(TokenUsageUpdatedEvent(tokenUsage: snapshot))
        await actor.handleSleepSignal()

        let last = await store.lastTokenUsageUpserted
        XCTAssertEqual(last?.inputTokens, 400)
        XCTAssertTrue(last?.partial ?? false)
    }

    func test_handleSleepSignal_withNoCache_doesNotUpsert() async {
        let (actor, store) = makeActor()
        await actor.handleSleepSignal()

        let count = await store.tokenUsageUpsertCount
        XCTAssertEqual(count, 0)
    }

    // MARK: - didReceiveOutputDelta

    func test_didReceiveOutputDelta_appendsLog() async {
        let (actor, store) = makeActor()
        let event = OutputDeltaEvent(delta: "some output", turnId: "t1")
        await actor.didReceiveOutputDelta(event)

        let count = await store.logCount
        XCTAssertEqual(count, 1)
    }

    // MARK: - didDetectCollabToolCall

    func test_didDetectCollabToolCall_appendsWarnLog() async {
        let (actor, store) = makeActor()
        await actor.didDetectCollabToolCall()

        let count = await store.logCount
        XCTAssertEqual(count, 1)
    }

    // MARK: - didReceiveRateLimitsUpdated

    func test_didReceiveRateLimitsUpdated_belowThreshold_doesNotLog() async throws {
        let (actor, store) = makeActor()
        let resetsAt = ISO8601DateFormatter().string(from: Date().addingTimeInterval(3600))
        let json = """
        {"rateLimits":{"primary":{"usedPercent":50.0,"resetsAt":"\(resetsAt)"}}}
        """.data(using: .utf8)!
        let event = try JSONDecoder().decode(RateLimitsUpdatedEvent.self, from: json)
        await actor.didReceiveRateLimitsUpdated(event)

        let count = await store.logCount
        XCTAssertEqual(count, 0)
    }

    func test_didReceiveRateLimitsUpdated_aboveThreshold_logsWarning() async throws {
        let (actor, store) = makeActor()
        let resetsAt = ISO8601DateFormatter().string(from: Date().addingTimeInterval(3600))
        let json = """
        {"rateLimits":{"primary":{"usedPercent":95.0,"resetsAt":"\(resetsAt)"}}}
        """.data(using: .utf8)!
        let event = try JSONDecoder().decode(RateLimitsUpdatedEvent.self, from: json)
        await actor.didReceiveRateLimitsUpdated(event)

        let count = await store.logCount
        XCTAssertEqual(count, 1)
    }

    // MARK: - didReceiveApprovalRequest

    func test_didReceiveApprovalRequest_insertsApproval() async {
        let (actor, store) = makeActor()
        let event = RequestApprovalEvent(id: "ap-1", type: "commandExecution", turnId: "t1", command: "ls", filePath: nil)
        await actor.didReceiveApprovalRequest(event)

        let requests = await store.approvalRequests
        XCTAssertEqual(requests.count, 1)
        XCTAssertEqual(requests.first?.triggerKind, .commandExecution)
    }

    func test_didReceiveApprovalRequest_fileChange_setsCorrectTrigger() async {
        let (actor, store) = makeActor()
        let event = RequestApprovalEvent(id: "ap-2", type: "fileChange", turnId: "t1", command: nil, filePath: "/tmp/x")
        await actor.didReceiveApprovalRequest(event)

        let requests = await store.approvalRequests
        XCTAssertEqual(requests.first?.triggerKind, .fileChange)
    }
}
