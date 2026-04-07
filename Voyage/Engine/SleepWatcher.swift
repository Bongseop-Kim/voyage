// Voyage/Engine/SleepWatcher.swift
import AppKit

/// macOS sleep/wake 이벤트를 NSWorkspace 노티피케이션으로 감지한다.
final class SleepWatcher {

    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var onSleepHandler: (() -> Void)?
    private var onWakeHandler: (() -> Void)?

    deinit {
        stopObserving()
    }

    func startObserving(
        onSleep: @escaping () -> Void,
        onWake: @escaping () -> Void
    ) {
        stopObserving()
        onSleepHandler = onSleep
        onWakeHandler = onWake

        let nc = NSWorkspace.shared.notificationCenter

        sleepObserver = nc.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.onSleepHandler?()
        }

        wakeObserver = nc.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.onWakeHandler?()
        }
    }

    func stopObserving() {
        let nc = NSWorkspace.shared.notificationCenter
        if let obs = sleepObserver {
            nc.removeObserver(obs)
            sleepObserver = nil
        }
        if let obs = wakeObserver {
            nc.removeObserver(obs)
            wakeObserver = nil
        }
        onSleepHandler = nil
        onWakeHandler = nil
    }

    // MARK: - Test Hooks

    /// 테스트 전용: sleep 이벤트를 직접 트리거한다.
    func _simulateSleep() async {
        onSleepHandler?()
    }

    /// 테스트 전용: wake 이벤트를 직접 트리거한다.
    func _simulateWake() async {
        onWakeHandler?()
    }
}
