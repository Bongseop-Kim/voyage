// Voyage/Engine/OutputDeltaBuffer.swift
import Foundation

/// AgentActor가 turn 동안 outputDelta를 누적하는 버퍼.
/// turn/completed 수신 시 마지막 500자를 ActivityLog.summary로 추출하고 초기화된다.
final class OutputDeltaBuffer {

    private var buffer: String = ""

    /// outputDelta 이벤트 수신 시 호출한다.
    func append(_ text: String) {
        buffer += text
    }

    /// turn/completed 수신 시 호출한다.
    /// - Returns: 버퍼의 마지막 500자 (500자 미만이면 전체). 호출 후 버퍼 초기화.
    func extractSummary() -> String {
        let summary = String(buffer.suffix(500))
        buffer = ""
        return summary
    }
}
