import Foundation

struct HeartbeatContext {
    let runId: String
    let budgetRemaining: Int
    let taskList: String
    let recentLogs: String
}

actor HeartbeatScheduler {

    static let maxConcurrentAgents = 5

    private var agents: [UUID: AgentActor] = [:]
    private var scheduleTasks: [UUID: Task<Void, Never>] = [:]
    private var reservedSlots: Set<UUID> = []

    private let contextBuilder: ContextBuilder
    private let contextProvider: @Sendable (UUID) async -> HeartbeatContext

    var agentCount: Int { agents.count }

    init(
        contextBuilder: ContextBuilder = ContextBuilder(),
        contextProvider: @escaping @Sendable (UUID) async -> HeartbeatContext = { id in
            HeartbeatContext(runId: UUID().uuidString, budgetRemaining: 0, taskList: "", recentLogs: "")
        }
    ) {
        self.contextBuilder = contextBuilder
        self.contextProvider = contextProvider
    }

    func register(_ agentId: UUID, actor: AgentActor) {
        scheduleTasks[agentId]?.cancel()
        agents[agentId] = actor
        startScheduleLoop(for: agentId, actor: actor)
    }

    func unregister(agentId: UUID) {
        scheduleTasks[agentId]?.cancel()
        scheduleTasks[agentId] = nil
        agents[agentId] = nil
    }

    func canStartTurn() async -> Bool {
        var activeCount = 0
        for actor in agents.values {
            if await actor.isBusy { activeCount += 1 }
        }
        return activeCount < HeartbeatScheduler.maxConcurrentAgents
    }

    /// 슬롯을 원자적으로 예약한다. 상한 초과 시 false 반환.
    func reserveSlot(forAgent agentId: UUID) -> Bool {
        guard reservedSlots.count < HeartbeatScheduler.maxConcurrentAgents else { return false }
        reservedSlots.insert(agentId)
        return true
    }

    func releaseSlot(forAgent agentId: UUID) {
        reservedSlots.remove(agentId)
    }

    func pauseAll() async {
        for actor in agents.values {
            if await actor.isBusy {
                try? await actor.interrupt()
            }
        }
    }

    func fireTurn(for actor: AgentActor) async throws {
        let agentId = await actor.agentId
        let ctx = await contextProvider(agentId)
        let prompt = contextBuilder.buildHeartbeatPrompt(
            agentId: agentId,
            runId: ctx.runId,
            budgetRemaining: ctx.budgetRemaining,
            taskList: ctx.taskList,
            recentLogs: ctx.recentLogs
        )
        try await actor.startTurn(context: prompt)
    }

    // MARK: - SleepWatcher 연결

    /// SleepWatcher를 초기화하고 모든 AgentActor에 sleep 인터럽트를 연결한다.
    func setupSleepWatcher(_ watcher: SleepWatcher) {
        watcher.startObserving(
            onSleep: { [weak self] in
                Task { await self?.handleSystemSleep() }
            },
            onWake: {
                // Wake 시 자동 재개 없음 — iPhone 수동 Resume 대기
            }
        )
    }

    private func handleSystemSleep() async {
        for actor in agents.values {
            await actor.interruptForSleep(partialUsage: nil)
        }
    }

    private func startScheduleLoop(for agentId: UUID, actor: AgentActor) {
        let task = Task { [contextBuilder, contextProvider] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: 3_600_000_000_000)
                } catch {
                    break
                }
                guard !Task.isCancelled else { break }
                let busy = await actor.isBusy
                guard !busy else { continue }
                guard await self.reserveSlot(forAgent: agentId) else { continue }
                let ctx = await contextProvider(agentId)
                let prompt = contextBuilder.buildHeartbeatPrompt(
                    agentId: agentId,
                    runId: ctx.runId,
                    budgetRemaining: ctx.budgetRemaining,
                    taskList: ctx.taskList,
                    recentLogs: ctx.recentLogs
                )
                try? await actor.startTurn(context: prompt)
                await self.releaseSlot(forAgent: agentId)
            }
        }
        scheduleTasks[agentId] = task
    }
}
