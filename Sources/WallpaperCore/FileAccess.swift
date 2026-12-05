import Foundation

/// Whether this app may open a file or folder.
///
/// macOS's privacy protection doesn't let an app open files on external and network drives, or in
/// Desktop, Documents, Downloads and iCloud Drive, until the user allows it. Those files still exist,
/// and macOS's wallpaper process can still show them, so they must not be mistaken for missing ones.
public enum FileAccess: Equatable, Sendable {
    case allowed
    case missing
    /// The file exists, but macOS doesn't let this app open it.
    case denied

    public static func check(_ path: String) -> FileAccess {
        let descriptor = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        if descriptor >= 0 {
            close(descriptor)
            return .allowed
        }
        let error = errno
        // EPERM is what the privacy protection returns; EACCES is ordinary file permissions.
        return error == EPERM || error == EACCES ? .denied : .missing
    }
}
