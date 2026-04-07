// Voyage/Engine/AppServer/JSONRPCModels.swift
import Foundation

struct JSONRPCRequest<P: Encodable>: Encodable {
    let jsonrpc: String = "2.0"
    let id: String
    let method: String
    let params: P
}

struct JSONRPCMessage: Decodable {
    let jsonrpc: String
    let id: String?
    let method: String?
    let params: AnyCodable?
    let result: AnyCodable?
    let error: JSONRPCError?
}

struct JSONRPCError: Decodable {
    let code: Int
    let message: String
    let data: AnyCodable?
}

struct EmptyParams: Encodable {}

struct ThreadStartParams: Encodable {
    let model: String
    let cwd: String
    let approvalPolicy: String
}

struct ThreadReadParams: Encodable {
    let threadId: String
}

struct ThreadResumeParams: Encodable {
    let threadId: String
}

struct TurnStartParams: Encodable {
    let threadId: String
    let input: [TurnInputItem]
}

struct TurnInputItem: Encodable {
    let type: String
    let role: String
    let content: String
}

struct TurnInterruptParams: Encodable {
    let threadId: String
    let turnId: String
}

struct RespondParams: Encodable {
    let id: String
    let decision: String
}

struct LoginStartParams: Encodable {
    let type: String
}

struct ThreadStartResult: Decodable {
    let threadId: String
}

struct LoginCompletedResult: Decodable {
    let success: Bool
}
