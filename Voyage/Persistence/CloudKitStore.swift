import CloudKit

final class CloudKitStore: CloudKitStoreProtocol {
    static let shared = CloudKitStore()

    private let container: CKContainer
    private var db: CKDatabase { container.privateCloudDatabase }
    private let writeQueue: WriteQueue

    init(containerIdentifier: String = "iCloud.ai.voyage") {
        let container = CKContainer(identifier: containerIdentifier)
        self.container = container
        self.writeQueue = WriteQueue(db: container.privateCloudDatabase)
    }

    // MARK: - Project
    func save(_ project: VoyageProject) async throws { try await saveRecord(project.toCKRecord()) }
    func fetchProject(id: UUID) async throws -> VoyageProject? {
        let record = try await db.record(for: CKRecord.ID(recordName: id.uuidString))
        return VoyageProject(record: record)
    }
    func fetchAllProjects() async throws -> [VoyageProject] {
        let query = CKQuery(recordType: VoyageProject.recordType, predicate: NSPredicate(value: true))
        return try await fetchAll(query: query, transform: VoyageProject.init(record:))
    }

    // MARK: - Agent
    func save(_ agent: VoyageAgent) async throws { try await saveRecord(agent.toCKRecord()) }
    func delete(_ agent: VoyageAgent) async throws {
        try await db.deleteRecord(withID: CKRecord.ID(recordName: agent.id.uuidString))
    }
    func fetchAgent(id: UUID) async throws -> VoyageAgent? {
        let record = try await db.record(for: CKRecord.ID(recordName: id.uuidString))
        return VoyageAgent(record: record)
    }
    func fetchAgents(projectId: UUID) async throws -> [VoyageAgent] {
        let query = CKQuery(recordType: VoyageAgent.recordType, predicate: NSPredicate(format: "projectId == %@", projectId.uuidString))
        return try await fetchAll(query: query, transform: VoyageAgent.init(record:))
    }
    func updateAgentStatus(id: UUID, status: AgentStatus, pauseReason: PauseReason?) async throws {
        let record = try await db.record(for: CKRecord.ID(recordName: id.uuidString))
        record["status"] = status.rawValue
        record["pauseReason"] = pauseReason?.rawValue
        try await saveRecord(record)
    }

    // MARK: - BudgetPolicy
    func save(_ policy: BudgetPolicy) async throws { try await saveRecord(policy.toCKRecord()) }
    func fetchBudgetPolicy(agentId: UUID) async throws -> BudgetPolicy? {
        let query = CKQuery(recordType: BudgetPolicy.recordType, predicate: NSPredicate(format: "agentId == %@", agentId.uuidString))
        return try await fetchAll(query: query, transform: BudgetPolicy.init(record:)).first
    }

    // MARK: - BudgetIncident
    func insert(_ incident: BudgetIncident) async throws { try await saveRecord(incident.toCKRecord()) }

    // MARK: - Task
    func save(_ task: VoyageTask) async throws { try await saveRecord(task.toCKRecord()) }
    func fetchTask(id: UUID) async throws -> VoyageTask? {
        let record = try await db.record(for: CKRecord.ID(recordName: id.uuidString))
        return VoyageTask(record: record)
    }
    func fetchTasks(projectId: UUID) async throws -> [VoyageTask] {
        let query = CKQuery(recordType: VoyageTask.recordType, predicate: NSPredicate(format: "projectId == %@", projectId.uuidString))
        return try await fetchAll(query: query, transform: VoyageTask.init(record:))
    }

    // MARK: - ApprovalRequest
    func fetchApprovalDecision(requestId: UUID) async -> ApprovalDecision? {
        guard let record = try? await db.record(for: CKRecord.ID(recordName: requestId.uuidString)),
              let statusRaw = record["status"] as? String,
              let status = ApprovalStatus(rawValue: statusRaw) else {
            return nil
        }
        switch status {
        case .approved: return .approved
        case .rejected:
            let reason = record["rejectReason"] as? String ?? ""
            return .rejected(reason: reason)
        case .pending: return nil
        }
    }

    func insertApprovalRequest(_ request: ApprovalRequest) async throws { try await saveRecord(request.toCKRecord()) }

