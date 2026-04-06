// VoyageTests/EngineTests/HookInstallerTests.swift
import XCTest
@testable import Voyage

final class HookInstallerTests: XCTestCase {

    var tempDir: URL!

    override func setUp() {
        super.setUp()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("VoyageHookInstallerTest-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        super.tearDown()
        try? FileManager.default.removeItem(at: tempDir)
    }

    func test_install_createsApprovalSh() throws {
        let installer = HookInstaller(hooksDirectory: tempDir)
        try installer.install()

        let approvalShURL = tempDir.appendingPathComponent("approval.sh")
        XCTAssertTrue(FileManager.default.fileExists(atPath: approvalShURL.path))
    }

    func test_install_approvalSh_isExecutable() throws {
        let installer = HookInstaller(hooksDirectory: tempDir)
        try installer.install()

        let approvalShURL = tempDir.appendingPathComponent("approval.sh")
        let attributes = try FileManager.default.attributesOfItem(atPath: approvalShURL.path)
        let permissions = attributes[.posixPermissions] as? Int
        // 0o755 — 소유자 실행 비트 확인
        XCTAssertNotNil(permissions)
        XCTAssertEqual(permissions! & 0o100, 0o100, "소유자 실행 비트가 설정되어야 함")
    }

    func test_install_approvalSh_containsRequiredContent() throws {
        let installer = HookInstaller(hooksDirectory: tempDir)
        try installer.install()

        let approvalShURL = tempDir.appendingPathComponent("approval.sh")
        let content = try String(contentsOf: approvalShURL, encoding: .utf8)

        XCTAssertTrue(content.contains("#!/bin/bash"))
        XCTAssertTrue(content.contains("VOYAGE_HOOK_PORT"))
        XCTAssertTrue(content.contains("VOYAGE_AGENT_ID"))
        XCTAssertTrue(content.contains("VOYAGE_RUN_ID"))
        XCTAssertTrue(content.contains("/hook"))
        XCTAssertTrue(content.contains("curl"))
        XCTAssertTrue(content.contains("decision"))
    }

    func test_install_createsMockSh() throws {
        let installer = HookInstaller(hooksDirectory: tempDir)
        try installer.install()

        let mockShURL = tempDir.appendingPathComponent("approval_mock.sh")
        XCTAssertTrue(FileManager.default.fileExists(atPath: mockShURL.path))
    }

    func test_install_mockSh_containsAlwaysAllow() throws {
        let installer = HookInstaller(hooksDirectory: tempDir)
        try installer.install()

        let mockShURL = tempDir.appendingPathComponent("approval_mock.sh")
        let content = try String(contentsOf: mockShURL, encoding: .utf8)
        XCTAssertTrue(content.contains(#""decision":"allow""#))
    }

    func test_install_calledTwice_overwritesFiles() throws {
        let installer = HookInstaller(hooksDirectory: tempDir)
        try installer.install()
        // 두 번 호출해도 오류 없이 덮어쓰기
        XCTAssertNoThrow(try installer.install())
    }

    func test_install_createsHooksDirectory_ifAbsent() throws {
        let nonExistentDir = tempDir.appendingPathComponent("hooks")
        let installer = HookInstaller(hooksDirectory: nonExistentDir)
        try installer.install()

        XCTAssertTrue(FileManager.default.fileExists(atPath: nonExistentDir.path))
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: nonExistentDir.appendingPathComponent("approval.sh").path
            )
        )
    }
}
