import Foundation

enum AgentActorError: Error, Equatable {
    case turnAlreadyRunning
}

actor AgentActor {
    private(set) var isBusy: Bool = false
    var agentId: UUID { agent.id }

    private let agent: VoyageAgent
    private let runner: any AgentRunnerProtocol

    init(agent: VoyageAgent, runner: any AgentRunnerProtocol) {
        self.agent = agent
        self.runner = runner
    }

    func startTurn(context: String) async throws {
        guard !isBusy else { throw AgentActorError.turnAlreadyRunning }
        isBusy = true
        defer { isBusy = false }
        try await runner.startTurn(context: context)
    }

    func interrupt() async throws {
        guard isBusy else { return }
        try await runner.interrupt()
    }
}
