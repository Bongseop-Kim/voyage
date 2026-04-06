// Voyage/Engine/RedactionFilter.swift
import Foundation

struct RedactionFilter {

    // MARK: - 공개 인터페이스

    /// 텍스트에서 민감 정보를 마스킹한다. CloudKit 저장 전 반드시 통과해야 한다.
    static func redact(_ text: String) -> String {
        var result = text

        // 1. 홈 경로 치환 (/Users/{username} → ~)
        result = replaceHomePath(result)

        // 2. API 키 패턴 마스킹
        result = applyPatterns(result)

        return result
    }

    // MARK: - Private

    private static func replaceHomePath(_ text: String) -> String {
        let username = NSUserName()
        return text.replacingOccurrences(of: "/Users/\(username)", with: "~")
    }

    private static func applyPatterns(_ text: String) -> String {
        var result = text
        for pattern in redactionPatterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { continue }
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(
                in: result,
                options: [],
                range: range,
                withTemplate: "[REDACTED]"
            )
        }
        return result
    }

    /// 마스킹 대상 정규식 패턴 목록
    private static let redactionPatterns: [String] = [
        // OpenAI API 키: sk- 로 시작하는 20자 이상 토큰
        #"sk-[A-Za-z0-9\-_]{20,}"#,
        // Google API 키: AIza 로 시작하는 35자 토큰
        #"AIza[A-Za-z0-9\-_]{35}"#,
        // GitHub 토큰: ghp_, gho_, ghs_, ghr_ 접두사
        #"gh[pors]_[A-Za-z0-9]{36}"#,
        // Bearer 토큰 (Authorization 헤더 값)
        #"(?i)bearer\s+[A-Za-z0-9\-_\.~+/]+=*"#,
        // JWT 토큰 (eyJ 로 시작하는 세 파트)
        #"eyJ[A-Za-z0-9\-_]+\.[A-Za-z0-9\-_]+\.[A-Za-z0-9\-_]+"#,
        // 이메일 주소
        #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#,
        // AWS 액세스 키
        #"(?:AKIA|ASIA|AROA|AIDA)[A-Z0-9]{16}"#,
    ]
}
