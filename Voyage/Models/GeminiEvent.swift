// Voyage/Models/GeminiEvent.swift
import Foundation

/// Gemini CLI --output-format stream-json JSONL 이벤트
struct GeminiEvent: Decodable {
    let type: String   // "init", "message", "tool_use", "tool_result", "result", "error"
    let content: AnyCodableValue?
    let stats: GeminiStats?   // "result" 이벤트에만 존재
    let message: String?      // "error" 이벤트 메시지
}

struct GeminiStats: Decodable {
    let total_tokens: Int
    let input_tokens: Int?    // optional — 구버전 CLI에서 없을 수 있음
    let output_tokens: Int
    let duration_ms: Int?
    let tool_calls: Int?
}

/// JSON Any 타입을 Decodable로 감싸는 타입 (content 필드 파싱용)
enum AnyCodableValue: Decodable {
    case string(String)
    case int(Int)
    case double(Double)
    case bool(Bool)
    case array([AnyCodableValue])
    case dictionary([String: AnyCodableValue])
    case null

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([AnyCodableValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: AnyCodableValue].self) {
            self = .dictionary(value)
        } else {
            self = .null
        }
    }

    /// content를 JSON 문자열로 직렬화 (CloudKit 저장용)
    var jsonString: String {
        switch self {
        case .string(let s): return s
        case .int(let i): return String(i)
        case .double(let d): return String(d)
        case .bool(let b): return String(b)
        case .null: return "null"
        case .array, .dictionary:
            if let data = try? JSONEncoder().encode(self),
               let str = String(data: data, encoding: .utf8) {
                return str
            }
            return ""
        }
    }
}

extension AnyCodableValue: Encodable {
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let s):     try container.encode(s)
        case .int(let i):        try container.encode(i)
        case .double(let d):     try container.encode(d)
        case .bool(let b):       try container.encode(b)
        case .null:              try container.encodeNil()
        case .array(let arr):    try container.encode(arr)
        case .dictionary(let d): try container.encode(d)
        }
    }
}
