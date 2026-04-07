// Voyage/Engine/AgentActor.swift
import Foundation

enum AgentActorError: Error, Equatable {
    case turnAlreadyRunning
}


actor AgentActor: AppServerClientDelegate, AgentActorProtocol {

    // MARK: - HeartbeatScheduler compatibility
    private(set) var isBusy: Bool = false
    let agentId: UUID

    // MARK: - Dependencies
    private let store: any CloudKitStoreProtocol
    private var appServerClient: (any AppServerClientProtocol)?

    // MARK: - State
    private(set) var lastKnownCumulativeUsage: CodexTokenSnapshot?
    private var currentThreadId: String?
    private var currentTurnId: String?
    private var currentRunId: String = UUID().uuidString

    // MARK: - OutputDelta Buffer
    private let outputDeltaBuffer = OutputDeltaBuffer()

    // MARK: - Budget
    private var budgetPolicy: BudgetPolicy?
    private var accumulatedInputTokens: Int = 0
    private var accumulatedOutputTokens: Int = 0

    // MARK: - Init
    init(agentId: UUID, store: any CloudKitStoreProtocol) {
        self.agentId = agentId
        self.store = store
    }

    func setClient(_ client: any AppServerClientProtocol) {
        self.appServerClient = client
    }

    func setCurrentTurn(threadId: String, turnId: String) {
        self.currentThreadId = threadId
        self.currentTurnId = turnId
    }

    func setBudgetPolicy(_ policy: BudgetPolicy) {
        self.budgetPolicy = policy
    }

    // MARK: - HeartbeatScheduler compat methods

    func startTurn(context: String) async throws {
        guard !isBusy else { throw AgentActorError.turnAlreadyRunning }
        currentRunId = UUID().uuidString
        isBusy = true
        do {
            if let client = appServerClient as? any AppServerClientProtocol,
               let threadId = currentThreadId {
                let turnId = try await client.sendTurnStart(threadId: threadId, contextText: context)
                currentTurnId = turnId
            } else {
                // No client or no thread — turn not actually dispatched, release lock
                isBusy = false
            }
        } catch {
            isBusy = false
            throw error
        }
        // isBusy stays true until didReceiveTurnCompleted fires
    }

    func interrupt() async throws {
        guard isBusy else { return }
        await handleSleepSignal()
    }

    // MARK: - AppServerClientDelegate

    func didReceiveOutputDelta(_ event: OutputDeltaEvent) async {
        let redacted = RedactionFilter.redact(event.delta)
        try? await store.appendLog(
            agentId: agentId,
            runId: currentRunId,
            stream: .output,
            level: .info,
            payload: redacted,
            summary: nil
        )
        outputDeltaBuffer.append(event.delta)
    }

    func didReceiveApprovalRequest(_ event: RequestApprovalEvent) async {
        let triggerKind: ApprovalTriggerKind = event.type == "fileChange"
            ? .fileChange
            : .commandExecution

        let approval = ApprovalRequest(
            id: UUID(),
            agentId: agentId,
            kind: .other,
            payload: event.command ?? event.filePath ?? "",
            status: .pending,
            triggerKind: triggerKind,
            toolName: nil,
            decidedByKind: nil,
            decidedById: nil,
            decidedAt: nil,
            decisionNote: nil,
            createdAt: Date()
        )
        try? await store.insertApprovalRequest(approval)
    }

    func didReceiveTokenUsageUpdated(_ event: TokenUsageUpdatedEvent) async {
        let snapshot = event.tokenUsage

        // Calculate delta from last known cumulative usage
        let deltaInput = max(0, snapshot.inputTokens - (lastKnownCumulativeUsage?.inputTokens ?? 0))
        let deltaOutput = max(0, snapshot.outputTokens - (lastKnownCumulativeUsage?.outputTokens ?? 0))

        // Accumulate session totals
        accumulatedInputTokens += deltaInput
        accumulatedOutputTokens += deltaOutput

        lastKnownCumulativeUsage = snapshot

        try? await store.upsertTokenUsage(
            runId: currentRunId,
            inputTokens: snapshot.inputTokens,
            outputTokens: snapshot.outputTokens,
            cachedInputTokens: snapshot.cachedInputTokens,
            partial: false
        )

        // BudgetPolicy hard stop check
        if let policy = budgetPolicy,
           policy.hardStopEnabled,
           (accumulatedInputTokens + accumulatedOutputTokens) >= policy.limitTokens,
           let client = appServerClient,
           let threadId = currentThreadId,
           let turnId = currentTurnId {
            try? await client.sendTurnInterrupt(threadId: threadId, turnId: turnId)
        }
    }

    func didReceiveTurnCompleted(_ event: TurnCompletedEvent) async {
        if let usage = event.usage {
            try? await store.upsertTokenUsage(
                runId: currentRunId,
                inputTokens: usage.inputTokens,
                outputTokens: usage.outputTokens,
                cachedInputTokens: usage.cachedInputTokens,
                partial: false
            )
        } else if let last = lastKnownCumulativeUsage {
            try? await store.upsertTokenUsage(
                runId: currentRunId,
                inputTokens: last.inputTokens,
                outputTokens: last.outputTokens,
                cachedInputTokens: last.cachedInputTokens,
                partial: false
            )
        }

        // HeartbeatRunSummary: 마지막 500자를 summary로 저장 (redaction 적용)
        let summary = outputDeltaBuffer.extractSummary()
        if !summary.isEmpty {
            let redactedSummary = RedactionFilter.redact(summary)
            try? await store.appendLog(
                agentId: agentId,
                runId: currentRunId,
                stream: .output,
                level: .info,
                payload: "",
                summary: redactedSummary
            )
        }

        lastKnownCumulativeUsage = nil
        currentTurnId = nil
        isBusy = false
        accumulatedInputTokens = 0
        accumulatedOutputTokens = 0
    }

    func didReceiveRateLimitsUpdated(_ event: RateLimitsUpdatedEvent) async {
        let limits = event.rateLimits
        guard limits.isOverThreshold else { return }

        try? await store.appendLog(
            agentId: agentId,
            runId: currentRunId,
            stream: .system,
            level: .warn,
            payload: "ChatGPT rate limit 임박 (usedPercent: \(limits.primary.usedPercent)%)",
            summary: nil
        )
    }

    func didDetectCollabToolCall() async {
        try? await store.appendLog(
            agentId: agentId,
            runId: currentRunId,
            stream: .system,
            level: .warn,
            payload: "Codex 내장 subagent 감지. MVP 미지원, 로그만 기록.",
            summary: nil
        )
    }

    func didReceiveLoginAuthUrl(_ url: String) async {}
    func didCompleteLogin() async {}

    // MARK: - AgentActorProtocol
    func interruptForSleep(partialUsage: TokenUsage?) async {
        if let usage = partialUsage {
            lastKnownCumulativeUsage = CodexTokenSnapshot(
                inputTokens: usage.inputTokens,
                outputTokens: usage.outputTokens,
                cachedInputTokens: usage.cachedInputTokens
            )
        }
        await handleSleepSignal()
    }

    // MARK: - SleepWatcher
    func handleSleepSignal() async {
        if let last = lastKnownCumulativeUsage {
            try? await store.upsertTokenUsage(
                runId: currentRunId,
                inputTokens: last.inputTokens,
                outputTokens: last.outputTokens,
                cachedInputTokens: last.cachedInputTokens,
                partial: true
            )
        }

        if let client = appServerClient,
           let threadId = currentThreadId,
           let turnId = currentTurnId {
            try? await client.sendTurnInterrupt(threadId: threadId, turnId: turnId)
        }
    }
}
