// Voyage/Engine/CKSubscriptionSetup.swift
import CloudKit

/// ApprovalRequest INSERT 시 iPhone으로 푸시를 발송하는 CKQuerySubscription을 설정한다.
/// 앱 최초 실행 시 1회만 등록한다. 이미 등록된 경우 CloudKit이 중복을 무시한다.
enum CKSubscriptionSetup {

    static let subscriptionID = "approval-request-push"

    /// CKQuerySubscription을 생성해 반환한다.
    static func buildApprovalRequestSubscription() -> CKSubscription {
        let predicate = NSPredicate(format: "status == 'pending'")
        let subscription = CKQuerySubscription(
            recordType: "ApprovalRequest",
            predicate: predicate,
            subscriptionID: subscriptionID,
            options: .firesOnRecordCreation
        )

        let notificationInfo = CKSubscription.NotificationInfo()
        notificationInfo.alertLocalizationKey = "APPROVAL_REQUEST_PUSH_TITLE"
        notificationInfo.shouldBadge = true
        notificationInfo.shouldSendContentAvailable = true
        subscription.notificationInfo = notificationInfo

        return subscription
    }

    /// 앱 최초 실행 시 1회 호출한다. iCloud.ai.voyage 컨테이너를 사용한다.
    static func registerDefault() async throws {
        try await register(in: CKContainer(identifier: "iCloud.ai.voyage"))
    }

    /// 앱 최초 실행 시 1회 호출한다.
    static func register(in container: CKContainer) async throws {
        let db = container.privateCloudDatabase
        let subscription = buildApprovalRequestSubscription()
        do {
            try await db.save(subscription)
        } catch let error as CKError where error.code == .serverRejectedRequest {
            let isAlreadyExists = error.localizedDescription.lowercased().contains("already")
                || (error.userInfo.values.contains { "\($0)".lowercased().contains("already") })
            if !isAlreadyExists {
                throw error
            }
        }
    }
}
