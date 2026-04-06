import SwiftUI
import Combine

@main
struct VoyageApp: App {

    @StateObject private var appState = AppState()
    @StateObject private var storeVM = CloudKitStoreViewModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(appState)
                .environmentObject(storeVM)
        }
        .commands {
            #if DEBUG
            CommandMenu("Debug") {
                Button("승인 요청 시뮬레이션") {
                    // Codex approval 단독 테스트 — 스펙 "방법 A: Mac 앱 Debug 메뉴"
                    NotificationCenter.default.post(
                        name: .simulateApprovalRequest, object: nil
                    )
                }
                .keyboardShortcut("a", modifiers: [.command, .shift])
            }
            #endif
        }
    }
}

// MARK: - AppState

@MainActor
final class AppState: ObservableObject {

    nonisolated let objectWillChange = ObservableObjectPublisher()

    let hookServer: HookServer
    let hookInstaller: HookInstaller

    init() {
        #if DEBUG
        // 테스트 환경에서는 CloudKit 초기화 건너뜀 (entitlements 없어 CKContainer가 crash)
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            hookServer = HookServer(store: PreviewCloudKitStore())
            hookInstaller = HookInstaller()
            return
        }
        #endif

        let store = CloudKitStore.shared
        hookServer = HookServer(store: store)
        hookInstaller = HookInstaller()

        Task {
            await self.startupSequence()
        }
    }

    private func startupSequence() async {
        // 1. approval.sh 설치/갱신
        do {
            try hookInstaller.install()
            print("[Voyage] approval.sh 설치 완료: \(hookInstaller.hooksDirectory.path)")
        } catch {
            print("[Voyage] approval.sh 설치 실패: \(error)")
        }

        // 2. HookServer 시작
        do {
            try await hookServer.start()
            let port = await hookServer.port
            print("[Voyage] HookServer 시작 완료 — 포트: \(port)")
        } catch {
            print("[Voyage] HookServer 시작 실패: \(error)")
        }

        // 3. CKSubscription 등록 (ApprovalRequest INSERT 시 iPhone push)
        do {
            try await CKSubscriptionSetup.registerDefault()
        } catch {
            print("[Voyage] CKSubscription 등록 실패: \(error.localizedDescription)")
        }
    }
}

#if DEBUG
extension Notification.Name {
    static let simulateApprovalRequest = Notification.Name("simulateApprovalRequest")
}
#endif
