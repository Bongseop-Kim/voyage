import XCTest
@testable import Voyage

final class HeartbeatSchedulerTests: XCTestCase {

    func makeAgentActor(heartbeatInterval: Int = 1) -> AgentActor {
        let store = MockCloudKitStoreEngine()
        return AgentActor(agentId: UUID(), store: store)
    }

    func test_register_increasesAgentCount() async {
        let scheduler = HeartbeatScheduler()
        let actor = makeAgentActor()
        let id = await actor.agentId
        await scheduler.register(id, actor: actor)
        let count = await scheduler.agentCount
        XCTAssertEqual(count, 1)
    }

    func test_unregister_decreasesAgentCount() async {
        let scheduler = HeartbeatScheduler()
        let actor = makeAgentActor()
        let id = await actor.agentId
        await scheduler.register(id, actor: actor)
        await scheduler.unregister(agentId: id)
        let count = await scheduler.agentCount
        XCTAssertEqual(count, 0)
    }

    func test_activeAgents_whenFiveRunning_refusesNewTurn() async throws {
        let scheduler = HeartbeatScheduler()
        var tasks: [Task<Void, any Error>] = []
        for _ in 0..<5 {
            let slowClient = SlowMockAppServerClient(delay: 10.0)
            let store = MockCloudKitStoreEngine()
            let a = AgentActor(agentId: UUID(), store: store)
            await a.setClient(slowClient)
            await a.setCurrentTurn(threadId: "thread-busy", turnId: "turn-0")
            let id = await a.agentId
            await scheduler.register(id, actor: a)
            tasks.append(Task { try await a.startTurn(context: "바쁨") })
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        let canStart = await scheduler.canStartTurn()
        XCTAssertFalse(canStart)
        tasks.forEach { $0.cancel() }
    }

    func test_activeAgents_whenFourRunning_allowsNewTurn() async throws {
        let scheduler = HeartbeatScheduler()
        var tasks: [Task<Void, any Error>] = []
        for _ in 0..<4 {
            let slowClient = SlowMockAppServerClient(delay: 10.0)
            let store = MockCloudKitStoreEngine()
            let a = AgentActor(agentId: UUID(), store: store)
            await a.setClient(slowClient)
            await a.setCurrentTurn(threadId: "thread-busy", turnId: "turn-0")
            let id = await a.agentId
            await scheduler.register(id, actor: a)
            tasks.append(Task { try await a.startTurn(context: "바쁨") })
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        let canStart = await scheduler.canStartTurn()
        XCTAssertTrue(canStart)
        tasks.forEach { $0.cancel() }
    }

    func test_pauseAll_interruptsAllBusyActors() async throws {
        let scheduler = HeartbeatScheduler()
        let slowClient1 = SlowMockAppServerClient(delay: 10.0)
        let slowClient2 = SlowMockAppServerClient(delay: 10.0)
        var tasks: [Task<Void, any Error>] = []
        for client in [slowClient1, slowClient2] {
            let store = MockCloudKitStoreEngine()
            let a = AgentActor(agentId: UUID(), store: store)
            await a.setClient(client)
            await a.setCurrentTurn(threadId: "thread-busy", turnId: "turn-0")
            let id = await a.agentId
            await scheduler.register(id, actor: a)
            tasks.append(Task { try await a.startTurn(context: "작업") })
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        await scheduler.pauseAll()
        // interrupt() calls handleSleepSignal which calls sendTurnInterrupt
        let count1 = await slowClient1.interruptCallCount
        let count2 = await slowClient2.interruptCallCount
        XCTAssertEqual(count1, 1)
        XCTAssertEqual(count2, 1)
        tasks.forEach { $0.cancel() }
    }
}

final class HeartbeatSchedulerIntegrationTests: XCTestCase {
    func test_schedulerPassesContext_toAgentActor() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("VoyageSchedulerTest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let contextBuilder = ContextBuilder(baseDirectory: tempDir)
        let agentId = UUID()
        let store = MockCloudKitStoreEngine()
        let agentActor = AgentActor(agentId: agentId, store: store)

        var contextProviderCalled = false
        let scheduler = HeartbeatScheduler(contextBuilder: contextBuilder) { id in
            contextProviderCalled = true
            return HeartbeatContext(runId: "test-run-\(id.uuidString)", budgetRemaining: 100_000, taskList: "- [ ] 통합 테스트", recentLogs: "info: 시작")
        }

        // fireTurn with no client — verifies the context provider is invoked and startTurn completes
        try await scheduler.fireTurn(for: agentActor)
        XCTAssertTrue(contextProviderCalled, "fireTurn should invoke the context provider")
        let isBusy = await agentActor.isBusy
        XCTAssertFalse(isBusy, "startTurn with no client should release the busy lock")
    }
}
