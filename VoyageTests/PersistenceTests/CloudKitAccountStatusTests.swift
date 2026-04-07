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

    // MARK: - RetryPolicy tests (validates the same implementation used by CloudKitStore)

    func test_tokenUsageWriteFailure_retriesThreeTimes() async {
        var attemptCount = 0
        do {
            try await RetryPolicy.immediate.run {
                attemptCount += 1
                throw CKError(.networkFailure)
            }
            XCTFail("3회 실패 후 에러를 throw해야 한다")
        } catch {
            XCTAssertEqual(attemptCount, 3)
        }
    }

    func test_tokenUsageWriteFailure_succeedsOnSecondAttempt() async {
        var attemptCount = 0
        do {
            try await RetryPolicy.immediate.run {
                attemptCount += 1
                if attemptCount < 2 {
                    throw CKError(.networkFailure)
                }
            }
            XCTAssertEqual(attemptCount, 2) // 1회 실패 + 1회 성공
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
