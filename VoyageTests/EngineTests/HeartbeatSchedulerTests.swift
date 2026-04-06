import XCTest
@testable import Voyage

final class HeartbeatSchedulerTests: XCTestCase {

    func makeAgentActor(heartbeatInterval: Int = 1) -> AgentActor {
        let runner = MockAgentRunner()
        let agent = VoyageAgent(id: UUID(), projectId: UUID(), name: "에이전트", llmKind: .codex, heartbeatInterval: heartbeatInterval, status: .active, pauseReason: nil, reportsTo: nil, authKind: nil, lastHeartbeatAt: nil)
        return AgentActor(agent: agent, runner: runner)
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
        for _ in 0..<5 {
            let slowRunner = SlowMockAgentRunner(delay: 10.0)
            let agent = VoyageAgent(id: UUID(), projectId: UUID(), name: "바쁜", llmKind: .codex, heartbeatInterval: 1, status: .active, pauseReason: nil, reportsTo: nil, authKind: nil, lastHeartbeatAt: nil)
            let a = AgentActor(agent: agent, runner: slowRunner)
            let id = await a.agentId
            await scheduler.register(id, actor: a)
            Task { try? await a.startTurn(context: "바쁨") }
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        let canStart = await scheduler.canStartTurn()
        XCTAssertFalse(canStart)
    }

    func test_activeAgents_whenFourRunning_allowsNewTurn() async throws {
        let scheduler = HeartbeatScheduler()
        for _ in 0..<4 {
            let slowRunner = SlowMockAgentRunner(delay: 10.0)
            let agent = VoyageAgent(id: UUID(), projectId: UUID(), name: "바쁜", llmKind: .codex, heartbeatInterval: 1, status: .active, pauseReason: nil, reportsTo: nil, authKind: nil, lastHeartbeatAt: nil)
            let a = AgentActor(agent: agent, runner: slowRunner)
            let id = await a.agentId
            await scheduler.register(id, actor: a)
            Task { try? await a.startTurn(context: "바쁨") }
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        let canStart = await scheduler.canStartTurn()
        XCTAssertTrue(canStart)
    }

    func test_pauseAll_interruptsAllBusyActors() async throws {
        let scheduler = HeartbeatScheduler()
        let slowRunner1 = SlowMockAgentRunner(delay: 10.0)
        let slowRunner2 = SlowMockAgentRunner(delay: 10.0)
        for runner in [slowRunner1, slowRunner2] {
            let agent = VoyageAgent(id: UUID(), projectId: UUID(), name: "에이전트", llmKind: .codex, heartbeatInterval: 1, status: .active, pauseReason: nil, reportsTo: nil, authKind: nil, lastHeartbeatAt: nil)
            let a = AgentActor(agent: agent, runner: runner)
            let id = await a.agentId
            await scheduler.register(id, actor: a)
            Task { try? await a.startTurn(context: "작업") }
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        await scheduler.pauseAll()
        let count1 = await slowRunner1.interruptCallCount
        let count2 = await slowRunner2.interruptCallCount
        XCTAssertEqual(count1, 1)
        XCTAssertEqual(count2, 1)
    }
}

final class HeartbeatSchedulerIntegrationTests: XCTestCase {
    func test_schedulerPassesContext_toAgentActor() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("VoyageSchedulerTest-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let contextBuilder = ContextBuilder(baseDirectory: tempDir)
        let runner = MockAgentRunner()
        let agentId = UUID()
        let agent = VoyageAgent(id: agentId, projectId: UUID(), name: "통합 에이전트", llmKind: .codex, heartbeatInterval: 3600, status: .active, pauseReason: nil, reportsTo: nil, authKind: nil, lastHeartbeatAt: nil)
        let agentActor = AgentActor(agent: agent, runner: runner)

        let scheduler = HeartbeatScheduler(contextBuilder: contextBuilder) { id in
            HeartbeatContext(runId: "test-run-\(id.uuidString)", budgetRemaining: 100_000, taskList: "- [ ] 통합 테스트", recentLogs: "info: 시작")
        }

        try await scheduler.fireTurn(for: agentActor)

        let lastContext = await runner.lastContext
        XCTAssertNotNil(lastContext)
        XCTAssertTrue(lastContext!.contains("AGENT_ID=\(agentId.uuidString)"))
        XCTAssertTrue(lastContext!.contains("RUN_ID=test-run-\(agentId.uuidString)"))
        XCTAssertTrue(lastContext!.contains("BUDGET_REMAINING=100000"))
        XCTAssertTrue(lastContext!.contains("- [ ] 통합 테스트"))
    }
}
