import XCTest
@testable import WallpaperCore

final class FileAccessTests: XCTestCase {
    private func temporaryFile() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("FileAccessTests-\(UUID().uuidString).jpg")
        try Data("picture".utf8).write(to: url)
        addTeardownBlock {
            try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
            try? FileManager.default.removeItem(at: url)
        }
        return url
    }

    func testReadableFileAndFolder() throws {
        let file = try temporaryFile()
        XCTAssertEqual(FileAccess.check(file.path), .allowed)
        XCTAssertEqual(FileAccess.check(file.deletingLastPathComponent().path), .allowed)
    }

    func testMissingFile() {
        XCTAssertEqual(FileAccess.check("/nonexistent-\(UUID().uuidString)/picture.jpg"), .missing)
    }

    /// A file the app may not open still exists: it must not be treated as missing.
    func testUnreadableFileIsDeniedNotMissing() throws {
        try XCTSkipIf(getuid() == 0, "root can open any file")
        let file = try temporaryFile()
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        XCTAssertEqual(FileAccess.check(file.path), .denied)
    }
}

final class FolderMembershipTests: XCTestCase {
    func testInsideAnyOfFolders() {
        let folders = [URL(fileURLWithPath: "/Volumes/Kravis/壁纸"), URL(fileURLWithPath: "/Volumes/Kravis/壁纸竖")]
        XCTAssertTrue(CurrentPictureTracker.path("/Volumes/Kravis/壁纸/wallhaven-7pj1vv.jpg", isInsideAnyOf: folders))
        XCTAssertTrue(CurrentPictureTracker.path("/Volumes/Kravis/壁纸竖/wallhaven-pokdrj.jpg", isInsideAnyOf: folders))
        XCTAssertFalse(CurrentPictureTracker.path("/Volumes/Kravis/壁纸横/x.jpg", isInsideAnyOf: folders))
        XCTAssertFalse(CurrentPictureTracker.path("/System/Library/Fonts/x.ttf", isInsideAnyOf: folders))
    }
}
