// Voyage/Engine/AppServer/AppServerClientDelegate.swift
import Foundation

protocol AppServerClientDelegate: AnyObject, Sendable {
    func didReceiveOutputDelta(_ event: OutputDeltaEvent) async
    func didReceiveApprovalRequest(_ event: RequestApprovalEvent) async
    func didReceiveTokenUsageUpdated(_ event: TokenUsageUpdatedEvent) async
    func didReceiveTurnCompleted(_ event: TurnCompletedEvent) async
    func didReceiveRateLimitsUpdated(_ event: RateLimitsUpdatedEvent) async
    func didDetectCollabToolCall() async
    func didReceiveLoginAuthUrl(_ url: String) async
    func didCompleteLogin() async
}

actor CodexEventRouter {
    private weak var delegate: (any AppServerClientDelegate)?
    private let decoder = JSONDecoder()

    init(delegate: any AppServerClientDelegate) {
        self.delegate = delegate
    }

    func route(jsonLine: String) async {
        guard let data = jsonLine.data(using: .utf8),
              let message = try? decoder.decode(JSONRPCMessage.self, from: data)
        else { return }

        if let method = message.method {
            await routeNotification(method: method, message: message)
        }
    }

    private func routeNotification(method: String, message: JSONRPCMessage) async {
        guard let paramsData = try? JSONEncoder().encode(message.params) else { return }

        switch method {
        case "outputDelta":
            if let event = try? decoder.decode(OutputDeltaEvent.self, from: paramsData) {
                await delegate?.didReceiveOutputDelta(event)
            }

        case "item/commandExecution/requestApproval",
             "item/fileChange/requestApproval":
            if let event = try? decoder.decode(RequestApprovalEvent.self, from: paramsData) {
                await delegate?.didReceiveApprovalRequest(event)
            }

        case "thread/tokenUsage/updated":
            if let event = try? decoder.decode(TokenUsageUpdatedEvent.self, from: paramsData) {
                await delegate?.didReceiveTokenUsageUpdated(event)
            }

        case "turn/completed":
            if let event = try? decoder.decode(TurnCompletedEvent.self, from: paramsData) {
                await delegate?.didReceiveTurnCompleted(event)
            }

        case "account/rateLimits/updated":
            if let event = try? decoder.decode(RateLimitsUpdatedEvent.self, from: paramsData) {
                await delegate?.didReceiveRateLimitsUpdated(event)
            }

        case "collabToolCall":
            await delegate?.didDetectCollabToolCall()

        default:
            break
        }
    }
}
