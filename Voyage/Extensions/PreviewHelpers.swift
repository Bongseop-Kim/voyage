#if DEBUG
import Foundation

// MARK: - VoyageAgent preview fixture

extension VoyageAgent {
    static func fixture(
        id: UUID = UUID(),
        name: String = "테스트 에이전트",
        llmKind: LLMKind = .codex,
        status: AgentStatus = .active,
        lastHeartbeatAt: Date? = Date()
    ) -> VoyageAgent {
        VoyageAgent(
            id: id,
            projectId: UUID(),
            name: name,
            llmKind: llmKind,
            heartbeatInterval: 300,
            status: status,
            pauseReason: nil,
            reportsTo: nil,
            authKind: nil,
            lastHeartbeatAt: lastHeartbeatAt
        )
    }
}

// MARK: - PreviewCloudKitStore (previews only, minimal stub)

final class PreviewCloudKitStore: CloudKitStoreProtocol {
    func save(_ project: VoyageProject) async throws {}
    func fetchProject(id: UUID) async throws -> VoyageProject? { nil }
    func fetchAllProjects() async throws -> [VoyageProject] { [] }

    func save(_ agent: VoyageAgent) async throws {}
    func fetchAgent(id: UUID) async throws -> VoyageAgent? { nil }
    func fetchAgents(projectId: UUID) async throws -> [VoyageAgent] { [] }
    func updateAgentStatus(id: UUID, status: AgentStatus, pauseReason: PauseReason?) async throws {}
    func updateAgent(_ agent: VoyageAgent) async throws {}

    func save(_ policy: BudgetPolicy) async throws {}
    func fetchBudgetPolicy(agentId: UUID) async throws -> BudgetPolicy? { nil }

    func insert(_ incident: BudgetIncident) async throws {}

    func save(_ task: VoyageTask) async throws {}
    func fetchTask(id: UUID) async throws -> VoyageTask? { nil }
    func fetchTasks(projectId: UUID) async throws -> [VoyageTask] { [] }

    func fetchApprovalDecision(requestId: UUID) async -> ApprovalDecision? { nil }
    func insertApprovalRequest(_ request: ApprovalRequest) async throws {}
    @discardableResult
    func insertApprovalRequest(
        agentId: UUID, runId: String, kind: ApprovalKind,
        payload: String, triggerKind: ApprovalTriggerKind, toolName: String?
    ) async throws -> ApprovalRequest {
        ApprovalRequest(
            id: UUID(), agentId: agentId, kind: kind, payload: payload,
            status: .pending, triggerKind: triggerKind, toolName: toolName,
            decidedByKind: nil, decidedById: nil, decidedAt: nil,
            decisionNote: nil, createdAt: Date()
        )
    }
    func waitForApprovalDecision(id: UUID, timeout: TimeInterval) async throws -> ApprovalStatus { .pending }
    func updateApprovalRequest(
        id: UUID, status: ApprovalStatus, decidedByKind: DecidedByKind,
        decidedById: String?, decidedAt: Date, decisionNote: String?
    ) async throws {}
    func fetchPendingApprovalRequests(agentId: UUID) async throws -> [ApprovalRequest] { [] }

    func appendLog(
        agentId: UUID, runId: String, stream: LogStream,
        level: LogLevel, payload: String, summary: String?
    ) async throws {}
    func fetchRecentLogs(agentId: UUID, limit: Int) async throws -> [ActivityLog] { [] }

    func upsertTokenUsage(
        runId: String, inputTokens: Int, outputTokens: Int,
        cachedInputTokens: Int, partial: Bool
    ) async throws {}
    @discardableResult
    func insertTokenUsage(
        agentId: UUID, runId: String, provider: TokenProvider,
        inputTokens: Int, outputTokens: Int, cachedInputTokens: Int, partial: Bool
    ) async throws -> TokenUsage {
        TokenUsage(
            id: UUID(), agentId: agentId, runId: runId, provider: provider,
            inputTokens: inputTokens, outputTokens: outputTokens,
            cachedInputTokens: cachedInputTokens, partial: partial,
            recordedAt: Date()
        )
    }

    func save(_ session: AgentSession) async throws {}
    func fetchAgentSession(agentId: UUID) async throws -> AgentSession? { nil }

    func save(_ bundle: AgentInstructionsBundle) async throws {}
    func fetchInstructionsBundle(agentId: UUID) async throws -> AgentInstructionsBundle? { nil }
}
#endif
