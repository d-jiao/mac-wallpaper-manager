import Foundation

/// Whether this app may read a wallpaper folder.
///
/// macOS asks before an app may read folders on external drives, in Documents, and so on. The answer
/// belongs to one signed build of the app, so it can be lost when the app is rebuilt. Without it, the
/// folder's path is still known but opening the folder fails.
public enum FolderAccess: Equatable, Sendable {
    case readable
    /// The folder is there, but macOS doesn't let the app read it.
    case denied
    /// The folder can't be opened for another reason, usually because it or its drive is missing.
    case unavailable(reason: String)

    /// Tries to open the folder. If macOS hasn't asked the user yet, this makes it ask, and only
    /// returns once they answer, so don't call it on the main thread.
    public static func check(_ folder: URL) -> FolderAccess {
        if let directory = opendir(folder.path) {
            closedir(directory)
            return .readable
        }
        let code = errno
        return code == EPERM || code == EACCES ? .denied : .unavailable(reason: String(cString: strerror(code)))
    }
}
