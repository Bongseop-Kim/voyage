import XCTest
import CloudKit
@testable import Voyage

final class TokenUsageTests: XCTestCase {
    func test_toCKRecord_codexUsage() {
        let usage = TokenUsage(id: UUID(), agentId: UUID(), runId: "run-codex", provider: .codex, inputTokens: 800, outputTokens: 434, cachedInputTokens: 0, partial: false, recordedAt: Date())
        let record = usage.toCKRecord()
        XCTAssertEqual(record.recordType, "TokenUsage")
        XCTAssertEqual(record["provider"] as? String, "codex")
        XCTAssertEqual(record["inputTokens"] as? Int, 800); XCTAssertEqual(record["partial"] as? Int, 0)
    }
    func test_roundTrip_partialGemini() {
        let original = TokenUsage(id: UUID(), agentId: UUID(), runId: "run-gemini", provider: .gemini, inputTokens: 0, outputTokens: 0, cachedInputTokens: 0, partial: true, recordedAt: Date())
        let restored = TokenUsage(record: original.toCKRecord())
        XCTAssertNotNil(restored); XCTAssertEqual(restored?.provider, .gemini); XCTAssertEqual(restored?.partial, true)
    }
}
