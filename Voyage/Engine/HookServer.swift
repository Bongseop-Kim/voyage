// Voyage/Engine/HookServer.swift
import Foundation
import Network

/// Gemini BeforeTool Hook 전용 경량 HTTP 서버.
/// Mac 앱 시작 시 랜덤 포트에 바인딩한다.
/// approval.sh 가 유일한 호출자.
actor HookServer {

    // MARK: - 공개 상태

    private(set) var port: UInt16 = 0
    private(set) var hookToken: String = ""
    private var _startResumed = false

    // MARK: - 의존성

    private let store: CloudKitStoreProtocol

    // MARK: - 내부 상태

    private var listener: NWListener?
    private var isRunning = false

    // MARK: - 초기화

    init(store: CloudKitStoreProtocol) {
        self.store = store
    }

    // MARK: - 시작 / 정지

    func start() async throws {
        guard !isRunning else { return }

        // 시작마다 새 토큰 발급
        hookToken = UUID().uuidString.replacingOccurrences(of: "-", with: "")

        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        // loopback 인터페이스에만 바인딩
        parameters.requiredInterfaceType = .loopback

        // 포트 0 → OS가 랜덤 포트 할당
        let listener = try NWListener(using: parameters, on: 0)
        self.listener = listener

        // 실제 바인딩된 포트 확인을 위한 continuation
        _startResumed = false
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            listener.stateUpdateHandler = { [weak self] state in
                Task { [weak self] in
                    guard let self else { return }
                    switch state {
                    case .ready:
                        if let port = listener.port {
                            await self.setPort(port.rawValue)
                        }
                        guard await self.claimStart() else { return }
                        continuation.resume()
                    case .failed(let error):
                        guard await self.claimStart() else { return }
                        continuation.resume(throwing: error)
                    default:
                        break
                    }
                }
            }

            listener.newConnectionHandler = { [weak self] connection in
                Task { [weak self] in
                    await self?.handleConnection(connection)
                }
            }

            listener.start(queue: .global(qos: .userInitiated))
        }

        isRunning = true
    }

    func stop() {
        listener?.cancel()
        listener = nil
        isRunning = false
        port = 0
    }

    // MARK: - Private

    private func setPort(_ p: UInt16) {
        self.port = p
    }

    private func claimStart() -> Bool {
        guard !_startResumed else { return false }
        _startResumed = true
        listener?.stateUpdateHandler = nil
        return true
    }

    private func handleConnection(_ connection: NWConnection) async {
        // loopback 외 접속 차단 (defense-in-depth)
        if case .hostPort(let host, _) = connection.endpoint {
            let hostStr = "\(host)"
            let isLoopback = hostStr == "127.0.0.1" || hostStr == "::1"
                || hostStr.hasPrefix("127.")
            if !isLoopback {
                print("[HookServer] 비loopback 접속 차단: \(hostStr)")
                connection.cancel()
                return
            }
        }

        connection.start(queue: .global(qos: .userInitiated))

        // HTTP/1.1 요청 수신 (단순 버퍼 읽기)
        let requestData = await receiveData(connection: connection)
        guard let requestData else {
            connection.cancel()
            return
        }

        let response = await processHTTPRequest(data: requestData)
        await sendResponse(connection: connection, response: response)
        connection.cancel()
    }

    private func receiveData(connection: NWConnection) async -> Data? {
        await withCheckedContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
                if let error {
                    print("[HookServer] receive error: \(error)")
                    continuation.resume(returning: nil)
                    return
                }
                continuation.resume(returning: data)
            }
        }
    }

    private func processHTTPRequest(data: Data) async -> HTTPResponse {
        guard let rawRequest = String(data: data, encoding: .utf8) else {
            return HTTPResponse(status: 400, body: #"{"error":"invalid encoding"}"#)
        }

        // HTTP 메서드 확인
        let lines = rawRequest.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            return HTTPResponse(status: 400, body: #"{"error":"empty request"}"#)
        }

        let parts = requestLine.components(separatedBy: " ")
        guard parts.count >= 2 else {
            return HTTPResponse(status: 400, body: #"{"error":"malformed request"}"#)
        }

        let method = parts[0]
        let path   = parts[1]

        guard path == "/hook" else {
            return HTTPResponse(status: 404, body: #"{"error":"not found"}"#)
        }

        guard method == "POST" else {
            return HTTPResponse(status: 405, body: #"{"error":"method not allowed"}"#)
        }

        // 공유 토큰 검증 (X-Voyage-Token 헤더)
        let tokenHeaderPrefix = "X-Voyage-Token: "
        let providedToken = lines.dropFirst().first(where: { $0.hasPrefix(tokenHeaderPrefix) })
            .map { String($0.dropFirst(tokenHeaderPrefix.count)) }
        guard providedToken == hookToken else {
            print("[HookServer] 토큰 검증 실패 — 요청 거부")
            return HTTPResponse(status: 401, body: #"{"error":"unauthorized"}"#)
        }

        // Body 추출 (빈 줄 이후)
        guard let bodyRange = rawRequest.range(of: "\r\n\r\n") else {
            return HTTPResponse(status: 400, body: #"{"error":"no body"}"#)
        }
        let bodyString = String(rawRequest[bodyRange.upperBound...])
        guard let bodyData = bodyString.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any] else {
            return HTTPResponse(status: 400, body: #"{"error":"invalid json"}"#)
        }

        return await processHookRequest(json: json)
    }

    private func processHookRequest(json: [String: Any]) async -> HTTPResponse {
        guard
            let agentIdString = json["agentId"] as? String,
            let agentId = UUID(uuidString: agentIdString),
            let runId = json["runId"] as? String,
            let toolName = json["tool_name"] as? String
        else {
            return HTTPResponse(status: 400, body: #"{"error":"missing required fields"}"#)
        }

        // tool_input JSON 직렬화
        let toolInputPayload: String
        if let toolInput = json["tool_input"],
           let payloadData = try? JSONSerialization.data(withJSONObject: toolInput),
           let payloadStr = String(data: payloadData, encoding: .utf8) {
            toolInputPayload = payloadStr
        } else {
            toolInputPayload = "{}"
        }

        // ApprovalRequest INSERT
        let approvalRequest: ApprovalRequest
        do {
            approvalRequest = try await store.insertApprovalRequest(
                agentId: agentId,
                runId: runId,
                kind: toolNameToApprovalKind(toolName),
                payload: toolInputPayload,
                triggerKind: .hook,
                toolName: toolName
            )
        } catch {
            return HTTPResponse(status: 500, body: #"{"error":"store error"}"#)
        }

        // CKSubscription 대기 (최대 24h)
        let decision: ApprovalStatus
        do {
            decision = try await store.waitForApprovalDecision(
                id: approvalRequest.id,
                timeout: 86400  // 24시간
            )
        } catch is ApprovalTimeoutError {
            let body = #"{"decision":"deny","reason":"승인 대기 시간(24h)이 초과되었습니다. 동일한 작업을 다시 시도하지 마세요."}"#
            return HTTPResponse(status: 200, body: body)
        } catch {
            return HTTPResponse(status: 500, body: #"{"error":"internal error"}"#)
        }

        switch decision {
        case .approved:
            return HTTPResponse(status: 200, body: #"{"decision":"allow"}"#)
        case .rejected:
            let body = #"{"decision":"deny","reason":"사용자가 이 작업을 승인하지 않았습니다. 동일한 작업을 다시 시도하지 마세요."}"#
            return HTTPResponse(status: 200, body: body)
        case .pending:
            let body = #"{"decision":"deny","reason":"승인 대기 시간(24h)이 초과되었습니다. 동일한 작업을 다시 시도하지 마세요."}"#
            return HTTPResponse(status: 200, body: body)
        }
    }

    private func toolNameToApprovalKind(_ toolName: String) -> ApprovalKind {
        switch toolName {
        case "write_file", "replace": return .fileWrite
        case "run_shell_command":     return .shell
        default:                      return .other
        }
    }

    private func sendResponse(connection: NWConnection, response: HTTPResponse) async {
        let statusText: String
        switch response.status {
        case 200: statusText = "OK"
        case 400: statusText = "Bad Request"
        case 404: statusText = "Not Found"
        case 405: statusText = "Method Not Allowed"
        case 500: statusText = "Internal Server Error"
        default:  statusText = "Error"
        }
        let httpResponse = "HTTP/1.1 \(response.status) \(statusText)\r\nContent-Type: application/json\r\nContent-Length: \(response.body.utf8.count)\r\nConnection: close\r\n\r\n\(response.body)"
        guard let data = httpResponse.data(using: .utf8) else { return }

        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            connection.send(content: data, completion: .contentProcessed { _ in
                continuation.resume()
            })
        }
    }
}

// MARK: - 내부 타입

private struct HTTPResponse {
    let status: Int
    let body: String
}
