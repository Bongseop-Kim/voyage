import Foundation
import Combine
import SwiftUI

struct OnboardingItem: Identifiable {
    let id = UUID()
    let title: String
    let checkAction: () async -> Bool
    let fixInstruction: String
    var isPassed: Bool = false
    var isChecking: Bool = false
}

@MainActor
final class OnboardingViewModel: ObservableObject {
    @Published var items: [OnboardingItem] = []
    @Published var isChecked: Bool = false
    @Published var allPassed: Bool = false

    init() {
        items = makeItems()
    }

    // MARK: - 개별 체크 로직 (테스트 가능하도록 분리)

    func checkJq() async -> Bool {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = ["which", "jq"]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = Pipe()
            do {
                try process.run()
                process.waitUntilExit()
                continuation.resume(returning: process.terminationStatus == 0)
            } catch {
                continuation.resume(returning: false)
            }
        }
    }

    func checkADC(
        path: String = "\(NSHomeDirectory())/.config/gcloud/application_default_credentials.json"
    ) async -> Bool {
        FileManager.default.fileExists(atPath: path)
    }

    func ensureHooksDirectory(at path: String = "\(NSHomeDirectory())/.Voyage/hooks") async -> Bool {
        let url = URL(fileURLWithPath: path)
        if FileManager.default.fileExists(atPath: path) { return true }
        do {
            try FileManager.default.createDirectory(
                at: url,
                withIntermediateDirectories: true
            )
            return true
        } catch {
            return false
        }
    }

    // Codex 바이너리 존재 여부로 설치 확인
    func checkCodexInstalled() async -> Bool {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = ["which", "codex"]
            process.standardOutput = Pipe()
            process.standardError = Pipe()
            do {
                try process.run()
                process.waitUntilExit()
                continuation.resume(returning: process.terminationStatus == 0)
            } catch {
                continuation.resume(returning: false)
            }
        }
    }

    // MARK: - 전체 체크 실행

    func runChecks() async {
        for index in items.indices {
            items[index].isChecking = true
            items[index].isPassed = await items[index].checkAction()
            items[index].isChecking = false
        }
        isChecked = true
        allPassed = items.allSatisfy(\.isPassed)
    }

    // MARK: - 아이템 정의

    private func makeItems() -> [OnboardingItem] {
        [
            OnboardingItem(
                title: "Codex 설치 확인",
                checkAction: { [weak self] in
                    await self?.checkCodexInstalled() ?? false
                },
                fixInstruction: "터미널에서 `npm install -g @openai/codex` 실행 후 ChatGPT Pro/Plus 로그인이 필요합니다."
            ),
            OnboardingItem(
                title: "Gemini ADC 설정 확인",
                checkAction: { [weak self] in
                    await self?.checkADC() ?? false
                },
                fixInstruction: "터미널에서 `gcloud auth application-default login`을 실행하세요."
            ),
            OnboardingItem(
                title: "jq 설치 확인",
                checkAction: { [weak self] in
                    await self?.checkJq() ?? false
                },
                fixInstruction: "터미널에서 `brew install jq`를 실행하세요. (approval.sh 의존성)"
            ),
            OnboardingItem(
                title: "~/.Voyage/hooks/ 디렉터리 확인",
                checkAction: { [weak self] in
                    await self?.ensureHooksDirectory() ?? false
                },
                fixInstruction: "디렉터리를 자동으로 생성합니다. 실패 시 터미널에서 `mkdir -p ~/.Voyage/hooks`를 실행하세요."
            ),
        ]
    }
}
