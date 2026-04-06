// Voyage/Persistence/CloudKitStoreProtocol.swift
import Foundation

protocol CloudKitStoreProtocol {
    // MARK: - Project
    func save(_ project: VoyageProject) async throws
    func fetchProject(id: UUID) async throws -> VoyageProject?
    func fetchAllProjects() async throws -> [VoyageProject]

    // MARK: - Agent
    func save(_ agent: VoyageAgent) async throws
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
    func insertApprovalRequest(_ request: ApprovalRequest) async throws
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
    func appendLog(_ log: ActivityLog) async throws
    func fetchRecentLogs(agentId: UUID, limit: Int) async throws -> [ActivityLog]

    // MARK: - TokenUsage
    func upsertTokenUsage(_ usage: TokenUsage) async throws

    // MARK: - AgentSession
    func save(_ session: AgentSession) async throws
    func fetchAgentSession(agentId: UUID) async throws -> AgentSession?

    // MARK: - AgentInstructionsBundle
    func save(_ bundle: AgentInstructionsBundle) async throws
    func fetchInstructionsBundle(agentId: UUID) async throws -> AgentInstructionsBundle?
}
