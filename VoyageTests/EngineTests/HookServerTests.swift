// VoyageTests/EngineTests/HookServerTests.swift
import XCTest
import Foundation
@testable import Voyage

final class HookServerTests: XCTestCase {

    var server: HookServer!
    var store: MockStoreV4!

    override func setUp() async throws {
        store = MockStoreV4()
        server = HookServer(store: store)
        try await server.start()
    }

    override func tearDown() async throws {
        await server.stop()
    }

    // MARK: - 서버 시작 / 포트 바인딩

    func test_start_bindsRandomPort() async throws {
        let port = await server.port
        XCTAssertGreaterThan(port, 0)
        XCTAssertLessThanOrEqual(port, 65535)
    }

    func test_start_calledTwice_doesNotThrow() async throws {
        // 이미 시작된 서버에 start()를 다시 호출해도 안전해야 함
        try await server.start()
        let port = await server.port
        XCTAssertGreaterThan(port, 0)
    }

    // MARK: - POST /hook — allow 응답

    func test_postHook_withApprovedDecision_returnsAllow() async throws {
        // MockStoreV4.waitForApprovalDecision → .approved 반환
        let port = await server.port
        let url = URL(string: "http://127.0.0.1:\(port)/hook")!

        let requestBody: [String: Any] = [
            "hook_event_name": "BeforeTool",
            "tool_name": "run_shell_command",
            "tool_input": ["command": "ls -la"],
            "session_id": "sess-001",
            "agentId": UUID().uuidString,
            "runId": "run-001",
            "transcript_path": "/tmp/transcript.json"
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: requestBody)

        let (data, response) = try await URLSession.shared.data(for: request)
        let httpResponse = response as! HTTPURLResponse

        XCTAssertEqual(httpResponse.statusCode, 200)

        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        XCTAssertEqual(json["decision"] as? String, "allow")
    }

    func test_postHook_insertsApprovalRequest() async throws {
        let port = await server.port
        let url = URL(string: "http://127.0.0.1:\(port)/hook")!
        let agentId = UUID()

        let requestBody: [String: Any] = [
            "hook_event_name": "BeforeTool",
            "tool_name": "write_file",
            "tool_input": ["path": "/tmp/test.txt", "content": "hello"],
            "session_id": "sess-002",
            "agentId": agentId.uuidString,
            "runId": "run-002",
            "transcript_path": "/tmp/transcript.json"
        ]

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: requestBody)

        _ = try await URLSession.shared.data(for: request)

        let reqs = await store.insertedApprovalRequests
        XCTAssertEqual(reqs.count, 1)
        let req = reqs[0]
        XCTAssertEqual(req.triggerKind, .hook)
        XCTAssertEqual(req.toolName, "write_file")
    }

    // MARK: - 잘못된 요청

    func test_postHook_invalidJSON_returns400() async throws {
        let port = await server.port
        let url = URL(string: "http://127.0.0.1:\(port)/hook")!

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("not json".utf8)

        let (_, response) = try await URLSession.shared.data(for: request)
        let httpResponse = response as! HTTPURLResponse
        XCTAssertEqual(httpResponse.statusCode, 400)
    }

    func test_getHook_methodNotAllowed_returns405() async throws {
        let port = await server.port
        let url = URL(string: "http://127.0.0.1:\(port)/hook")!

        var request = URLRequest(url: url)
        request.httpMethod = "GET"

        let (_, response) = try await URLSession.shared.data(for: request)
        let httpResponse = response as! HTTPURLResponse
        XCTAssertEqual(httpResponse.statusCode, 405)
    }
}
