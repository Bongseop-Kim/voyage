// Voyage/Engine/ProcessClient.swift
import Foundation

/// Gemini CLI 단기 실행 클라이언트.
/// Heartbeat마다 새 프로세스를 spawn하고 JSONL 이벤트를 파싱한다.
actor ProcessClient {

    // MARK: - 의존성

    private let agentId: UUID
    private let runId: String
    private let store: CloudKitStoreProtocol
    private let maxTokensPerRun: Int?
    private let onTerminate: (() -> Void)?

    // MARK: - 내부 상태

    private var process: Process?
    private var accumulatedTokens: Int = 0

    // MARK: - 초기화

    init(
        agentId: UUID,
        runId: String,
        store: CloudKitStoreProtocol,
        maxTokensPerRun: Int?,
        onTerminate: (() -> Void)? = nil
    ) {
        self.agentId = agentId
        self.runId = runId
        self.store = store
        self.maxTokensPerRun = maxTokensPerRun
        self.onTerminate = onTerminate
    }

    // MARK: - Spawn

    /// Gemini CLI 프로세스를 spawn하고 JSONL 스트림을 수신한다.
    /// - Parameters:
    ///   - prompt: Heartbeat 프롬프트 (가변 컨텍스트)
    ///   - hookPort: HookServer 포트 (VOYAGE_HOOK_PORT 환경변수)
    ///   - model: Gemini 모델명 (기본값: gemini-2.5-pro)
    ///   - workingDirectory: gemini spawn cwd (~/.Voyage/agents/{agentId}/workspace)
    func spawn(
        prompt: String,
        hookPort: UInt16,
        hookToken: String,
        model: String = "gemini-2.5-pro",
        workingDirectory: URL
    ) async throws {
        let process = Process()

        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        // prompt는 stdin으로 전달 — argv 노출 및 길이 제한 방지
        process.arguments = [
            "gemini",
            "--output-format", "stream-json",
            "--approval-mode=yolo",
            "--model", model
        ]
        process.currentDirectoryURL = workingDirectory

        // 환경변수 주입
        var env = ProcessInfo.processInfo.environment
        env["VOYAGE_HOOK_PORT"]  = String(hookPort)
        env["VOYAGE_HOOK_TOKEN"] = hookToken
        env["VOYAGE_AGENT_ID"]   = agentId.uuidString
        env["VOYAGE_RUN_ID"]     = runId
        process.environment = env

        let stdinPipe = Pipe()
        let outputPipe = Pipe()
        process.standardInput  = stdinPipe
        process.standardOutput = outputPipe
        process.standardError  = FileHandle.nullDevice  // stderr 버림 (오류는 JSONL error 이벤트로 수신)

        try process.run()
        self.process = process

        // prompt를 stdin으로 쓰고 닫기 (프로세스 목록에 노출되지 않음)
        if let data = prompt.data(using: .utf8) {
            stdinPipe.fileHandleForWriting.write(data)
        }
        try? stdinPipe.fileHandleForWriting.close()

        // JSONL 스트림 비동기 읽기
        let fileHandle = outputPipe.fileHandleForReading
        for try await line in fileHandle.bytes.lines {
            await processJSONLLine(line)
        }

        process.waitUntilExit()
        self.process = nil
    }

    // MARK: - JSONL 이벤트 처리

    /// 단일 JSONL 라인을 파싱해 처리한다.
    /// 테스트에서 직접 호출 가능하도록 internal 접근 수준.
    func processJSONLLine(_ line: String) async {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        guard let data = trimmed.data(using: .utf8),
              let event = try? JSONDecoder().decode(GeminiEvent.self, from: data) else {
            // 파싱 실패는 무시 (불완전한 줄일 수 있음)
            return
        }

        switch event.type {
        case "init", "message", "tool_use", "tool_result":
            await appendEventLog(event: event, level: .info)

        case "error":
            let msg = event.message ?? trimmed
            let redacted = RedactionFilter.redact(msg)
            try? await store.appendLog(
                agentId: agentId, runId: runId,
                stream: .system, level: .warn,
                payload: redacted, summary: nil
            )

        case "result":
            await handleResultEvent(event: event, rawLine: trimmed)

        default:
            break  // 미지원 이벤트 타입 무시
        }
    }

    // MARK: - Private

    private func appendEventLog(event: GeminiEvent, level: LogLevel) async {
        let payloadString: String
        if let content = event.content {
            payloadString = content.jsonString
        } else {
            payloadString = event.type
        }
        let redacted = RedactionFilter.redact(payloadString)
        try? await store.appendLog(
            agentId: agentId, runId: runId,
            stream: .output, level: level,
            payload: redacted, summary: nil
        )
    }

    private func handleResultEvent(event: GeminiEvent, rawLine: String) async {
        if let stats = event.stats {
            let inputTokens       = stats.input_tokens ?? 0
            let outputTokens      = stats.output_tokens
            let cachedInputTokens = Self.calculateCachedInputTokens(stats: stats)
            let totalTokens       = stats.total_tokens

            try? await store.insertTokenUsage(
                agentId: agentId, runId: runId,
                provider: .gemini,
                inputTokens: inputTokens,
                outputTokens: outputTokens,
                cachedInputTokens: cachedInputTokens,
                partial: false
            )

            // maxTokensPerRun 실시간 모니터링
            accumulatedTokens += totalTokens
            if let limit = maxTokensPerRun, accumulatedTokens > limit {
                try? await store.appendLog(
                    agentId: agentId, runId: runId,
                    stream: .system, level: .warn,
                    payload: "토큰 상한 초과로 조기 종료 (누적: \(accumulatedTokens), 상한: \(limit))",
                    summary: nil
                )
                terminate()
                onTerminate?()
            }

        } else {
            // result 이벤트에 stats 없음 — 오류 종료 등
            try? await store.insertTokenUsage(
                agentId: agentId, runId: runId,
                provider: .gemini,
                inputTokens: 0, outputTokens: 0, cachedInputTokens: 0,
                partial: true
            )
            try? await store.appendLog(
                agentId: agentId, runId: runId,
                stream: .system, level: .warn,
                payload: "TokenUsage stats 없음, partial 기록", summary: nil
            )
        }
    }

    // MARK: - 프로세스 제어

    /// 프로세스에 SIGTERM을 보낸다.
    func terminate() {
        process?.terminate()
    }

    // MARK: - 유틸리티 (테스트 접근용 internal)

    /// cachedInputTokens = total_tokens - input_tokens - output_tokens (역산)
    /// input_tokens가 없으면 0. 결과가 음수면 0으로 clamp.
    static func calculateCachedInputTokens(stats: GeminiStats) -> Int {
        guard let inputTokens = stats.input_tokens else { return 0 }
        let cached = stats.total_tokens - inputTokens - stats.output_tokens
        return max(0, cached)
    }
}
