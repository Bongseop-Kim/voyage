import XCTest
@testable import Voyage

final class CodexEventModelsTests: XCTestCase {

    private let decoder = JSONDecoder()

    func test_outputDeltaEvent_decodesCorrectly() throws {
        let json = """
        {"delta":"Hello, world!","turnId":"turn-abc"}
        """.data(using: .utf8)!
        let event = try decoder.decode(OutputDeltaEvent.self, from: json)
        XCTAssertEqual(event.delta, "Hello, world!")
        XCTAssertEqual(event.turnId, "turn-abc")
    }

    func test_requestApprovalEvent_decodesWithCommand() throws {
        let json = """
        {"id":"ap-1","type":"commandExecution","turnId":"t1","command":"ls -la"}
        """.data(using: .utf8)!
        let event = try decoder.decode(RequestApprovalEvent.self, from: json)
        XCTAssertEqual(event.id, "ap-1")
        XCTAssertEqual(event.type, "commandExecution")
        XCTAssertEqual(event.command, "ls -la")
        XCTAssertNil(event.filePath)
    }

    func test_requestApprovalEvent_decodesWithFilePath() throws {
        let json = """
        {"id":"ap-2","type":"fileChange","turnId":"t1","filePath":"/tmp/foo.txt"}
        """.data(using: .utf8)!
        let event = try decoder.decode(RequestApprovalEvent.self, from: json)
        XCTAssertEqual(event.filePath, "/tmp/foo.txt")
        XCTAssertNil(event.command)
    }

    func test_codexTokenSnapshot_decodesCorrectly() throws {
        let json = """
        {"inputTokens":100,"outputTokens":50,"cachedInputTokens":20}
        """.data(using: .utf8)!
        let snapshot = try decoder.decode(CodexTokenSnapshot.self, from: json)
        XCTAssertEqual(snapshot.inputTokens, 100)
        XCTAssertEqual(snapshot.outputTokens, 50)
        XCTAssertEqual(snapshot.cachedInputTokens, 20)
    }

    func test_tokenUsageUpdatedEvent_decodesCorrectly() throws {
        let json = """
        {"tokenUsage":{"inputTokens":200,"outputTokens":80,"cachedInputTokens":40}}
        """.data(using: .utf8)!
        let event = try decoder.decode(TokenUsageUpdatedEvent.self, from: json)
        XCTAssertEqual(event.tokenUsage.inputTokens, 200)
    }

    func test_turnCompletedEvent_withUsage() throws {
        let json = """
        {"turnId":"t1","usage":{"inputTokens":300,"outputTokens":150,"cachedInputTokens":60}}
        """.data(using: .utf8)!
        let event = try decoder.decode(TurnCompletedEvent.self, from: json)
        XCTAssertEqual(event.turnId, "t1")
        XCTAssertEqual(event.usage?.inputTokens, 300)
    }

    func test_turnCompletedEvent_withoutUsage() throws {
        let json = """
        {"turnId":"t2"}
        """.data(using: .utf8)!
        let event = try decoder.decode(TurnCompletedEvent.self, from: json)
        XCTAssertEqual(event.turnId, "t2")
        XCTAssertNil(event.usage)
    }

    func test_rateLimitEntry_decodesISO8601Date() throws {
        let json = """
        {"usedPercent":85.5,"resetsAt":"2026-04-06T12:00:00Z"}
        """.data(using: .utf8)!
        let entry = try decoder.decode(RateLimitEntry.self, from: json)
        XCTAssertEqual(entry.usedPercent, 85.5, accuracy: 0.001)
        XCTAssertNotNil(entry.resetsAt)
    }

    func test_rateLimitEntry_invalidDate_throws() {
        let json = """
        {"usedPercent":50.0,"resetsAt":"not-a-date"}
        """.data(using: .utf8)!
        XCTAssertThrowsError(try decoder.decode(RateLimitEntry.self, from: json))
    }

    func test_rateLimits_isOverThreshold_whenPrimaryHigh() throws {
        let resetsAt = ISO8601DateFormatter().string(from: Date().addingTimeInterval(3600))
        let json = """
        {"primary":{"usedPercent":92.0,"resetsAt":"\(resetsAt)"}}
        """.data(using: .utf8)!
        let limits = try decoder.decode(RateLimits.self, from: json)
        XCTAssertTrue(limits.isOverThreshold)
    }

    func test_rateLimits_isNotOverThreshold_whenBothLow() throws {
        let resetsAt = ISO8601DateFormatter().string(from: Date().addingTimeInterval(3600))
        let json = """
        {"primary":{"usedPercent":50.0,"resetsAt":"\(resetsAt)"},"secondary":{"usedPercent":30.0,"resetsAt":"\(resetsAt)"}}
        """.data(using: .utf8)!
        let limits = try decoder.decode(RateLimits.self, from: json)
        XCTAssertFalse(limits.isOverThreshold)
    }

    func test_rateLimits_earliestResetsAt_noSecondary() throws {
        let date = Date().addingTimeInterval(3600)
        let resetsAt = ISO8601DateFormatter().string(from: date)
        let json = """
        {"primary":{"usedPercent":50.0,"resetsAt":"\(resetsAt)"}}
        """.data(using: .utf8)!
        let limits = try decoder.decode(RateLimits.self, from: json)
        XCTAssertEqual(limits.earliestResetsAt.timeIntervalSince1970, limits.primary.resetsAt.timeIntervalSince1970, accuracy: 1.0)
    }
}
