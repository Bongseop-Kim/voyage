import XCTest
@testable import Voyage

final class ApprovalWaiterTests: XCTestCase {

    func test_resolveDecision_accept_returnsAccept() async {
        let waiter = ApprovalWaiter()
        let approvalId = "ap-001"

        let resultTask = Task {
            await waiter.waitForDecision(approvalId: approvalId, timeoutSeconds: 5)
        }

        try? await Task.sleep(nanoseconds: 20_000_000)
        await waiter.resolveDecision(approvalId: approvalId, decision: .accept)

        let result = await resultTask.value
        XCTAssertEqual(result, .accept)
    }

    func test_resolveDecision_decline_returnsDecline() async {
        let waiter = ApprovalWaiter()
        let approvalId = "ap-002"

        let resultTask = Task {
            await waiter.waitForDecision(approvalId: approvalId, timeoutSeconds: 5)
        }

        try? await Task.sleep(nanoseconds: 20_000_000)
        await waiter.resolveDecision(approvalId: approvalId, decision: .decline)

        let result = await resultTask.value
        XCTAssertEqual(result, .decline)
    }

    func test_timeout_returnsDecline() async {
        let waiter = ApprovalWaiter()
        let approvalId = "ap-timeout"

        let result = await waiter.waitForDecision(approvalId: approvalId, timeoutSeconds: 0.05)
        XCTAssertEqual(result, .decline)
    }

    func test_resolveDecision_unknownId_doesNotCrash() async {
        let waiter = ApprovalWaiter()
        // Resolving an ID that has no pending continuation should not crash
        await waiter.resolveDecision(approvalId: "nonexistent-id", decision: .accept)
        XCTAssertTrue(true)
    }

    func test_multipleConcurrentWaiters_resolveIndependently() async {
        let waiter = ApprovalWaiter()

        let task1 = Task { await waiter.waitForDecision(approvalId: "id-1", timeoutSeconds: 5) }
        let task2 = Task { await waiter.waitForDecision(approvalId: "id-2", timeoutSeconds: 5) }

        try? await Task.sleep(nanoseconds: 20_000_000)
        await waiter.resolveDecision(approvalId: "id-1", decision: .accept)
        await waiter.resolveDecision(approvalId: "id-2", decision: .decline)

        let result1 = await task1.value
        let result2 = await task2.value
        XCTAssertEqual(result1, .accept)
        XCTAssertEqual(result2, .decline)
    }
}
