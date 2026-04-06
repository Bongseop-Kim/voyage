// VoyageTests/EngineTests/ApprovalWaiterTests.swift
import XCTest
@testable import Voyage

final class ApprovalWaiterTests: XCTestCase {

    func test_approvalDecision_approved_isCorrect() {
        let decision = ApprovalDecision.approved
        if case .approved = decision {
            // 통과
        } else {
            XCTFail("expected .approved")
        }
    }

    func test_approvalDecision_rejected_hasReason() {
        let decision = ApprovalDecision.rejected(reason: "위험한 명령어")
        if case .rejected(let reason) = decision {
            XCTAssertEqual(reason, "위험한 명령어")
        } else {
            XCTFail("expected .rejected")
        }
    }

    func test_approvalDecision_timedOut_isDistinct() {
        let decision = ApprovalDecision.timedOut
        if case .timedOut = decision {
            // 통과
        } else {
            XCTFail("expected .timedOut")
        }
    }

    func test_waitForDecision_immediateApproval_returnsApproved() async {
        let mockStore = MockCKApprovalStore()
        let waiter = ApprovalWaiter(cloudKitStore: mockStore)
        let requestId = UUID()

        await mockStore.setDecision(.approved, for: requestId)

        let decision = await waiter.waitForDecision(requestId: requestId, timeout: 5.0)
        XCTAssertEqual(decision, .approved)
    }

    func test_waitForDecision_timeout_returnsTimedOut() async {
        let mockStore = MockCKApprovalStore()
        let waiter = ApprovalWaiter(cloudKitStore: mockStore)
        let requestId = UUID()

        let decision = await waiter.waitForDecision(requestId: requestId, timeout: 0.1)
        XCTAssertEqual(decision, .timedOut)
    }

    func test_waitForDecision_rejected_returnsRejected() async {
        let mockStore = MockCKApprovalStore()
        let waiter = ApprovalWaiter(cloudKitStore: mockStore)
        let requestId = UUID()

        await mockStore.setDecision(.rejected(reason: "사용자 거절"), for: requestId)

        let decision = await waiter.waitForDecision(requestId: requestId, timeout: 5.0)
        if case .rejected(let reason) = decision {
            XCTAssertEqual(reason, "사용자 거절")
        } else {
            XCTFail("expected .rejected, got \(decision)")
        }
    }
}

// MARK: - Mock

actor MockCKApprovalStore: CloudKitStoreProtocol {
    var decisions: [UUID: ApprovalDecision] = [:]

    func setDecision(_ decision: ApprovalDecision, for requestId: UUID) {
        decisions[requestId] = decision
    }

    func fetchApprovalDecision(requestId: UUID) async -> ApprovalDecision? {
        return decisions[requestId]
    }

    // MARK: - Protocol stubs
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
    func insertApprovalRequest(_ request: ApprovalRequest) async throws {}
    func insertApprovalRequest(agentId: UUID, runId: String, kind: ApprovalKind,
                               payload: String, triggerKind: ApprovalTriggerKind,
                               toolName: String?) async throws -> ApprovalRequest {
        ApprovalRequest(id: UUID(), agentId: agentId, kind: kind, payload: payload,
                        status: .pending, triggerKind: triggerKind, toolName: toolName,
                        decidedByKind: nil, decidedById: nil, decidedAt: nil,
                        decisionNote: nil, createdAt: Date())
    }
    func waitForApprovalDecision(id: UUID, timeout: TimeInterval) async throws -> ApprovalStatus { .approved }
    func updateApprovalRequest(id: UUID, status: ApprovalStatus, decidedByKind: DecidedByKind,
                               decidedById: String?, decidedAt: Date, decisionNote: String?) async throws {}
    func fetchPendingApprovalRequests(agentId: UUID) async throws -> [ApprovalRequest] { [] }
    func appendLog(agentId: UUID, runId: String, stream: LogStream, level: LogLevel,
                   payload: String, summary: String?) async throws {}
    func fetchRecentLogs(agentId: UUID, limit: Int) async throws -> [ActivityLog] { [] }
    func upsertTokenUsage(runId: String, inputTokens: Int, outputTokens: Int,
                          cachedInputTokens: Int, partial: Bool) async throws {}
    func insertTokenUsage(agentId: UUID, runId: String, provider: TokenProvider,
                          inputTokens: Int, outputTokens: Int, cachedInputTokens: Int,
                          partial: Bool) async throws -> TokenUsage {
        TokenUsage(id: UUID(), agentId: agentId, runId: runId, provider: provider,
                   inputTokens: inputTokens, outputTokens: outputTokens,
                   cachedInputTokens: cachedInputTokens, partial: partial, recordedAt: Date())
    }
    func updateAgent(_ agent: VoyageAgent) async throws {}
    func save(_ session: AgentSession) async throws {}
    func fetchAgentSession(agentId: UUID) async throws -> AgentSession? { nil }
    func save(_ bundle: AgentInstructionsBundle) async throws {}
    func fetchInstructionsBundle(agentId: UUID) async throws -> AgentInstructionsBundle? { nil }
}

extension ApprovalDecision: Equatable {
    public static func == (lhs: ApprovalDecision, rhs: ApprovalDecision) -> Bool {
        switch (lhs, rhs) {
        case (.approved, .approved): return true
        case (.timedOut, .timedOut): return true
        case (.rejected(let l), .rejected(let r)): return l == r
        default: return false
        }
    }
}
