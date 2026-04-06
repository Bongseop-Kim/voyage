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

    private func startScheduleLoop(for agentId: UUID, actor: AgentActor) {
        let task = Task { [contextBuilder, contextProvider] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(nanoseconds: 3_600_000_000_000)
                } catch {
                    break
                }
                guard !Task.isCancelled else { break }
                let allowed = await self.canStartTurn()
                guard allowed else { continue }
                let busy = await actor.isBusy
                guard !busy else { continue }
                let ctx = await contextProvider(agentId)
                let prompt = contextBuilder.buildHeartbeatPrompt(
                    agentId: agentId,
                    runId: ctx.runId,
                    budgetRemaining: ctx.budgetRemaining,
                    taskList: ctx.taskList,
                    recentLogs: ctx.recentLogs
                )
                try? await actor.startTurn(context: prompt)
            }
        }
        scheduleTasks[agentId] = task
    }
}
