import XCTest
@testable import WallpaperCore

final class FolderAccessTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        try? FileManager.default.removeItem(at: folder)
    }

    func testReadableFolder() {
        XCTAssertEqual(FolderAccess.check(folder), .readable)
    }

    func testFolderWithoutPermissionIsDenied() throws {
        try XCTSkipIf(getuid() == 0, "root can read every folder")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: folder.path)
        XCTAssertEqual(FolderAccess.check(folder), .denied)
    }

    func testMissingFolderIsNotReportedAsDenied() {
        guard case .unavailable = FolderAccess.check(folder.appendingPathComponent("missing")) else {
            return XCTFail("expected .unavailable")
        }
    }
}