    @discardableResult
    func insertApprovalRequest(agentId: UUID, runId: String, kind: ApprovalKind,
                               payload: String, triggerKind: ApprovalTriggerKind,
                               toolName: String?) async throws -> ApprovalRequest {
        let request = ApprovalRequest(id: UUID(), agentId: agentId, kind: kind,
                                      payload: payload, status: .pending,
                                      triggerKind: triggerKind, toolName: toolName,
                                      decidedByKind: nil, decidedById: nil,
                                      decidedAt: nil, decisionNote: nil,
                                      createdAt: Date())
        try await saveRecord(request.toCKRecord())
        return request
    }

    func waitForApprovalDecision(id: UUID, timeout: TimeInterval) async throws -> ApprovalStatus {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            try Task.checkCancellation()
            if let request = try await fetchApprovalRequest(id: id),
               request.status != .pending {
                return request.status
            }
            try await Task.sleep(nanoseconds: 2_000_000_000)  // 2초 폴링
        }
        throw ApprovalTimeoutError()
    }

    private func fetchApprovalRequest(id: UUID) async throws -> ApprovalRequest? {
        let record = try? await db.record(for: CKRecord.ID(recordName: id.uuidString))
        return record.flatMap(ApprovalRequest.init(record:))
    }
    func updateApprovalRequest(id: UUID, status: ApprovalStatus, decidedByKind: DecidedByKind, decidedById: String?, decidedAt: Date, decisionNote: String?) async throws {
        let record = try await db.record(for: CKRecord.ID(recordName: id.uuidString))
        record["status"] = status.rawValue
        record["decidedByKind"] = decidedByKind.rawValue
        record["decidedById"] = decidedById
        record["decidedAt"] = decidedAt
        record["decisionNote"] = decisionNote
        try await saveRecord(record)
    }
    func fetchPendingApprovalRequests(agentId: UUID) async throws -> [ApprovalRequest] {
        let predicate = NSPredicate(format: "agentId == %@ AND status == 'pending'", agentId.uuidString)
        let query = CKQuery(recordType: ApprovalRequest.recordType, predicate: predicate)
        return try await fetchAll(query: query, transform: ApprovalRequest.init(record:))
    }

    // MARK: - Agent (full update)
    func updateAgent(_ agent: VoyageAgent) async throws { try await saveRecord(agent.toCKRecord()) }

    // MARK: - ActivityLog
    func appendLog(agentId: UUID, runId: String, stream: LogStream, level: LogLevel, payload: String, summary: String?) async throws {
        let log = ActivityLog(id: UUID(), agentId: agentId, runId: runId, stream: stream, level: level, redactedPayload: payload, summary: summary, createdAt: Date())
        try await saveRecord(log.toCKRecord())
    }
    func fetchRecentLogs(agentId: UUID, limit: Int) async throws -> [ActivityLog] {
        let query = CKQuery(recordType: ActivityLog.recordType, predicate: NSPredicate(format: "agentId == %@", agentId.uuidString))
        query.sortDescriptors = [NSSortDescriptor(key: "createdAt", ascending: false)]
        return try await fetchAll(query: query, resultsLimit: limit, transform: ActivityLog.init(record:))
    }

    // MARK: - TokenUsage
    @discardableResult
    func insertTokenUsage(agentId: UUID, runId: String, provider: TokenProvider,
                          inputTokens: Int, outputTokens: Int, cachedInputTokens: Int,
                          partial: Bool) async throws -> TokenUsage {
        let usage = TokenUsage(id: UUID(), agentId: agentId, runId: runId, provider: provider,
                               inputTokens: inputTokens, outputTokens: outputTokens,
                               cachedInputTokens: cachedInputTokens, partial: partial,
                               recordedAt: Date())
        try await saveRecord(usage.toCKRecord())
        return usage
    }

    func upsertTokenUsage(agentId: UUID, provider: TokenProvider, runId: String, inputTokens: Int, outputTokens: Int, cachedInputTokens: Int, partial: Bool) async throws {
        let predicate = NSPredicate(format: "runId == %@", runId)
        let query = CKQuery(recordType: TokenUsage.recordType, predicate: predicate)
        let existing = try await fetchAll(query: query, resultsLimit: 1, transform: { $0 })
        let record: CKRecord
        if let existingRecord = existing.first {
            existingRecord["inputTokens"] = inputTokens
            existingRecord["outputTokens"] = outputTokens
            existingRecord["cachedInputTokens"] = cachedInputTokens
            existingRecord["partial"] = partial ? 1 : 0
            existingRecord["recordedAt"] = Date()
            record = existingRecord
        } else {
            let newRecord = CKRecord(recordType: TokenUsage.recordType, recordID: CKRecord.ID(recordName: runId))
            newRecord["runId"] = runId
            newRecord["agentId"] = agentId.uuidString
            newRecord["provider"] = provider.rawValue
            newRecord["inputTokens"] = inputTokens
            newRecord["outputTokens"] = outputTokens
            newRecord["cachedInputTokens"] = cachedInputTokens
            newRecord["partial"] = partial ? 1 : 0
            newRecord["recordedAt"] = Date()
            record = newRecord
        }
        try await saveRecord(record)
    }

    // MARK: - AgentSession
    func save(_ session: AgentSession) async throws { try await saveRecord(session.toCKRecord()) }
    func fetchAgentSession(agentId: UUID) async throws -> AgentSession? {
        let query = CKQuery(recordType: AgentSession.recordType, predicate: NSPredicate(format: "agentId == %@", agentId.uuidString))
        return try await fetchAll(query: query, transform: AgentSession.init(record:)).first
    }

    // MARK: - AgentInstructionsBundle
    func save(_ bundle: AgentInstructionsBundle) async throws { try await saveRecord(bundle.toCKRecord()) }
    func fetchInstructionsBundle(agentId: UUID) async throws -> AgentInstructionsBundle? {
        let query = CKQuery(recordType: AgentInstructionsBundle.recordType, predicate: NSPredicate(format: "agentId == %@", agentId.uuidString))
        return try await fetchAll(query: query, transform: AgentInstructionsBundle.init(record:)).first
    }

    // MARK: - TokenUsage with retry
    func saveTokenUsageWithRetry(
        _ usage: TokenUsage,
        onAttempt: (() -> Void)? = nil,
        retryPolicy: RetryPolicy = .default
    ) async throws {
        try await retryPolicy.run {
            onAttempt?()
            try await self.upsertTokenUsage(
                agentId: usage.agentId,
                provider: usage.provider,
                runId: usage.runId,
                inputTokens: usage.inputTokens,
                outputTokens: usage.outputTokens,
                cachedInputTokens: usage.cachedInputTokens,
                partial: usage.partial
            )
        }
    }

    // MARK: - Private Helpers
    private func saveRecord(_ record: CKRecord) async throws {
        do {
            try await db.save(record)
        } catch {
            await writeQueue.enqueue(record)
            throw error
        }
    }

    private func fetchAll<T>(
        query: CKQuery,
        resultsLimit: Int = CKQueryOperation.maximumResults,
        transform: (CKRecord) -> T?
    ) async throws -> [T] {
        var results: [T] = []
        var cursor: CKQueryOperation.Cursor? = nil
        repeat {
            let (matchResults, nextCursor) = cursor == nil
                ? try await db.records(matching: query, resultsLimit: resultsLimit)
                : try await db.records(continuingMatchFrom: cursor!)
            for (_, result) in matchResults {
                if let record = try? result.get(), let item = transform(record) {
                    results.append(item)
                }
            }
            cursor = nextCursor
        } while cursor != nil && results.count < resultsLimit
        return Array(results.prefix(resultsLimit))
    }
}

// MARK: - CKAccountStatusMonitor

/// CKAccountStatus 변경을 감지해 WriteQueueProtocol을 재시도 트리거한다.
final class CKAccountStatusMonitor {

    private let writeQueue: any WriteQueueProtocol
    private var observer: NSObjectProtocol?

    init(writeQueue: any WriteQueueProtocol) {
        self.writeQueue = writeQueue
    }

    func startObserving(container: CKContainer) {
        observer = NotificationCenter.default.addObserver(
            forName: .CKAccountChanged,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task {
                let status = try? await container.accountStatus()
                if status == .available {
                    await self?.writeQueue.retryAll()
                }
            }
        }
    }

    func stopObserving() {
        if let obs = observer {
            NotificationCenter.default.removeObserver(obs)
            observer = nil
        }
    }

    /// 테스트 전용: accountStatus 변경을 직접 처리한다.
    func handleAccountStatusChange(to status: CKAccountStatus) async {
        if status == .available {
            await writeQueue.retryAll()
        }
    }
}
