// VoyageTests/EngineTests/HeartbeatRunSummaryTests.swift
import XCTest
@testable import Voyage

final class HeartbeatRunSummaryTests: XCTestCase {

    func test_summary_shortOutput_returnsFullText() {
        let buffer = OutputDeltaBuffer()
        buffer.append("짧은 출력")
        let summary = buffer.extractSummary()
        XCTAssertEqual(summary, "짧은 출력")
    }

    func test_summary_longOutput_returnsLast500Chars() {
        let buffer = OutputDeltaBuffer()
        let longText = String(repeating: "A", count: 600)
        buffer.append(longText)
        let summary = buffer.extractSummary()
        XCTAssertEqual(summary.count, 500)
        XCTAssertTrue(summary.allSatisfy { $0 == "A" })
    }

    func test_summary_exactly500Chars_returnsAll() {
        let buffer = OutputDeltaBuffer()
        let text = String(repeating: "B", count: 500)
        buffer.append(text)
        let summary = buffer.extractSummary()
        XCTAssertEqual(summary.count, 500)
    }

    func test_extractSummary_resetsBuffer() {
        let buffer = OutputDeltaBuffer()
        buffer.append("첫 번째 turn 출력")
        _ = buffer.extractSummary()

        buffer.append("두 번째 turn 출력")
        let summary = buffer.extractSummary()
        XCTAssertEqual(summary, "두 번째 turn 출력")
        XCTAssertFalse(summary.contains("첫 번째"))
    }

    func test_emptyBuffer_returnsEmptyString() {
        let buffer = OutputDeltaBuffer()
        let summary = buffer.extractSummary()
        XCTAssertEqual(summary, "")
    }

    func test_multipleAppends_concatenated() {
        let buffer = OutputDeltaBuffer()
        buffer.append("파트1")
        buffer.append(" ")
        buffer.append("파트2")
        let summary = buffer.extractSummary()
        XCTAssertEqual(summary, "파트1 파트2")
    }

    func test_unicodeText_countsByCharacter() {
        let buffer = OutputDeltaBuffer()
        let koreanText = String(repeating: "가", count: 600)
        buffer.append(koreanText)
        let summary = buffer.extractSummary()
        XCTAssertEqual(summary.count, 500)
    }
}
