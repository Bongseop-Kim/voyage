import XCTest
@testable import Voyage

// MARK: - MockCloudKitStore

actor MockCloudKitStore: CloudKitStoreProtocol {
    var tokenUsageUpsertCount: Int = 0
    var lastTokenUsageUpserted: TokenUsageRecord? = nil
    var _logCount: Int = 0
    var approvalRequests: [ApprovalRequest] = []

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

    func insertApprovalRequest(_ request: ApprovalRequest) async throws {
        approvalRequests.append(request)
    }

    func insertApprovalRequest(agentId: UUID, runId: String, kind: ApprovalKind,
                               payload: String, triggerKind: ApprovalTriggerKind,
                               toolName: String?) async throws -> ApprovalRequest {
        let req = ApprovalRequest(id: UUID(), agentId: agentId, kind: kind,
                                  payload: payload, status: .pending,
                                  triggerKind: triggerKind, toolName: toolName,
                                  decidedByKind: nil, decidedById: nil,
                                  decidedAt: nil, decisionNote: nil,
                                  createdAt: Date())
        approvalRequests.append(req)
        return req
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
    func fetchApprovalDecision(requestId: UUID) async -> ApprovalDecision? { nil }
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

extension MockCloudKitStore {
    var logCount: Int {
        get async { _logCount }
    }
}

// MARK: - MockAppServerClient

actor MockAppServerClient: AppServerClientProtocol {
    var sendTurnStartCalled = false
    var lastTurnStartThreadId: String?
    var lastTurnStartContextText: String?
    var interruptCalled: Bool = false
    var turnStartResult: String = "mock-turn-id"
    var shouldThrowOnTurnStart: Bool = false

    func sendTurnStart(threadId: String, contextText: String) async throws -> String {
        if shouldThrowOnTurnStart { throw AppServerError.timeout }
        sendTurnStartCalled = true
        lastTurnStartThreadId = threadId
        lastTurnStartContextText = contextText
        return turnStartResult
    }

    func sendTurnInterrupt(threadId: String, turnId: String) async throws {
        interruptCalled = true
    }
}

// MARK: - MockAppServerClientDelegate

actor MockAppServerClientDelegate: AppServerClientDelegate {
    var outputDeltas: [String] = []
    var approvalRequests: [RequestApprovalEvent] = []
    var tokenUsageEvents: [TokenUsageUpdatedEvent] = []
    var turnCompletedEvents: [TurnCompletedEvent] = []
    var rateLimitsEvents: [RateLimitsUpdatedEvent] = []
    var collabToolCallCount: Int = 0
    var loginAuthUrls: [String] = []
    var loginCompletedCount: Int = 0

    func didReceiveOutputDelta(_ event: OutputDeltaEvent) async {
        outputDeltas.append(event.delta)
    }
    func didReceiveApprovalRequest(_ event: RequestApprovalEvent) async {
        approvalRequests.append(event)
    }
    func didReceiveTokenUsageUpdated(_ event: TokenUsageUpdatedEvent) async {
        tokenUsageEvents.append(event)
    }
    func didReceiveTurnCompleted(_ event: TurnCompletedEvent) async {
        turnCompletedEvents.append(event)
    }
    func didReceiveRateLimitsUpdated(_ event: RateLimitsUpdatedEvent) async {
        rateLimitsEvents.append(event)
    }
    func didDetectCollabToolCall() async {
        collabToolCallCount += 1
    }
    func didReceiveLoginAuthUrl(_ url: String) async {
        loginAuthUrls.append(url)
    }
    func didCompleteLogin() async {
        loginCompletedCount += 1
    }
}

// MARK: - AppServerClientInitTests

final class AppServerClientInitTests: XCTestCase {

    func test_appServerClient_canBeInstantiated() {
        let client = AppServerClient()
        XCTAssertNotNil(client)
    }

    func test_appServerClient_customInit() {
        let client = AppServerClient(executablePath: "/custom/path", arguments: ["--flag"])
        XCTAssertNotNil(client)
    }

    func test_sendWithTimeout_throwsOnTimeout() async throws {
        let client = AppServerClient(executablePath: "/bin/cat", arguments: [])
        await client.setDelegate(MockAppServerClientDelegate())

        do {
            _ = try await client.sendRaw(
                method: "account/read",
                params: EmptyParams(),
                timeoutSeconds: 0.1
            )
            XCTFail("에러가 발생해야 함")
        } catch AppServerError.timeout, AppServerError.processNotRunning {
            // 정상 — 프로세스 미시작 시 processNotRunning, 시작 후 응답 없으면 timeout
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }
}

// MARK: - CodexEventRouterTests (routing)

final class CodexEventRouterRoutingTests: XCTestCase {

    func makeRouter(delegate: MockAppServerClientDelegate) -> CodexEventRouter {
        CodexEventRouter(delegate: delegate)
    }

    func test_route_outputDelta_callsDelegate() async {
        let delegate = MockAppServerClientDelegate()
        let router = makeRouter(delegate: delegate)
        let json = """
        {"jsonrpc":"2.0","method":"outputDelta","params":{"delta":"Hello","turnId":"t1"}}
        """
        await router.route(jsonLine: json)
        let outputDeltas = await delegate.outputDeltas
        XCTAssertEqual(outputDeltas, ["Hello"])
    }

    func test_route_commandApproval_callsDelegate() async {
        let delegate = MockAppServerClientDelegate()
        let router = makeRouter(delegate: delegate)
        let json = """
        {"jsonrpc":"2.0","method":"item/commandExecution/requestApproval","params":{"id":"ap-1","type":"commandExecution","turnId":"t1","command":"rm -rf"}}
        """
        await router.route(jsonLine: json)
        let approvalRequests = await delegate.approvalRequests
        XCTAssertEqual(approvalRequests.count, 1)
        XCTAssertEqual(approvalRequests.first?.command, "rm -rf")
    }

    func test_route_fileChangeApproval_callsDelegate() async {
        let delegate = MockAppServerClientDelegate()
        let router = makeRouter(delegate: delegate)
        let json = """
        {"jsonrpc":"2.0","method":"item/fileChange/requestApproval","params":{"id":"ap-2","type":"fileChange","turnId":"t1","filePath":"/tmp/x.txt"}}
        """
        await router.route(jsonLine: json)
        let approvalRequests = await delegate.approvalRequests
        XCTAssertEqual(approvalRequests.count, 1)
        XCTAssertEqual(approvalRequests.first?.filePath, "/tmp/x.txt")
    }

    func test_route_tokenUsageUpdated_callsDelegate() async {
        let delegate = MockAppServerClientDelegate()
        let router = makeRouter(delegate: delegate)
        let json = """
        {"jsonrpc":"2.0","method":"thread/tokenUsage/updated","params":{"tokenUsage":{"inputTokens":100,"outputTokens":50,"cachedInputTokens":10}}}
        """
        await router.route(jsonLine: json)
        let tokenUsageEvents = await delegate.tokenUsageEvents
        XCTAssertEqual(tokenUsageEvents.count, 1)
        XCTAssertEqual(tokenUsageEvents.first?.tokenUsage.inputTokens, 100)
    }

    func test_route_turnCompleted_callsDelegate() async {
        let delegate = MockAppServerClientDelegate()
        let router = makeRouter(delegate: delegate)
        let json = """
        {"jsonrpc":"2.0","method":"turn/completed","params":{"turnId":"t1","usage":{"inputTokens":200,"outputTokens":100,"cachedInputTokens":50}}}
        """
        await router.route(jsonLine: json)
        let turnCompletedEvents = await delegate.turnCompletedEvents
        XCTAssertEqual(turnCompletedEvents.count, 1)
        XCTAssertEqual(turnCompletedEvents.first?.turnId, "t1")
    }

    func test_route_collabToolCall_callsDelegate() async {
        let delegate = MockAppServerClientDelegate()
        let router = makeRouter(delegate: delegate)
        let json = """
        {"jsonrpc":"2.0","method":"collabToolCall","params":{}}
        """
        await router.route(jsonLine: json)
        let collabToolCallCount = await delegate.collabToolCallCount
        XCTAssertEqual(collabToolCallCount, 1)
    }

    func test_route_unknownMethod_doesNotCrash() async {
        let delegate = MockAppServerClientDelegate()
        let router = makeRouter(delegate: delegate)
        let json = """
        {"jsonrpc":"2.0","method":"unknown/method","params":{}}
        """
        await router.route(jsonLine: json)
        // No crash, no calls
        let outputDeltas = await delegate.outputDeltas
        XCTAssertEqual(outputDeltas.count, 0)
    }

    func test_route_invalidJSON_doesNotCrash() async {
        let delegate = MockAppServerClientDelegate()
        let router = makeRouter(delegate: delegate)
        await router.route(jsonLine: "not json at all {{{")
        let outputDeltas = await delegate.outputDeltas
        XCTAssertEqual(outputDeltas.count, 0)
    }

    func test_route_rateLimitsUpdated_callsDelegate() async {
        let delegate = MockAppServerClientDelegate()
        let router = makeRouter(delegate: delegate)
        let resetsAt = ISO8601DateFormatter().string(from: Date().addingTimeInterval(3600))
        let json = """
        {"jsonrpc":"2.0","method":"account/rateLimits/updated","params":{"rateLimits":{"primary":{"usedPercent":85.0,"resetsAt":"\(resetsAt)"}}}}
        """
        await router.route(jsonLine: json)
        let rateLimitsEvents = await delegate.rateLimitsEvents
        XCTAssertEqual(rateLimitsEvents.count, 1)
    }
}
