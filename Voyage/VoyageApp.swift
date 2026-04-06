import SwiftUI
import CloudKit

@main
struct VoyageApp: App {

    @StateObject private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(appState)
        }
    }
}

// MARK: - AppState

@MainActor
final class AppState: ObservableObject {

    let hookServer: HookServer
    let hookInstaller: HookInstaller

    init() {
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
            let container = CKContainer(identifier: "iCloud.ai.voyage")
            try await CKSubscriptionSetup.register(in: container)
        } catch {
            print("[Voyage] CKSubscription 등록 실패: \(error.localizedDescription)")
        }
    }
}
