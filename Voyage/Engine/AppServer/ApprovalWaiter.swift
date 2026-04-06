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
        // Start timeout task before suspending so it can cancel us
        let timeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeoutSeconds * 1_000_000_000))
            await self?.timeoutDecision(id: approvalId)
        }

        // withCheckedContinuation called directly on the actor — the closure body
        // runs synchronously on the actor before the suspension point, so
        // pendingDecisions is populated before any response can arrive.
        let decision = await withCheckedContinuation { (continuation: CheckedContinuation<ApprovalDecision, Never>) in
            pendingDecisions[approvalId] = continuation
        }

        timeoutTask.cancel()
        return decision
    }

    func resolveDecision(approvalId: String, decision: ApprovalDecision) {
        if let continuation = pendingDecisions.removeValue(forKey: approvalId) {
            continuation.resume(returning: decision)
        }
    }

    private func timeoutDecision(id: String) {
        if let continuation = pendingDecisions.removeValue(forKey: id) {
            continuation.resume(returning: .decline)
        }
    }
}
