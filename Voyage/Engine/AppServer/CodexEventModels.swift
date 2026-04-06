// Voyage/Engine/AppServer/CodexEventModels.swift
import Foundation

struct OutputDeltaEvent: Decodable {
    let delta: String
    let turnId: String
}

struct RequestApprovalEvent: Decodable {
    let id: String
    let type: String
    let turnId: String
    let command: String?
    let filePath: String?
}

struct CodexTokenSnapshot: Decodable {
    let inputTokens: Int
    let outputTokens: Int
    let cachedInputTokens: Int
}

struct TokenUsageUpdatedEvent: Decodable {
    let tokenUsage: CodexTokenSnapshot
}

struct TurnCompletedEvent: Decodable {
    let turnId: String
    let usage: CodexTokenSnapshot?
}

struct RateLimitEntry: Decodable {
    let usedPercent: Double
    let resetsAt: Date

    enum CodingKeys: String, CodingKey {
        case usedPercent, resetsAt
    }

    init(usedPercent: Double, resetsAt: Date) {
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        usedPercent = try container.decode(Double.self, forKey: .usedPercent)
        let resetsAtStr = try container.decode(String.self, forKey: .resetsAt)
        let formatter = ISO8601DateFormatter()
        guard let date = formatter.date(from: resetsAtStr) else {
            throw DecodingError.dataCorruptedError(
                forKey: .resetsAt, in: container,
                debugDescription: "resetsAt ISO8601 파싱 실패: \(resetsAtStr)"
            )
        }
        resetsAt = date
    }
}

struct RateLimits: Decodable {
    let primary: RateLimitEntry
    let secondary: RateLimitEntry?

    var isOverThreshold: Bool {
        if primary.usedPercent >= 90 { return true }
        if let sec = secondary, sec.usedPercent >= 90 { return true }
        return false
    }

    var earliestResetsAt: Date {
        guard let sec = secondary else { return primary.resetsAt }
        return min(primary.resetsAt, sec.resetsAt)
    }
}

struct RateLimitsUpdatedEvent: Decodable {
    let rateLimits: RateLimits
}

struct LoginStartResult: Decodable {
    let authUrl: String
}
