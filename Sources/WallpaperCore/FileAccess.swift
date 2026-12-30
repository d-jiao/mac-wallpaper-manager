import Foundation

/// Whether this app may read a wallpaper folder or picture.
///
/// macOS asks before an app may read files on external and network drives, in Documents, and so on.
/// The answer belongs to one signed build of the app, so it can be lost when the app is rebuilt.
/// Without it, the files are still there and macOS can still show them, so they must not be mistaken
/// for missing ones.
public enum FileAccess: Equatable, Sendable {
    case readable
    /// It is there, but macOS doesn't let the app read it.
    case denied
    /// It can't be opened for another reason, usually because it or its drive is missing.
    case unavailable(reason: String)

    /// Tries to open the file or folder. If macOS hasn't asked the user yet, this makes it ask, and only
    /// returns once they answer, so don't call it on the main thread.
    public static func check(_ url: URL) -> FileAccess {
        let descriptor = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        if descriptor >= 0 {
            close(descriptor)
            return .readable
        }
        let code = errno
        return isDenial(code) ? .denied : .unavailable(reason: String(cString: strerror(code)))
    }

    /// False only if the file is known to be missing. `FileManager.fileExists` also returns false when
    /// the app isn't allowed to look. This doesn't open the file.
    public static func mayExist(_ path: String) -> Bool {
        var info = stat()
        return stat(path, &info) == 0 || isDenial(errno)
    }

    /// EPERM is what macOS's privacy protection returns; EACCES is ordinary file permissions.
    private static func isDenial(_ code: Int32) -> Bool {
        code == EPERM || code == EACCES
    }
}
