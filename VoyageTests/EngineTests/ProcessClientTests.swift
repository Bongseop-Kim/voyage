// VoyageTests/EngineTests/ProcessClientTests.swift
import XCTest
@testable import Voyage

// MARK: - MockStoreV4 (Plan 4 CloudKitStoreProtocol 준수)

actor MockStoreV4: CloudKitStoreProtocol {
    var appendedLogs: [(level: LogLevel, payload: String)] = []
    var insertedTokenUsages: [TokenUsage] = []
    var insertedApprovalRequests: [ApprovalRequest] = []

    // MARK: Plan 4 methods
    func appendLog(agentId: UUID, runId: String, stream: LogStream,
                   level: LogLevel, payload: String, summary: String?) async throws {
        appendedLogs.append((level: level, payload: payload))
    }

    func insertTokenUsage(agentId: UUID, runId: String, provider: TokenProvider,
                          inputTokens: Int, outputTokens: Int,
                          cachedInputTokens: Int, partial: Bool) async throws -> TokenUsage {
        let usage = TokenUsage(id: UUID(), agentId: agentId, runId: runId,
                               provider: provider, inputTokens: inputTokens,
                               outputTokens: outputTokens, cachedInputTokens: cachedInputTokens,
                               partial: partial, recordedAt: Date())
        insertedTokenUsages.append(usage)
        return usage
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
        insertedApprovalRequests.append(req)
        return req
    }

    func waitForApprovalDecision(id: UUID, timeout: TimeInterval) async throws -> ApprovalStatus {
        return .approved
    }

    func fetchApprovalDecision(requestId: UUID) async -> ApprovalDecision? { nil }

    // MARK: Existing protocol stubs
    func upsertTokenUsage(runId: String, inputTokens: Int, outputTokens: Int,
                          cachedInputTokens: Int, partial: Bool) async throws {}
    func insertApprovalRequest(_ request: ApprovalRequest) async throws {}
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

// MARK: - GeminiEvent 파싱 단위 테스트

final class GeminiEventParsingTests: XCTestCase {

    func test_parseMessageEvent() throws {
        let json = """
        {"type":"message","content":"에이전트가 작업을 시작합니다."}
        """
        let event = try JSONDecoder().decode(GeminiEvent.self, from: Data(json.utf8))
        XCTAssertEqual(event.type, "message")
        XCTAssertNotNil(event.content)
    }

    func test_parseResultEvent_withStats() throws {
        let json = """
        {
          "type": "result",
          "status": "success",
          "stats": {
            "total_tokens": 1234,
            "input_tokens": 800,
            "output_tokens": 434,
            "duration_ms": 2100,
            "tool_calls": 3
          }
        }
        """
        let event = try JSONDecoder().decode(GeminiEvent.self, from: Data(json.utf8))
        XCTAssertEqual(event.type, "result")
        XCTAssertEqual(event.stats?.total_tokens, 1234)
        XCTAssertEqual(event.stats?.input_tokens, 800)
        XCTAssertEqual(event.stats?.output_tokens, 434)
    }

    func test_parseResultEvent_missingInputTokens() throws {
        // 구버전 CLI: input_tokens 없음
        let json = """
        {"type":"result","stats":{"total_tokens":500,"output_tokens":200}}
        """
        let event = try JSONDecoder().decode(GeminiEvent.self, from: Data(json.utf8))
        XCTAssertNil(event.stats?.input_tokens)
        XCTAssertEqual(event.stats?.total_tokens, 500)
    }

    func test_parseErrorEvent() throws {
        let json = """
        {"type":"error","message":"Tool execution failed"}
        """
        let event = try JSONDecoder().decode(GeminiEvent.self, from: Data(json.utf8))
        XCTAssertEqual(event.type, "error")
        XCTAssertEqual(event.message, "Tool execution failed")
    }

    func test_cachedInputTokens_calculation() {
        // cachedInputTokens = total_tokens - input_tokens - output_tokens
        let stats = GeminiStats(total_tokens: 1000, input_tokens: 600,
                                output_tokens: 300, duration_ms: nil, tool_calls: nil)
        let cached = ProcessClient.calculateCachedInputTokens(stats: stats)
        XCTAssertEqual(cached, 100)  // 1000 - 600 - 300
    }

    func test_cachedInputTokens_nilInputTokens_returnsZero() {
        let stats = GeminiStats(total_tokens: 500, input_tokens: nil,
                                output_tokens: 200, duration_ms: nil, tool_calls: nil)
        let cached = ProcessClient.calculateCachedInputTokens(stats: stats)
        XCTAssertEqual(cached, 0)
    }

    func test_cachedInputTokens_negativeClampedToZero() {
        // 역산 결과가 음수인 경우 (데이터 오류) → 0으로 clamp
        let stats = GeminiStats(total_tokens: 100, input_tokens: 80,
                                output_tokens: 80, duration_ms: nil, tool_calls: nil)
        let cached = ProcessClient.calculateCachedInputTokens(stats: stats)
        XCTAssertEqual(cached, 0)
    }
}

// MARK: - ProcessClient 통합 테스트 (실제 프로세스 spawn 없이 JSONL 파이프 테스트)

final class ProcessClientJSONLTests: XCTestCase {

    func test_processJSONLLines_appendsLogsForMessageEvent() async throws {
        let store = MockStoreV4()
        let agentId = UUID()
        let runId = "test-run-001"

        let lines = [
            #"{"type":"init","content":"세션 시작"}"#,
            #"{"type":"message","content":"작업을 분석합니다."}"#,
            #"{"type":"tool_use","content":{"name":"read_file"}}"#,
            #"{"type":"tool_result","content":"파일 내용"}"#,
        ]

        let client = ProcessClient(agentId: agentId, runId: runId, store: store,
                                   maxTokensPerRun: nil)
        for line in lines {
            await client.processJSONLLine(line)
        }

        // init, message, tool_use, tool_result 4개 모두 appendLog 호출됨
        let logs = await store.appendedLogs
        XCTAssertEqual(logs.count, 4)
        XCTAssertTrue(logs.allSatisfy { $0.level == .info })
    }

    func test_processJSONLLines_errorEvent_appendsWarnLog() async throws {
        let store = MockStoreV4()
        let client = ProcessClient(agentId: UUID(), runId: "run-002", store: store,
                                   maxTokensPerRun: nil)

        let errorLine = #"{"type":"error","message":"connection timeout"}"#
        await client.processJSONLLine(errorLine)

        let logs = await store.appendedLogs
        XCTAssertEqual(logs.count, 1)
        XCTAssertEqual(logs[0].level, .warn)
    }

    func test_processJSONLLines_resultEvent_insertsTokenUsage() async throws {
        let store = MockStoreV4()
        let agentId = UUID()
        let client = ProcessClient(agentId: agentId, runId: "run-003", store: store,
                                   maxTokensPerRun: nil)

        let resultLine = """
        {"type":"result","stats":{"total_tokens":1234,"input_tokens":800,"output_tokens":434}}
        """
        await client.processJSONLLine(resultLine)

        let usages = await store.insertedTokenUsages
        XCTAssertEqual(usages.count, 1)
        let usage = usages[0]
        XCTAssertEqual(usage.inputTokens, 800)
        XCTAssertEqual(usage.outputTokens, 434)
        XCTAssertEqual(usage.cachedInputTokens, 0)   // 1234 - 800 - 434 = 0
        XCTAssertFalse(usage.partial)
    }

    func test_processJSONLLines_resultEvent_noStats_insertsPartialTokenUsage() async throws {
        let store = MockStoreV4()
        let client = ProcessClient(agentId: UUID(), runId: "run-004", store: store,
                                   maxTokensPerRun: nil)

        let resultLine = #"{"type":"result","status":"error"}"#
        await client.processJSONLLine(resultLine)

        let usages = await store.insertedTokenUsages
        XCTAssertEqual(usages.count, 1)
        XCTAssertTrue(usages[0].partial)
    }

    func test_processJSONLLines_redactionApplied() async throws {
        let store = MockStoreV4()
        let client = ProcessClient(agentId: UUID(), runId: "run-005", store: store,
                                   maxTokensPerRun: nil)

        let sensitiveContent = "API key: sk-proj-supersecretkey1234567890ABCDE"
        let line = """
        {"type":"message","content":"\(sensitiveContent)"}
        """
        await client.processJSONLLine(line)

        let logs = await store.appendedLogs
        XCTAssertEqual(logs.count, 1)
        XCTAssertFalse(logs[0].payload.contains("sk-proj-supersecretkey1234567890ABCDE"))
        XCTAssertTrue(logs[0].payload.contains("[REDACTED]"))
    }

    func test_maxTokensPerRun_exceeded_terminates() async throws {
        let store = MockStoreV4()
        let terminateExpectation = XCTestExpectation(description: "terminate called")
        let client = ProcessClient(agentId: UUID(), runId: "run-006", store: store,
                                   maxTokensPerRun: 100,
                                   onTerminate: { terminateExpectation.fulfill() })

        // total_tokens: 150 → maxTokensPerRun(100) 초과
        let resultLine = """
        {"type":"result","stats":{"total_tokens":150,"input_tokens":100,"output_tokens":50}}
        """
        await client.processJSONLLine(resultLine)

        await fulfillment(of: [terminateExpectation], timeout: 1.0)
    }
}
