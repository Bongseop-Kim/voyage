import Foundation
import Combine
import SwiftUI

/// CloudKitStoreProtocol을 ObservableObject로 감싸 Environment에 주입하는 래퍼.
/// View는 이 객체를 @EnvironmentObject로 받아 store에 접근한다.
@MainActor
final class CloudKitStoreViewModel: ObservableObject {

    nonisolated let objectWillChange = ObservableObjectPublisher()

    let store: CloudKitStoreProtocol

    init(store: CloudKitStoreProtocol) {
        self.store = store
    }

    /// 기본 CloudKitStore.shared를 사용하는 편의 이니셜라이저
    /// 테스트 환경에서는 PreviewCloudKitStore를 사용한다.
    convenience init() {
        #if DEBUG
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            self.init(store: PreviewCloudKitStore())
            return
        }
        #endif
        self.init(store: CloudKitStore.shared)
    }
}
