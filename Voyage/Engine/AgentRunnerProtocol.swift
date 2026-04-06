import Foundation

protocol AgentRunnerProtocol: Actor {
    func startTurn(context: String) async throws
    func interrupt() async throws
}
