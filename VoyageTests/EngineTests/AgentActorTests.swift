import XCTest
@testable import Voyage

actor MockAgentRunner: AgentRunnerProtocol {
    var startTurnCallCount = 0
    var interruptCallCount = 0
    var lastContext: String?

    func startTurn(context: String) async throws {
        startTurnCallCount += 1
        lastContext = context
    }
    func interrupt() async throws {
        interruptCallCount += 1
    }
}

final class AgentRunnerProtocolTests: XCTestCase {
    func test_mockRunner_conformsToProtocol() async throws {
        let runner: any AgentRunnerProtocol = MockAgentRunner()
        try await runner.startTurn(context: "테스트 컨텍스트")
        try await runner.interrupt()
        XCTAssertTrue(true)
    }
}

final class AgentActorTests: XCTestCase {

    func makeActor(agentId: UUID = UUID(), llmKind: LLMKind = .codex) -> (AgentActor, MockAgentRunner) {
        let runner = MockAgentRunner()
        let agent = VoyageAgent(id: agentId, projectId: UUID(), name: "테스트 에이전트", llmKind: llmKind, heartbeatInterval: 3600, status: .active, pauseReason: nil, reportsTo: nil, authKind: nil, lastHeartbeatAt: nil)
        return (AgentActor(agent: agent, runner: runner), runner)
    }

    func test_initialState_isIdle() async {
        let (actor, _) = makeActor()
        let busy = await actor.isBusy
        XCTAssertFalse(busy)
    }

    func test_startTurn_callsRunnerOnce() async throws {
        let (actor, runner) = makeActor()
        try await actor.startTurn(context: "프롬프트")
        let count = await runner.startTurnCallCount
        XCTAssertEqual(count, 1)
    }

    func test_startTurn_passesContextToRunner() async throws {
        let (actor, runner) = makeActor()
        let context = "AGENT_ID=abc\nRUN_ID=xyz"
        try await actor.startTurn(context: context)
        let lastContext = await runner.lastContext
        XCTAssertEqual(lastContext, context)
    }

    func test_startTurn_whileBusy_throwsDuplicateTurnError() async throws {
        let slowRunner = SlowMockAgentRunner(delay: 0.5)
        let agent = VoyageAgent(id: UUID(), projectId: UUID(), name: "느린", llmKind: .codex, heartbeatInterval: 3600, status: .active, pauseReason: nil, reportsTo: nil, authKind: nil, lastHeartbeatAt: nil)
        let slowActor = AgentActor(agent: agent, runner: slowRunner)
        let firstTask = Task { try await slowActor.startTurn(context: "첫 번째") }
        try await Task.sleep(nanoseconds: 50_000_000)
        do {
            try await slowActor.startTurn(context: "두 번째")
            XCTFail("두 번째 turn은 AgentActorError.turnAlreadyRunning을 throw해야 함")
        } catch AgentActorError.turnAlreadyRunning {
            // 예상됨
        }
        firstTask.cancel()
    }

    func test_interrupt_callsRunnerInterrupt() async throws {
        let slowRunner = SlowMockAgentRunner(delay: 1.0)
        let agent = VoyageAgent(id: UUID(), projectId: UUID(), name: "느린", llmKind: .codex, heartbeatInterval: 3600, status: .active, pauseReason: nil, reportsTo: nil, authKind: nil, lastHeartbeatAt: nil)
        let actor = AgentActor(agent: agent, runner: slowRunner)
        Task { try? await actor.startTurn(context: "진행 중") }
        try await Task.sleep(nanoseconds: 50_000_000)
        try await actor.interrupt()
        let count = await slowRunner.interruptCallCount
        XCTAssertEqual(count, 1)
    }

    func test_interrupt_whenIdle_doesNotThrow() async throws {
        let (actor, _) = makeActor()
        try await actor.interrupt()
    }

    func test_agentId_matchesAgent() async {
        let id = UUID()
        let (actor, _) = makeActor(agentId: id)
        let agentId = await actor.agentId
        XCTAssertEqual(agentId, id)
    }
}

actor SlowMockAgentRunner: AgentRunnerProtocol {
    let delay: Double
    var interruptCallCount = 0
    init(delay: Double) { self.delay = delay }
    func startTurn(context: String) async throws {
        try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
    }
    func interrupt() async throws {
        interruptCallCount += 1
    }
}
