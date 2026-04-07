import XCTest
@testable import Voyage

final class JSONRPCModelsTests: XCTestCase {

    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()

    func test_jsonRPCRequest_encodesCorrectly() throws {
        let params = TurnInputItem(type: "message", role: "user", content: "hello")
        let request = JSONRPCRequest(id: "req-1", method: "turn/start", params: params)
        let data = try encoder.encode(request)
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        XCTAssertEqual(json["jsonrpc"] as? String, "2.0")
        XCTAssertEqual(json["id"] as? String, "req-1")
        XCTAssertEqual(json["method"] as? String, "turn/start")
    }

    func test_jsonRPCMessage_decodesNotification() throws {
        let json = """
        {"jsonrpc":"2.0","method":"outputDelta","params":{"delta":"hello","turnId":"t1"}}
        """.data(using: .utf8)!
        let msg = try decoder.decode(JSONRPCMessage.self, from: json)
        XCTAssertEqual(msg.method, "outputDelta")
        XCTAssertNil(msg.id)
        XCTAssertNil(msg.error)
    }

    func test_jsonRPCMessage_decodesResponse() throws {
        let json = """
        {"jsonrpc":"2.0","id":"req-1","result":{"threadId":"t-abc"}}
        """.data(using: .utf8)!
        let msg = try decoder.decode(JSONRPCMessage.self, from: json)
        XCTAssertEqual(msg.id, "req-1")
        XCTAssertNil(msg.method)
        XCTAssertNotNil(msg.result)
        let dict = msg.result?.dictionaryValue()
        XCTAssertEqual(dict?["threadId"] as? String, "t-abc")
    }

    func test_jsonRPCMessage_decodesError() throws {
        let json = """
        {"jsonrpc":"2.0","id":"req-2","error":{"code":-32600,"message":"Invalid Request"}}
        """.data(using: .utf8)!
        let msg = try decoder.decode(JSONRPCMessage.self, from: json)
        XCTAssertEqual(msg.error?.code, -32600)
        XCTAssertEqual(msg.error?.message, "Invalid Request")
    }

    func test_threadStartParams_encodesCorrectly() throws {
        let params = ThreadStartParams(model: "gpt-4o", cwd: "/tmp", approvalPolicy: "auto")
        let data = try encoder.encode(params)
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        XCTAssertEqual(json["model"] as? String, "gpt-4o")
        XCTAssertEqual(json["cwd"] as? String, "/tmp")
        XCTAssertEqual(json["approvalPolicy"] as? String, "auto")
    }

    func test_turnStartParams_encodesInputItems() throws {
        let items = [TurnInputItem(type: "message", role: "user", content: "test")]
        let params = TurnStartParams(threadId: "t1", input: items)
        let data = try encoder.encode(params)
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        XCTAssertEqual(json["threadId"] as? String, "t1")
        let inputArr = json["input"] as? [[String: Any]]
        XCTAssertEqual(inputArr?.count, 1)
        XCTAssertEqual(inputArr?.first?["content"] as? String, "test")
    }

    func test_emptyParams_encodesAsEmptyObject() throws {
        let data = try encoder.encode(EmptyParams())
        let json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        XCTAssertTrue(json.isEmpty)
    }
}
