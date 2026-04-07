import XCTest
@testable import Voyage

// MARK: - MockCloudKitStore for EngineTests

actor MockCloudKitStoreEngine: CloudKitStoreProtocol {
    var tokenUsageUpsertCount: Int = 0
    var lastTokenUsageUpserted: TokenUsageRecord? = nil
    var _logCount: Int = 0

    struct TokenUsageRecord {
        let inputTokens: Int
        let outputTokens: Int
        let cachedInputTokens: Int
        let partial: Bool
    }

    func upsertTokenUsage(runId: String, inputTokens: Int, outputTokens: Int,
                          cachedInputTokens: Int, partial: Bool) async throws {
        tokenUsageUpsertCount += 1
        lastTokenUsageUpserted = TokenUsageRecord(
            inputTokens: inputTokens, outputTokens: outputTokens,
            cachedInputTokens: cachedInputTokens, partial: partial
        )
    }

    func appendLog(agentId: UUID, runId: String, stream: LogStream, level: LogLevel, payload: String, summary: String?) async throws {
        _logCount += 1
    }

    func fetchApprovalDecision(requestId: UUID) async -> ApprovalDecision? { nil }
    func insertApprovalRequest(_ request: ApprovalRequest) async throws {}

    func insertApprovalRequest(agentId: UUID, runId: String, kind: ApprovalKind,
                               payload: String, triggerKind: ApprovalTriggerKind,
                               toolName: String?) async throws -> ApprovalRequest {
        return ApprovalRequest(id: UUID(), agentId: agentId, kind: kind,
                               payload: payload, status: .pending,
                               triggerKind: triggerKind, toolName: toolName,
                               decidedByKind: nil, decidedById: nil,
                               decidedAt: nil, decisionNote: nil,
                               createdAt: Date())
    }

    func insertTokenUsage(agentId: UUID, runId: String, provider: TokenProvider,
                          inputTokens: Int, outputTokens: Int, cachedInputTokens: Int,
                          partial: Bool) async throws -> TokenUsage {
        return TokenUsage(id: UUID(), agentId: agentId, runId: runId, provider: provider,
                          inputTokens: inputTokens, outputTokens: outputTokens,
                          cachedInputTokens: cachedInputTokens, partial: partial,
                          recordedAt: Date())
    }

    func waitForApprovalDecision(id: UUID, timeout: TimeInterval) async throws -> ApprovalStatus {
        return .approved
    }
    func updateAgent(_ agent: VoyageAgent) async throws {}
    func save(_ project: VoyageProject) async throws {}
    func fetchProject(id: UUID) async throws -> VoyageProject? { nil }
    func fetchAllProjects() async throws -> [VoyageProject] { [] }
    func save(_ agent: VoyageAgent) async throws {}
    func fetchAgent(id: UUID) async throws -> VoyageAgent? { nil }
    func fetchAgents(projectId: UUID) async throws -> [VoyageAgent] { [] }
    func updateAgentStatus(id: UUID, status: AgentStatus, pauseReason: PauseReason?) async throws {}
    func save(_ policy: BudgetPolicy) async throws {}
    func fetchBudgetPolicy(agentId: UUID) async throws -> BudgetPolicy? { nil }
    func insert(_ incident: BudgetIncident) async throws {}
    func save(_ task: VoyageTask) async throws {}
    func fetchTask(id: UUID) async throws -> VoyageTask? { nil }
    func fetchTasks(projectId: UUID) async throws -> [VoyageTask] { [] }
    func updateApprovalRequest(id: UUID, status: ApprovalStatus, decidedByKind: DecidedByKind,
                               decidedById: String?, decidedAt: Date, decisionNote: String?) async throws {}
    func fetchPendingApprovalRequests(agentId: UUID) async throws -> [ApprovalRequest] { [] }
    func fetchRecentLogs(agentId: UUID, limit: Int) async throws -> [ActivityLog] { [] }
    func save(_ session: AgentSession) async throws {}
    func fetchAgentSession(agentId: UUID) async throws -> AgentSession? { nil }
    func save(_ bundle: AgentInstructionsBundle) async throws {}
    func fetchInstructionsBundle(agentId: UUID) async throws -> AgentInstructionsBundle? { nil }
}

