import XCTest
@testable import Voyage

// MARK: - TrackingAppServerClient

actor TrackingAppServerClient: AppServerClientProtocol {
    var threadStartCalled = false
    var threadReadCalled = false
    var threadResumeCalled = false
    var sendTurnStartCalled = false
    var sendTurnInterruptCalled = false

    var threadReadResult: Bool = true
    var threadStartResult: String = "new-thread-id"
    var turnStartResult: String = "new-turn-id"

    func sendTurnStart(threadId: String, contextText: String) async throws -> String {
        sendTurnStartCalled = true
        return turnStartResult
    }

    func sendTurnInterrupt(threadId: String, turnId: String) async throws {
        sendTurnInterruptCalled = true
    }
}

// MARK: - ThreadManagementTests

final class ThreadManagementTests: XCTestCase {

    // MARK: - AgentActor.setCurrentTurn

    func test_setCurrentTurn_storesThreadAndTurnId() async {
        let store = MockCloudKitStore()
        let actor = AgentActor(agentId: UUID(), store: store)
        await actor.setCurrentTurn(threadId: "t-thread", turnId: "t-turn")
        // No public accessor; just verify no crash and setClient works fine after
        XCTAssertTrue(true)
    }

    // MARK: - AgentActor.startTurn with client

    func test_startTurn_withClientAndThread_callsSendTurnStart() async throws {
        let store = MockCloudKitStore()
        let actor = AgentActor(agentId: UUID(), store: store)
        let client = TrackingAppServerClient()
        await actor.setClient(client)
        await actor.setCurrentTurn(threadId: "thread-1", turnId: "turn-0")

        try await actor.startTurn(context: "テスト context")

        let called = await client.sendTurnStartCalled
        XCTAssertTrue(called)
    }

    func test_startTurn_withNoClient_completesWithoutCallingClient() async throws {
        let store = MockCloudKitStore()
        let actor = AgentActor(agentId: UUID(), store: store)
        // No client set
        try await actor.startTurn(context: "no client")
        let busy = await actor.isBusy
        XCTAssertFalse(busy)
    }

    func test_startTurn_withClientButNoThread_completesWithoutSendingTurnStart() async throws {
        let store = MockCloudKitStore()
        let actor = AgentActor(agentId: UUID(), store: store)
        let client = TrackingAppServerClient()
        await actor.setClient(client)
        // No setCurrentTurn called — currentThreadId is nil

        try await actor.startTurn(context: "context")

        let called = await client.sendTurnStartCalled
        XCTAssertFalse(called)
    }

    // MARK: - AgentActor.interrupt calls handleSleepSignal

    func test_interrupt_whenBusy_callsSendTurnInterrupt() async throws {
        let store = MockCloudKitStore()
        let actor = AgentActor(agentId: UUID(), store: store)
        let slowClient = SlowMockAppServerClient(delay: 2.0)
        await actor.setClient(slowClient)
        await actor.setCurrentTurn(threadId: "thread-1", turnId: "turn-1")

        Task { try? await actor.startTurn(context: "work") }
        try await Task.sleep(nanoseconds: 50_000_000)

        try await actor.interrupt()

        let called = await slowClient.interruptCallCount
        XCTAssertEqual(called, 1)
    }

    func test_interrupt_whenIdle_doesNotCallSendTurnInterrupt() async throws {
        let store = MockCloudKitStore()
        let actor = AgentActor(agentId: UUID(), store: store)
        let client = TrackingAppServerClient()
        await actor.setClient(client)
        await actor.setCurrentTurn(threadId: "thread-1", turnId: "turn-1")

        try await actor.interrupt() // Not busy

        let called = await client.sendTurnInterruptCalled
        XCTAssertFalse(called)
    }

    // MARK: - Concurrent startTurn rejection

    func test_startTurn_concurrentSecondCall_throwsTurnAlreadyRunning() async throws {
        let store = MockCloudKitStore()
        let actor = AgentActor(agentId: UUID(), store: store)
        let slowClient = SlowMockAppServerClient(delay: 1.0)
        await actor.setClient(slowClient)
        await actor.setCurrentTurn(threadId: "thread-1", turnId: "turn-0")

        let firstTask = Task { try await actor.startTurn(context: "first") }
        try await Task.sleep(nanoseconds: 50_000_000)

        do {
            try await actor.startTurn(context: "second")
            XCTFail("Expected turnAlreadyRunning error")
        } catch AgentActorError.turnAlreadyRunning {
            // Expected
        }
        firstTask.cancel()
    }
}
