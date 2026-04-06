// Voyage/Engine/AppServer/ApprovalWaiter.swift
import Foundation

enum ApprovalDecision: String, Equatable {
    case accept
    case decline
}

actor ApprovalWaiter {

    private var pendingDecisions: [String: CheckedContinuation<ApprovalDecision, Never>] = [:]

    func waitForDecision(
        approvalId: String,
        timeoutSeconds: Double = 86400
    ) async -> ApprovalDecision {
        return await withTaskGroup(of: ApprovalDecision.self) { group in
            group.addTask {
                return await withCheckedContinuation { continuation in
                    Task {
                        await self.registerContinuation(id: approvalId, continuation: continuation)
                    }
                }
            }

            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
                await self.timeoutDecision(id: approvalId)
                return .decline
            }

            let result = await group.next() ?? .decline
            group.cancelAll()
            return result
        }
    }

    func resolveDecision(approvalId: String, decision: ApprovalDecision) {
        if let continuation = pendingDecisions.removeValue(forKey: approvalId) {
            continuation.resume(returning: decision)
        }
    }

    private func registerContinuation(
        id: String,
        continuation: CheckedContinuation<ApprovalDecision, Never>
    ) {
        pendingDecisions[id] = continuation
    }

    private func timeoutDecision(id: String) {
        if let continuation = pendingDecisions.removeValue(forKey: id) {
            continuation.resume(returning: .decline)
        }
    }
}
