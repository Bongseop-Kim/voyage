import Foundation

protocol AgentRunnerProtocol: Actor {
    func startTurn(context: String) async throws
    func interrupt() async throws
}

protocol AgentActorProtocol: AnyObject {
    /// Sleep 감지 시 진행 중인 turn을 안전하게 중단한다.
    /// - Parameter partialUsage: sleep 시점까지 누적된 TokenUsage (없으면 nil)
    func interruptForSleep(partialUsage: TokenUsage?) async
}
