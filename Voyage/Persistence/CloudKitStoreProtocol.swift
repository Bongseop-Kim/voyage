// Voyage/Persistence/CloudKitStoreProtocol.swift
import Foundation

protocol CloudKitStoreProtocol {
    // MARK: - Project
    func save(_ project: VoyageProject) async throws
    func fetchProject(id: UUID) async throws -> VoyageProject?
    func fetchAllProjects() async throws -> [VoyageProject]

    // MARK: - Agent
    func save(_ agent: VoyageAgent) async throws
    func delete(_ agent: VoyageAgent) async throws
    func fetchAgent(id: UUID) async throws -> VoyageAgent?
    func fetchAgents(projectId: UUID) async throws -> [VoyageAgent]
    func updateAgentStatus(id: UUID, status: AgentStatus, pauseReason: PauseReason?) async throws

    // MARK: - BudgetPolicy
    func save(_ policy: BudgetPolicy) async throws
    func fetchBudgetPolicy(agentId: UUID) async throws -> BudgetPolicy?

    // MARK: - BudgetIncident
    func insert(_ incident: BudgetIncident) async throws

    // MARK: - Task
    func save(_ task: VoyageTask) async throws
    func fetchTask(id: UUID) async throws -> VoyageTask?
    func fetchTasks(projectId: UUID) async throws -> [VoyageTask]

    // MARK: - ApprovalRequest
    /// ApprovalRequest의 현재 결정을 1회 조회한다. pending이면 nil 반환.
    func fetchApprovalDecision(requestId: UUID) async -> ApprovalDecision?
    func insertApprovalRequest(_ request: ApprovalRequest) async throws
    @discardableResult
    func insertApprovalRequest(agentId: UUID, runId: String, kind: ApprovalKind,
                               payload: String, triggerKind: ApprovalTriggerKind,
                               toolName: String?) async throws -> ApprovalRequest
    func waitForApprovalDecision(id: UUID, timeout: TimeInterval) async throws -> ApprovalStatus
    func updateApprovalRequest(
        id: UUID,
        status: ApprovalStatus,
        decidedByKind: DecidedByKind,
        decidedById: String?,
        decidedAt: Date,
        decisionNote: String?
    ) async throws
    func fetchPendingApprovalRequests(agentId: UUID) async throws -> [ApprovalRequest]

    // MARK: - ActivityLog
    func appendLog(agentId: UUID, runId: String, stream: LogStream, level: LogLevel, payload: String, summary: String?) async throws
    func fetchRecentLogs(agentId: UUID, limit: Int) async throws -> [ActivityLog]

    // MARK: - TokenUsage
    func upsertTokenUsage(agentId: UUID, provider: TokenProvider, runId: String, inputTokens: Int, outputTokens: Int, cachedInputTokens: Int, partial: Bool) async throws
    @discardableResult
    func insertTokenUsage(agentId: UUID, runId: String, provider: TokenProvider,
                          inputTokens: Int, outputTokens: Int, cachedInputTokens: Int,
                          partial: Bool) async throws -> TokenUsage

    // MARK: - Agent (full update)
    func updateAgent(_ agent: VoyageAgent) async throws

    // MARK: - AgentSession
    func save(_ session: AgentSession) async throws
    func fetchAgentSession(agentId: UUID) async throws -> AgentSession?

    // MARK: - AgentInstructionsBundle
    func save(_ bundle: AgentInstructionsBundle) async throws
    func fetchInstructionsBundle(agentId: UUID) async throws -> AgentInstructionsBundle?
}
