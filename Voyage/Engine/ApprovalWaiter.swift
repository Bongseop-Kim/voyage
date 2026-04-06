// Voyage/Engine/ApprovalWaiter.swift
import Foundation
import CloudKit

/// iPhone 사용자의 ApprovalRequest 결정 유형.
enum ApprovalDecision {
    case approved
    case rejected(reason: String)
    case timedOut
}

/// iPhone 사용자의 ApprovalRequest 결정을 CloudKit 폴링으로 기다린다.
/// CKSubscription push 수신 시 즉시 결정; 그렇지 않으면 최대 24시간 폴링.
actor ApprovalWaiter {

    private let cloudKitStore: any CloudKitStoreProtocol

    /// 진행 중인 대기에 대한 Continuation 저장소.
    private var pendingContinuations: [UUID: CheckedContinuation<ApprovalDecision, Never>] = [:]

    init(cloudKitStore: any CloudKitStoreProtocol) {
        self.cloudKitStore = cloudKitStore
    }

    /// ApprovalRequest 결정을 기다린다.
    /// - Parameters:
    ///   - requestId: 대기할 ApprovalRequest ID
    ///   - timeout: 최대 대기 시간 (기본값 24시간). 타임아웃 시 .timedOut 반환.
    func waitForDecision(
        requestId: UUID,
        timeout: TimeInterval = 86400
    ) async -> ApprovalDecision {
        // 즉시 결정 여부 확인 (캐시에서 바로 확인)
        if let decision = await cloudKitStore.fetchApprovalDecision(requestId: requestId) {
            return decision
        }

        // CheckedContinuation으로 결정 대기
        return await withCheckedContinuation { continuation in
            Task {
                await self.storeContinuation(continuation, for: requestId)
                await self.startPolling(requestId: requestId, timeout: timeout)
            }
        }
    }

    /// CKSubscription 변경 감지(push 수신) 시 외부에서 호출한다.
    func notifyDecision(_ decision: ApprovalDecision, for requestId: UUID) {
        if let continuation = pendingContinuations.removeValue(forKey: requestId) {
            continuation.resume(returning: decision)
        }
    }

    // MARK: - Private

    private func storeContinuation(
        _ continuation: CheckedContinuation<ApprovalDecision, Never>,
        for requestId: UUID
    ) {
        pendingContinuations[requestId] = continuation
    }

    private func startPolling(requestId: UUID, timeout: TimeInterval) async {
        let deadline = Date().addingTimeInterval(timeout)
        let pollInterval: TimeInterval = 10.0

        while Date() < deadline {
            guard pendingContinuations[requestId] != nil else { return }

            if let decision = await cloudKitStore.fetchApprovalDecision(requestId: requestId) {
                notifyDecision(decision, for: requestId)
                return
            }

            try? await Task.sleep(nanoseconds: UInt64(pollInterval * 1_000_000_000))
        }

        notifyDecision(.timedOut, for: requestId)
    }
}
