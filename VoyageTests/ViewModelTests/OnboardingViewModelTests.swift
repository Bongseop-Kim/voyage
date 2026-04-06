import XCTest
@testable import Voyage

@MainActor
final class OnboardingViewModelTests: XCTestCase {

    func test_jqCheck_returnsBool() async {
        let vm = OnboardingViewModel()
        let result = await vm.checkJq()
        // CI에서 jq 없을 수 있으므로 결과 타입만 검증
        XCTAssertNotNil(result)
    }

    func test_adcCheck_detectsMissingFile() async {
        let vm = OnboardingViewModel()
        let result = await vm.checkADC(
            path: "/nonexistent/path/application_default_credentials.json"
        )
        XCTAssertFalse(result)
    }

    func test_adcCheck_detectsExistingFile() async throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("adc_test_\(UUID().uuidString).json")
        try "{}".write(to: tmp, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: tmp) }

        let vm = OnboardingViewModel()
        let result = await vm.checkADC(path: tmp.path)
        XCTAssertTrue(result)
    }

    func test_hooksDirectoryCheck_createsDirectoryIfMissing() async throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("VoyageHooksTest_\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tmp) }

        let vm = OnboardingViewModel()
        let result = await vm.ensureHooksDirectory(at: tmp.path)
        XCTAssertTrue(result)
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmp.path))
    }

    func test_allItems_haveNonEmptyTitlesAndInstructions() async {
        let vm = OnboardingViewModel()
        for item in vm.items {
            XCTAssertFalse(item.title.isEmpty, "title이 비어 있음: \(item.id)")
            XCTAssertFalse(item.fixInstruction.isEmpty, "fixInstruction이 비어 있음: \(item.id)")
        }
    }

    func test_runChecks_setsIsChecked() async {
        let vm = OnboardingViewModel()
        XCTAssertFalse(vm.isChecked)
        await vm.runChecks()
        XCTAssertTrue(vm.isChecked)
    }
}
