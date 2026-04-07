// Voyage/Engine/HookInstaller.swift
import Foundation

/// Mac 앱 시작 시 ~/.Voyage/hooks/ 에 approval.sh / approval_mock.sh 를 설치/갱신한다.
struct HookInstaller {

    let hooksDirectory: URL

    // MARK: - 기본 경로

    static var defaultHooksDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".Voyage/hooks")
    }

    init(hooksDirectory: URL = HookInstaller.defaultHooksDirectory) {
        self.hooksDirectory = hooksDirectory
    }

    // MARK: - 설치

    /// approval.sh 및 approval_mock.sh 를 설치(또는 갱신)한다.
    /// Mac 앱 시작 시 호출한다.
    func install() throws {
        // 디렉터리 생성 (없으면)
        try FileManager.default.createDirectory(
            at: hooksDirectory,
            withIntermediateDirectories: true,
            attributes: nil
        )

        // approval.sh 설치
        let approvalShURL = hooksDirectory.appendingPathComponent("approval.sh")
        try writeScript(content: approvalShContent, to: approvalShURL)

        // approval_mock.sh 설치 (테스트용 — 항상 allow)
        let mockShURL = hooksDirectory.appendingPathComponent("approval_mock.sh")
        try writeScript(content: approvalMockShContent, to: mockShURL)
    }

    // MARK: - Private

    private func writeScript(content: String, to url: URL) throws {
        guard let data = content.data(using: .utf8) else {
            throw HookInstallerError.encodingFailed
        }
        try data.write(to: url, options: .atomic)
        // chmod 755
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755],
            ofItemAtPath: url.path
        )
    }

    // MARK: - 스크립트 내용

    private var approvalShContent: String {
        """
        #!/bin/bash
        INPUT=$(cat)
        CONNECT_TIMEOUT=${VOYAGE_HOOK_CONNECT_TIMEOUT_SECONDS:-2}
        MAX_TIME=${VOYAGE_HOOK_TIMEOUT_SECONDS:-10}
        RESPONSE=$(curl -s -f --connect-timeout "$CONNECT_TIMEOUT" --max-time "$MAX_TIME" -X POST "http://127.0.0.1:${VOYAGE_HOOK_PORT}/hook" \\
          -H "Content-Type: application/json" \\
          -d "$(echo "$INPUT" | jq \\
            --arg agentId "$VOYAGE_AGENT_ID" \\
            --arg runId "$VOYAGE_RUN_ID" \\
            '. + {agentId: $agentId, runId: $runId}')")

        if [ $? -ne 0 ] || [ -z "$RESPONSE" ]; then
          echo '{"decision":"deny","reason":"승인 서버에 연결할 수 없습니다. 동일한 작업을 다시 시도하지 마세요."}'
          exit 0
        fi

        echo "$RESPONSE"
        """
    }

    private var approvalMockShContent: String {
        """
        #!/bin/bash
        # approval_mock.sh — 테스트용. 모든 요청을 즉시 allow 처리한다.
        # 실제 HookServer 연결 없이 로컬 테스트 시 사용.
        echo '{"decision":"allow"}'
        """
    }
}

enum HookInstallerError: Error {
    case encodingFailed
}
