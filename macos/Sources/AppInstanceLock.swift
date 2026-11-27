import Darwin
import Foundation

/// A separate per-user UI lock; the Python collector retains its own locks.
/// Never unlink this file, or two lock owners could use different inodes.
final class AppInstanceLock {
    private var fd: Int32 = -1
    let notification: Notification.Name

    static func defaultLockDirectory() throws -> URL {
        guard let account = getpwuid(getuid()), let home = account.pointee.pw_dir else {
            throw NSError(domain: "AppInstanceLock", code: 2)
        }
        return URL(fileURLWithPath: String(cString: home), isDirectory: true)
            .appendingPathComponent("Library/Application Support/org.hourlyrate.ui-locks", isDirectory: true)
    }

    private static func checkDirectory(_ fd: Int32, privateDirectory: Bool) throws {
        var info = stat()
        let forbidden: mode_t = privateDirectory ? 0o077 : 0o022
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFDIR,
              info.st_uid == getuid(), (info.st_mode & forbidden) == 0 else {
            throw NSError(domain: "AppInstanceLock", code: 3)
        }
    }

    /// Open/create one directory relative to a verified directory descriptor.
    /// O_NOFOLLOW prevents a replacement symlink from redirecting the lock.
    private static func childDirectory(_ parentFD: Int32, _ name: String,
                                       privateDirectory: Bool) throws -> Int32 {
        var child = openat(parentFD, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        if child < 0 && errno == ENOENT {
            guard mkdirat(parentFD, name, 0o700) == 0 || errno == EEXIST else {
                throw NSError(domain: "AppInstanceLock", code: 2)
            }
            child = openat(parentFD, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        }
        guard child >= 0 else { throw NSError(domain: "AppInstanceLock", code: 2) }
        do {
            try checkDirectory(child, privateDirectory: privateDirectory)
            return child
        } catch {
            close(child)
            throw error
        }
    }

    private static func defaultDirectoryFD(homeDirectory: URL?) throws -> Int32 {
        let home: URL
        if let homeDirectory {
            home = homeDirectory
        } else {
            guard let account = getpwuid(getuid()), let path = account.pointee.pw_dir else {
                throw NSError(domain: "AppInstanceLock", code: 2)
            }
            home = URL(fileURLWithPath: String(cString: path), isDirectory: true)
        }
        let homeFD = open(home.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard homeFD >= 0 else { throw NSError(domain: "AppInstanceLock", code: 2) }
        defer { close(homeFD) }
        try checkDirectory(homeFD, privateDirectory: false)
        let libraryFD = try childDirectory(homeFD, "Library", privateDirectory: false)
        defer { close(libraryFD) }
        let supportFD = try childDirectory(libraryFD, "Application Support", privateDirectory: false)
        defer { close(supportFD) }
        return try childDirectory(supportFD, "org.hourlyrate.ui-locks", privateDirectory: true)
    }

    init(lockDirectory: URL? = nil, homeDirectory: URL? = nil) throws {
        let identifier = Bundle.main.bundleIdentifier ?? "org.hourlyrate.local.preview"
        guard identifier.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_")).contains($0) }) else {
            throw NSError(domain: "AppInstanceLock", code: 1)
        }
        notification = Notification.Name(identifier + ".show-floating")
        // Resolve the account's real home via the OS, not mutable HOME/TMPDIR.
        // Tests inject their own directory directly; the app never reads an
        // environment override for its production lock location.
        guard lockDirectory == nil || homeDirectory == nil else { throw NSError(domain: "AppInstanceLock", code: 2) }
        let directoryFD: Int32
        if let directory = lockDirectory {
            if mkdir(directory.path, 0o700) != 0 && errno != EEXIST {
                throw NSError(domain: "AppInstanceLock", code: 2)
            }
            directoryFD = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            guard directoryFD >= 0 else { throw NSError(domain: "AppInstanceLock", code: 2) }
        } else {
            directoryFD = try Self.defaultDirectoryFD(homeDirectory: homeDirectory)
        }
        defer { close(directoryFD) }
        try Self.checkDirectory(directoryFD, privateDirectory: true)
        let handle = openat(directoryFD, identifier + ".ui.lock", O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard handle >= 0 else { throw NSError(domain: "AppInstanceLock", code: 2) }
        var info = stat()
        guard fstat(handle, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_uid == getuid(), (info.st_mode & 0o077) == 0 else {
            close(handle)
            throw NSError(domain: "AppInstanceLock", code: 3)
        }
        guard flock(handle, LOCK_EX | LOCK_NB) == 0 else {
            close(handle)
            throw NSError(domain: "AppInstanceLock", code: 4)
        }
        fd = handle
    }

    deinit {
        if fd >= 0 { flock(fd, LOCK_UN); close(fd) }
    }
}
