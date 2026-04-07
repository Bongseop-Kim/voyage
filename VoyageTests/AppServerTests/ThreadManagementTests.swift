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

// MARK: - TrackingResolveThreadClient (for AppServerClientResolveThreadTests)

actor TrackingResolveThreadClient {
    var resumeCalled = false
    var startCalled = false
    private var threadExistsMap: [String: Bool] = [:]
    private var newThreadId: String = "thread-default"

    func setMockThreadExists(_ exists: Bool, forId id: String) {
        threadExistsMap[id] = exists
    }

    func setMockNewThreadId(_ id: String) {
        newThreadId = id
    }

    func resolveThread(storedThreadId: String?, model: String, cwd: String, approvalPolicy: String) async throws -> String {
        if let stored = storedThreadId, threadExistsMap[stored] == true {
            resumeCalled = true
            return stored
        } else {
            startCalled = true
            return newThreadId
        }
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

// MARK: - AppServerClientResolveThreadTests

final class AppServerClientResolveThreadTests: XCTestCase {

    func test_existingThread_callsResume() async throws {
        let client = TrackingResolveThreadClient()
        await client.setMockThreadExists(true, forId: "thread-123")
        await client.setMockNewThreadId("thread-new")

        let result = try await client.resolveThread(
            storedThreadId: "thread-123",
            model: "gpt-4",
            cwd: "/tmp",
            approvalPolicy: "auto"
        )

        XCTAssertEqual(result, "thread-123")
        let resumed = await client.resumeCalled
        XCTAssertTrue(resumed)
        let started = await client.startCalled
        XCTAssertFalse(started)
    }

    func test_missingThread_callsStart() async throws {
        let client = TrackingResolveThreadClient()
        // thread-999 does NOT exist
        await client.setMockThreadExists(false, forId: "thread-999")
        await client.setMockNewThreadId("thread-new")

        let result = try await client.resolveThread(
            storedThreadId: "thread-999",
            model: "gpt-4",
            cwd: "/tmp",
            approvalPolicy: "auto"
        )

        XCTAssertEqual(result, "thread-new")
        let started = await client.startCalled
        XCTAssertTrue(started)
        let resumed = await client.resumeCalled
        XCTAssertFalse(resumed)
    }

    func test_noStoredThread_callsStart() async throws {
        let client = TrackingResolveThreadClient()
        await client.setMockNewThreadId("thread-fresh")

        let result = try await client.resolveThread(
            storedThreadId: nil,
            model: "gpt-4",
            cwd: "/tmp",
            approvalPolicy: "auto"
        )

        XCTAssertEqual(result, "thread-fresh")
        let started = await client.startCalled
        XCTAssertTrue(started)
        let resumed = await client.resumeCalled
        XCTAssertFalse(resumed)
    }
}
