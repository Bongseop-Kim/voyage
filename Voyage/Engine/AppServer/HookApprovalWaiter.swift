// Voyage/Engine/AppServer/ApprovalWaiter.swift
import Foundation

/// Codex CLI hook 승인/거절 결정 (로컬 continuation 기반).
enum HookApprovalDecision: String, Equatable {
    case accept
    case decline
}

/// Codex CLI hook approval을 기다리는 actor.
actor HookApprovalWaiter {

    private var pendingDecisions: [String: CheckedContinuation<HookApprovalDecision, Never>] = [:]

    func waitForDecision(
        approvalId: String,
        timeoutSeconds: Double = 86400
    ) async -> HookApprovalDecision {
        let timeoutNanos = timeoutSeconds.toNanoseconds(fallback: 86_400_000_000_000)
        let timeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: timeoutNanos)
            await self?.timeoutDecision(id: approvalId)
        }

        let decision = await withCheckedContinuation { (continuation: CheckedContinuation<HookApprovalDecision, Never>) in
            if let existing = pendingDecisions[approvalId] {
                existing.resume(returning: .decline)
            }
            pendingDecisions[approvalId] = continuation
        }

        timeoutTask.cancel()
        return decision
    }

    func resolveDecision(approvalId: String, decision: HookApprovalDecision) {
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