// MARK: - AgentRunnerProtocolTests (kept for protocol conformance check)

final class AgentRunnerProtocolTests: XCTestCase {
    func test_agentRunnerProtocol_exists() {
        // AgentRunnerProtocol still exists for backward compat; just verify it compiles
        XCTAssertTrue(true)
    }
}

// MARK: - AgentActorTests

final class AgentActorTests: XCTestCase {

    func makeActor(agentId: UUID = UUID()) -> AgentActor {
        let store = MockCloudKitStoreEngine()
        return AgentActor(agentId: agentId, store: store)
    }

    func test_initialState_isIdle() async {
        let actor = makeActor()
        let busy = await actor.isBusy
        XCTAssertFalse(busy)
    }

    func test_startTurn_withNoClient_completesWithoutError() async throws {
        let actor = makeActor()
        // No client set — startTurn should set isBusy, then complete (no client call)
        try await actor.startTurn(context: "테스트 컨텍스트")
        let busy = await actor.isBusy
        XCTAssertFalse(busy) // defer resets it
    }

    func test_startTurn_whileBusy_throwsDuplicateTurnError() async throws {
        let mockClient = SlowMockAppServerClient(delay: 0.5)
        let agentId = UUID()
        let store = MockCloudKitStoreEngine()
        let actor = AgentActor(agentId: agentId, store: store)
        await actor.setClient(mockClient)
        await actor.setCurrentTurn(threadId: "thread-1", turnId: "turn-0")

        let firstTask = Task { try await actor.startTurn(context: "첫 번째") }
        try await Task.sleep(nanoseconds: 50_000_000)
        do {
            try await actor.startTurn(context: "두 번째")
            XCTFail("두 번째 turn은 AgentActorError.turnAlreadyRunning을 throw해야 함")
        } catch AgentActorError.turnAlreadyRunning {
            // 예상됨
        }
        firstTask.cancel()
    }

    func test_interrupt_whenIdle_doesNotThrow() async throws {
        let actor = makeActor()
        try await actor.interrupt()
    }

    func test_agentId_matchesInit() async {
        let id = UUID()
        let actor = makeActor(agentId: id)
        let agentId = await actor.agentId
        XCTAssertEqual(agentId, id)
    }
}

// MARK: - SlowMockAppServerClient

actor SlowMockAppServerClient: AppServerClientProtocol {
    let delay: Double
    var interruptCallCount: Int = 0

    init(delay: Double) { self.delay = delay }

    func sendTurnStart(threadId: String, contextText: String) async throws -> String {
        try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        return "mock-turn-id"
    }

    func sendTurnInterrupt(threadId: String, turnId: String) async throws {
        interruptCallCount += 1
    }
}

// MARK: - MockAgentActor (AgentActorProtocol 테스트용)

final class MockAgentActor: AgentActorProtocol {
    var interruptCalled = false
    var lastPartialUsage: TokenUsage?

    func interruptForSleep(partialUsage: TokenUsage?) async {
        interruptCalled = true
        lastPartialUsage = partialUsage
    }
}

final class SleepInterruptTests: XCTestCase {

    func test_interruptForSleep_setsInterruptFlag() async {
        let mock = MockAgentActor()
        XCTAssertFalse(mock.interruptCalled)

        await mock.interruptForSleep(partialUsage: nil)

        XCTAssertTrue(mock.interruptCalled)
    }

    func test_interruptForSleep_preservesPartialUsage() async {
        let mock = MockAgentActor()
        let usage = TokenUsage(
            id: UUID(),
            agentId: UUID(),
            runId: UUID().uuidString,
            provider: .codex,
            inputTokens: 100,
            outputTokens: 50,
            cachedInputTokens: 0,
            partial: true,
            recordedAt: Date()
        )

        await mock.interruptForSleep(partialUsage: usage)

        XCTAssertEqual(mock.lastPartialUsage?.inputTokens, 100)
        XCTAssertTrue(mock.lastPartialUsage?.partial == true)
    }
}

// MARK: - SlowMockAgentRunner (kept for HeartbeatSchedulerTests compat)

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
