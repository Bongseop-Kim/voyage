import Foundation
@testable import Voyage

// MARK: - MockCloudKitStore (full stub with call tracking for ViewModel tests)

final class ViewModelMockStore: CloudKitStoreProtocol {

    // MARK: Stubs

    var stubbedAgents: [VoyageAgent] = []
    var stubbedBundle: AgentInstructionsBundle?
    var stubbedBudgetPolicy: BudgetPolicy?
    var stubbedLogs: [ActivityLog] = []

    // MARK: Call tracking

    var didSaveAgent = false
    var didSaveBudgetPolicy = false
    var didSaveBundle = false

    // MARK: Last-saved payloads (for assertion)

    var lastSavedAgent: VoyageAgent?
    var lastSavedBudgetPolicy: BudgetPolicy?
    var lastSavedBundle: AgentInstructionsBundle?

    // MARK: - Project

    // MVP 단일 프로젝트 — AgentListViewModel.load()가 프로젝트 목록을 먼저 조회하므로
    // stubbedAgents가 있을 때 기본 프로젝트를 반환한다.
    private let defaultProject = VoyageProject(
        id: UUID(), name: "테스트 프로젝트", goal: "", stack: "", context: "", createdAt: Date()
    )

    func save(_ project: VoyageProject) async throws {}
    func fetchProject(id: UUID) async throws -> VoyageProject? { nil }
    func fetchAllProjects() async throws -> [VoyageProject] {
        stubbedAgents.isEmpty ? [] : [defaultProject]
    }

    // MARK: - Agent

    func save(_ agent: VoyageAgent) async throws { didSaveAgent = true; lastSavedAgent = agent }
    func fetchAgent(id: UUID) async throws -> VoyageAgent? { stubbedAgents.first { $0.id == id } }
    func fetchAgents(projectId: UUID) async throws -> [VoyageAgent] { stubbedAgents }
    func updateAgentStatus(id: UUID, status: AgentStatus, pauseReason: PauseReason?) async throws {}
    func updateAgent(_ agent: VoyageAgent) async throws {}

    // MARK: - BudgetPolicy

    func save(_ policy: BudgetPolicy) async throws { didSaveBudgetPolicy = true; lastSavedBudgetPolicy = policy }
    func fetchBudgetPolicy(agentId: UUID) async throws -> BudgetPolicy? { stubbedBudgetPolicy }

    // MARK: - BudgetIncident

    func insert(_ incident: BudgetIncident) async throws {}

    // MARK: - Task

    func save(_ task: VoyageTask) async throws {}
    func fetchTask(id: UUID) async throws -> VoyageTask? { nil }
    func fetchTasks(projectId: UUID) async throws -> [VoyageTask] { [] }

    // MARK: - ApprovalRequest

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

    // MARK: - ActivityLog

    func appendLog(
        agentId: UUID, runId: String, stream: LogStream,
        level: LogLevel, payload: String, summary: String?
    ) async throws {}
    func fetchRecentLogs(agentId: UUID, limit: Int) async throws -> [ActivityLog] { stubbedLogs }

    // MARK: - TokenUsage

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

    // MARK: - AgentSession

    func save(_ session: AgentSession) async throws {}
    func fetchAgentSession(agentId: UUID) async throws -> AgentSession? { nil }

    // MARK: - AgentInstructionsBundle

    func save(_ bundle: AgentInstructionsBundle) async throws {
        didSaveBundle = true
        lastSavedBundle = bundle
        stubbedBundle = bundle
    }
    func fetchInstructionsBundle(agentId: UUID) async throws -> AgentInstructionsBundle? { stubbedBundle }
}
