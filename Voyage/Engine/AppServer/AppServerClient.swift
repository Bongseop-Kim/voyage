// Voyage/Engine/AppServer/AppServerClient.swift
import Foundation

enum AppServerError: Error {
    case processNotRunning
    case timeout
    case jsonRPCError(code: Int, message: String)
    case decodingError(String)
    case authRequired(authUrl: String)
    case alreadyRunning
}

protocol AppServerClientProtocol: Actor {
    func sendTurnStart(threadId: String, contextText: String) async throws -> String
    func sendTurnInterrupt(threadId: String, turnId: String) async throws
}

actor AppServerClient: AppServerClientProtocol {

    private let executablePath: String
    private let arguments: [String]
    private weak var delegate: (any AppServerClientDelegate)?

    private var process: Process?
    private var inputPipe: Pipe?
    private var outputPipe: Pipe?
    private var readTask: Task<Void, Never>?

    private var pendingRequests: [String: CheckedContinuation<JSONRPCMessage, Error>] = [:]
    private var requestIdCounter: Int = 0

    init(executablePath: String = "/usr/local/bin/codex", arguments: [String] = ["app-server"]) {
        self.executablePath = executablePath
        self.arguments = arguments
    }

    func setDelegate(_ delegate: any AppServerClientDelegate) {
        self.delegate = delegate
    }

    func start() async throws {
        guard process == nil else { throw AppServerError.alreadyRunning }

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: executablePath)
        proc.arguments = arguments
        proc.environment = ProcessInfo.processInfo.environment

        let inPipe = Pipe()
        let outPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.standardError

        self.process = proc
        self.inputPipe = inPipe
        self.outputPipe = outPipe

        try proc.run()

        readTask = Task { [weak self] in
            await self?.readLoop(fileHandle: outPipe.fileHandleForReading)
        }

        try await performInitializeHandshake()
        try await checkAndPerformAuth()
    }

    func startForTesting(outputLines: [String]) async {
        for line in outputLines {
            await routeLine(line)
        }
    }

    func injectLineForTesting(_ line: String) async {
        await routeLine(line)
    }

    private func readLoop(fileHandle: FileHandle) async {
        let stream = AsyncStream<String> { continuation in
            var buffer = ""
            fileHandle.readabilityHandler = { handle in
                let data = handle.availableData
                guard !data.isEmpty else {
                    continuation.finish()
                    handle.readabilityHandler = nil
                    return
                }
                guard let text = String(data: data, encoding: .utf8) else { return }
                buffer += text
                while let newlineRange = buffer.range(of: "\n") {
                    let line = String(buffer[buffer.startIndex..<newlineRange.lowerBound])
                        .trimmingCharacters(in: .whitespaces)
                    buffer = String(buffer[newlineRange.upperBound...])
                    if !line.isEmpty {
                        continuation.yield(line)
                    }
                }
            }
        }

        for await line in stream {
            await routeLine(line)
        }
    }

    private func routeLine(_ line: String) async {
        if let data = line.data(using: .utf8),
           let msg = try? JSONDecoder().decode(JSONRPCMessage.self, from: data),
           let id = msg.id,
           let continuation = pendingRequests[id] {
            pendingRequests.removeValue(forKey: id)
            if let error = msg.error {
                continuation.resume(throwing: AppServerError.jsonRPCError(code: error.code, message: error.message))
            } else {
                continuation.resume(returning: msg)
            }
            return
        }

        if let delegate {
            await CodexEventRouter(delegate: delegate).route(jsonLine: line)
        }
    }

    func sendRaw<P: Encodable>(
        method: String,
        params: P,
        timeoutSeconds: Double = 30
    ) async throws -> JSONRPCMessage {
        guard inputPipe != nil else { throw AppServerError.processNotRunning }

        requestIdCounter += 1
        let requestId = "req-\(requestIdCounter)"

        // Encode request upfront so encoding errors surface immediately
        let request = JSONRPCRequest(id: requestId, method: method, params: params)
        guard var jsonData = try? JSONEncoder().encode(request),
              let newline = "\n".data(using: .utf8) else {
            throw AppServerError.decodingError("요청 인코딩 실패: \(method)")
        }
        jsonData.append(newline)

        // Start timeout task before suspending so it races the response
        let timeoutNanos = timeoutSeconds.toNanoseconds(fallback: 30_000_000_000)
        let timeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: timeoutNanos)
            await self?.removeContinuation(id: requestId)
        }

        // withCheckedThrowingContinuation called directly on the actor — the closure body
        // runs synchronously on the actor before the suspension point, so
        // pendingRequests is populated and stdin is written before any response can arrive.
        do {
            let result = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<JSONRPCMessage, Error>) in
                pendingRequests[requestId] = continuation
                inputPipe?.fileHandleForWriting.write(jsonData)
            }
            timeoutTask.cancel()
            return result
        } catch {
            timeoutTask.cancel()
            throw error
        }
    }

    private func removeContinuation(id: String) {
        if let continuation = pendingRequests.removeValue(forKey: id) {
            continuation.resume(throwing: AppServerError.timeout)
        }
    }

    func sendThreadStart(model: String, cwd: String, approvalPolicy: String) async throws -> String {
        let params = ThreadStartParams(model: model, cwd: cwd, approvalPolicy: approvalPolicy)
        let response = try await sendRaw(method: "thread/start", params: params)
        guard let result = response.result,
              let dict = result.dictionaryValue(),
              let threadId = dict["threadId"] as? String else {
            throw AppServerError.decodingError("thread/start 결과에 threadId 없음")
        }
        return threadId
    }

    func sendThreadRead(threadId: String) async throws -> Bool {
        let params = ThreadReadParams(threadId: threadId)
        do {
            _ = try await sendRaw(method: "thread/read", params: params)
            return true
        } catch AppServerError.jsonRPCError {
            return false
        }
    }

    func sendThreadResume(threadId: String) async throws {
        let params = ThreadResumeParams(threadId: threadId)
        _ = try await sendRaw(method: "thread/resume", params: params)
    }

    func sendTurnStart(threadId: String, contextText: String) async throws -> String {
        let input = [TurnInputItem(type: "message", role: "user", content: contextText)]
        let params = TurnStartParams(threadId: threadId, input: input)
        let response = try await sendRaw(method: "turn/start", params: params, timeoutSeconds: 5)
        guard let result = response.result,
              let dict = result.dictionaryValue(),
              let turnId = dict["turnId"] as? String else {
            throw AppServerError.decodingError("turn/start 결과에 turnId 없음")
        }
        return turnId
    }

    func sendTurnInterrupt(threadId: String, turnId: String) async throws {
        let params = TurnInterruptParams(threadId: threadId, turnId: turnId)
        _ = try await sendRaw(method: "turn/interrupt", params: params, timeoutSeconds: 10)
    }

    func respond(approvalId: String, decision: String) async throws {
        let params = RespondParams(id: approvalId, decision: decision)
        _ = try await sendRaw(method: "respond", params: params)
    }

    private func performInitializeHandshake() async throws {
        struct InitParams: Encodable {
            let protocolVersion: String
            let clientInfo: ClientInfo
            struct ClientInfo: Encodable {
                let name: String
                let version: String
            }
        }
        _ = try await sendRaw(
            method: "initialize",
            params: InitParams(protocolVersion: "2024-11-05", clientInfo: .init(name: "Voyage", version: "1.0")),
            timeoutSeconds: 10
        )
    }

    private func checkAndPerformAuth() async throws {
        let response = try await sendRaw(method: "account/read", params: EmptyParams(), timeoutSeconds: 10)
        guard let result = response.result,
              let dict = result.dictionaryValue() else { return }

        let isLoggedIn = dict["isLoggedIn"] as? Bool ?? false
        guard !isLoggedIn else { return }

        let loginParams = LoginStartParams(type: "chatgpt")
        let loginResponse = try await sendRaw(method: "account/login/start", params: loginParams, timeoutSeconds: 10)

        if let loginResult = loginResponse.result,
           let loginDict = loginResult.dictionaryValue(),
           let authUrl = loginDict["authUrl"] as? String {
            await delegate?.didReceiveLoginAuthUrl(authUrl)
        }
    }

    func stopGracefully(threadId: String, turnId: String) async {
        try? await sendTurnInterrupt(threadId: threadId, turnId: turnId)
        try? await Task.sleep(nanoseconds: 5_000_000_000)
        process?.terminate()
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        if process?.isRunning == true {
            process?.interrupt()
        }
        readTask?.cancel()
        process = nil
    }
}

extension AppServerClient {
    func resolveThread(
        storedThreadId: String?,
        model: String,
        cwd: String,
        approvalPolicy: String
    ) async throws -> String {
        if let stored = storedThreadId {
            let exists = try await sendThreadRead(threadId: stored)
            if exists {
                try await sendThreadResume(threadId: stored)
                return stored
            }
        }
        return try await sendThreadStart(model: model, cwd: cwd, approvalPolicy: approvalPolicy)
    }
}

private final class _PlaceholderDelegate: AppServerClientDelegate, @unchecked Sendable {
    func didReceiveOutputDelta(_ event: OutputDeltaEvent) async {}
    func didReceiveApprovalRequest(_ event: RequestApprovalEvent) async {}
    func didReceiveTokenUsageUpdated(_ event: TokenUsageUpdatedEvent) async {}
    func didReceiveTurnCompleted(_ event: TurnCompletedEvent) async {}
    func didReceiveRateLimitsUpdated(_ event: RateLimitsUpdatedEvent) async {}
    func didDetectCollabToolCall() async {}
    func didReceiveLoginAuthUrl(_ url: String) async {}
    func didCompleteLogin() async {}
}
