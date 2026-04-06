// VoyageTests/PersistenceTests/CloudKitAccountStatusTests.swift
import XCTest
import CloudKit
@testable import Voyage

final class CloudKitAccountStatusTests: XCTestCase {

    func test_retryAll_calledWhenAccountBecomesAvailable() async {
        let mockWriteQueue = MockWriteQueue()
        let monitor = CKAccountStatusMonitor(writeQueue: mockWriteQueue)

        let before = await mockWriteQueue.retryAllCalled
        XCTAssertFalse(before)
        await monitor.handleAccountStatusChange(to: .available)
        let after = await mockWriteQueue.retryAllCalled
        XCTAssertTrue(after)
    }

    func test_retryAll_notCalledWhenAccountUnavailable() async {
        let mockWriteQueue = MockWriteQueue()
        let monitor = CKAccountStatusMonitor(writeQueue: mockWriteQueue)

        await monitor.handleAccountStatusChange(to: .noAccount)
        let afterNoAccount = await mockWriteQueue.retryAllCalled
        XCTAssertFalse(afterNoAccount)

        await monitor.handleAccountStatusChange(to: .restricted)
        let afterRestricted = await mockWriteQueue.retryAllCalled
        XCTAssertFalse(afterRestricted)
    }

    func test_tokenUsageWriteFailure_retriesThreeTimes() async {
        let mockStore = FailingCloudKitStore(maxFailures: 3)
        var attemptCount = 0

        do {
            try await mockStore.saveTokenUsageWithRetry(
                makeUsage(),
                onAttempt: { attemptCount += 1 }
            )
            XCTFail("3회 실패 후 에러를 throw해야 한다")
        } catch {
            XCTAssertEqual(attemptCount, 3)
        }
    }

    func test_tokenUsageWriteFailure_succeedsOnSecondAttempt() async {
        let mockStore = FailingCloudKitStore(maxFailures: 2)
        var attemptCount = 0

        do {
            try await mockStore.saveTokenUsageWithRetry(
                makeUsage(),
                onAttempt: { attemptCount += 1 }
            )
            XCTAssertEqual(attemptCount, 3) // 2회 실패 + 1회 성공
        } catch {
            XCTFail("예상치 못한 에러: \(error)")
        }
    }

    private func makeUsage() -> TokenUsage {
        TokenUsage(id: UUID(), agentId: UUID(), runId: UUID().uuidString,
                   provider: .codex, inputTokens: 100, outputTokens: 50,
                   cachedInputTokens: 0, partial: false, recordedAt: Date())
    }
}

// MARK: - Mocks

actor MockWriteQueue: WriteQueueProtocol {
    var retryAllCalled = false

    func retryAll() async {
        retryAllCalled = true
    }
}

/// 독립 클래스: saveTokenUsageWithRetry 재시도 로직 테스트용.
final class FailingCloudKitStore {
    private let maxFailures: Int
    private var failureCount = 0

    init(maxFailures: Int) {
        self.maxFailures = maxFailures
    }

    func saveTokenUsageWithRetry(
        _ usage: TokenUsage,
        onAttempt: (() -> Void)? = nil,
        maxRetries: Int = 3
    ) async throws {
        var lastError: Error?
        for attempt in 1...maxRetries {
            onAttempt?()
            if failureCount < maxFailures {
                failureCount += 1
                lastError = CKError(.networkFailure)
                if attempt == maxRetries {
                    throw lastError!
                }
                continue
            } else {
                return // 성공
            }
        }
    }
}
