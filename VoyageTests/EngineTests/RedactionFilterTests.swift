// VoyageTests/EngineTests/RedactionFilterTests.swift
import XCTest
@testable import Voyage

final class RedactionFilterTests: XCTestCase {

    // MARK: - API 키 패턴

    func test_redact_openAIKey_masked() {
        let input = "Authorization: Bearer sk-proj-abcdefghijklmnopqrstuvwxyz1234567890ABCD"
        let result = RedactionFilter.redact(input)
        XCTAssertFalse(result.contains("sk-proj-abcdefghijklmnopqrstuvwxyz1234567890ABCD"))
        XCTAssertTrue(result.contains("[REDACTED]"))
    }

    func test_redact_googleAPIKey_masked() {
        let input = "key=AIzaSyBxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"
        let result = RedactionFilter.redact(input)
        XCTAssertFalse(result.contains("AIzaSyBxxxxxxxxxxxxxxxxxxxxxxxxxxxxxxx"))
        XCTAssertTrue(result.contains("[REDACTED]"))
    }

    func test_redact_githubToken_masked() {
        let input = "token ghp_aBcDeFgHiJkLmNoPqRsTuVwXyZ123456"
        let result = RedactionFilter.redact(input)
        XCTAssertFalse(result.contains("ghp_aBcDeFgHiJkLmNoPqRsTuVwXyZ123456"))
        XCTAssertTrue(result.contains("[REDACTED]"))
    }

    // MARK: - Bearer 토큰

    func test_redact_bearerToken_masked() {
        let input = "Authorization: Bearer eyJhbGciOiJSUzI1NiIsInR5cCI6IkpXVCJ9.payload.signature"
        let result = RedactionFilter.redact(input)
        XCTAssertFalse(result.contains("eyJhbGciOiJSUzI1NiIsInR5cCI6IkpXVCJ9"))
        XCTAssertTrue(result.contains("[REDACTED]"))
    }

    // MARK: - 홈 경로 치환

    func test_redact_homePath_replaced() {
        let username = NSUserName()
        let input = "파일 경로: /Users/\(username)/Documents/secret.txt"
        let result = RedactionFilter.redact(input)
        XCTAssertFalse(result.contains("/Users/\(username)"))
        XCTAssertTrue(result.contains("~/Documents/secret.txt"))
    }

    func test_redact_multipleHomePaths_allReplaced() {
        let username = NSUserName()
        let input = "/Users/\(username)/a.txt 그리고 /Users/\(username)/b.txt"
        let result = RedactionFilter.redact(input)
        XCTAssertEqual(result, "~/a.txt 그리고 ~/b.txt")
    }

    // MARK: - 이메일

    func test_redact_email_masked() {
        let input = "contact user@example.com for support"
        let result = RedactionFilter.redact(input)
        XCTAssertFalse(result.contains("user@example.com"))
        XCTAssertTrue(result.contains("[REDACTED]"))
    }

    // MARK: - 안전한 텍스트 통과

    func test_redact_safeText_unchanged() {
        let input = "에이전트가 파일을 작성했습니다: README.md"
        let result = RedactionFilter.redact(input)
        XCTAssertEqual(result, input)
    }

    func test_redact_emptyString_unchanged() {
        XCTAssertEqual(RedactionFilter.redact(""), "")
    }

    // MARK: - 복합 패턴

    func test_redact_multiplePatterns_allMasked() {
        let username = NSUserName()
        let input = "sk-testkey123 at /Users/\(username)/work user@test.com"
        let result = RedactionFilter.redact(input)
        XCTAssertFalse(result.contains("sk-testkey123"))
        XCTAssertFalse(result.contains("/Users/\(username)"))
        XCTAssertFalse(result.contains("user@test.com"))
    }
}
