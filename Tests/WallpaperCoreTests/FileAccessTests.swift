import XCTest
@testable import WallpaperCore

final class FileAccessTests: XCTestCase {
    private var folder: URL!
    private var picture: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        picture = folder.appendingPathComponent("one.jpg")
        try Data([1]).write(to: picture)
    }

    override func tearDownWithError() throws {
        try? setPermissions(0o700, on: folder)
        try? FileManager.default.removeItem(at: folder)
    }

    private func setPermissions(_ permissions: Int, on url: URL) throws {
        try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: url.path)
    }

    func testReadableFolderAndPicture() {
        XCTAssertEqual(FileAccess.check(folder), .readable)
        XCTAssertEqual(FileAccess.check(picture), .readable)
        XCTAssertTrue(FileAccess.mayExist(picture.path))
    }

    func testPictureInAFolderWithoutPermissionIsDeniedButNotMissing() throws {
        try XCTSkipIf(getuid() == 0, "root can read every folder")
        try setPermissions(0, on: folder)
        XCTAssertEqual(FileAccess.check(folder), .denied)
        XCTAssertEqual(FileAccess.check(picture), .denied)
        XCTAssertTrue(FileAccess.mayExist(picture.path))
    }

    func testMissingFileIsNotReportedAsDenied() {
        let missing = folder.appendingPathComponent("missing.jpg")
        guard case .unavailable = FileAccess.check(missing) else {
            return XCTFail("expected .unavailable")
        }
        XCTAssertFalse(FileAccess.mayExist(missing.path))
    }
}
