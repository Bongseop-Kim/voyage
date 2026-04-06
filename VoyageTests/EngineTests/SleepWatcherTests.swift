// VoyageTests/EngineTests/SleepWatcherTests.swift
import XCTest
@testable import Voyage

final class SleepWatcherTests: XCTestCase {

    func test_startObserving_registersWithoutCrash() {
        let watcher = SleepWatcher()
        var sleepCalled = false
        var wakeCalled = false

        watcher.startObserving(
            onSleep: { sleepCalled = true },
            onWake: { wakeCalled = true }
        )

        watcher.stopObserving()
        XCTAssertFalse(sleepCalled)
        XCTAssertFalse(wakeCalled)
    }

    func test_stopObserving_idempotent() {
        let watcher = SleepWatcher()
        watcher.startObserving(onSleep: {}, onWake: {})
        watcher.stopObserving()
        watcher.stopObserving()
    }

    func test_stopObserving_beforeStart_doesNotCrash() {
        let watcher = SleepWatcher()
        watcher.stopObserving()
    }

    @MainActor
    func test_simulateSleep_callsOnSleepCallback() async {
        let watcher = SleepWatcher()
        let expectation = XCTestExpectation(description: "onSleep called")

        watcher.startObserving(
            onSleep: { expectation.fulfill() },
            onWake: {}
        )

        await watcher._simulateSleep()
        await fulfillment(of: [expectation], timeout: 1.0)
        watcher.stopObserving()
    }

    @MainActor
    func test_simulateWake_callsOnWakeCallback() async {
        let watcher = SleepWatcher()
        let expectation = XCTestExpectation(description: "onWake called")

        watcher.startObserving(
            onSleep: {},
            onWake: { expectation.fulfill() }
        )

        await watcher._simulateWake()
        await fulfillment(of: [expectation], timeout: 1.0)
        watcher.stopObserving()
    }
}
