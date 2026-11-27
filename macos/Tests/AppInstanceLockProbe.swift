// Test-only subprocess. Uses a random synthetic bundle identifier, never the
// application's normal identifier, so no running user instance is touched.
import Darwin
import Foundation

@main struct AppInstanceLockProbe {
    static func main() {
        guard let expected = ProcessInfo.processInfo.environment["HOURLY_RATE_TEST_BUNDLE_ID"],
              expected.hasPrefix("test.hourlyrate.lock."),
              expected == Bundle.main.bundleIdentifier,
              expected.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-_")).contains($0) }),
              CommandLine.arguments.count == 2 else {
            exit(2)
        }

        switch CommandLine.arguments[1] {
        case "path":
            guard let directory = try? AppInstanceLock.defaultLockDirectory() else { exit(3) }
            FileHandle.standardOutput.write(Data((directory.path + "\n").utf8))
        case "home-probe":
            guard let home = ProcessInfo.processInfo.environment["HOURLY_RATE_TEST_FAKE_HOME"],
                  home.hasPrefix("/") else { exit(2) }
            do {
                let lock = try AppInstanceLock(homeDirectory: URL(fileURLWithPath: home, isDirectory: true))
                withExtendedLifetime(lock) {
                    FileHandle.standardOutput.write(Data("ACQUIRED\n".utf8))
                }
            } catch let error as NSError {
                guard error.domain == "AppInstanceLock" && (error.code == 2 || error.code == 3) else { exit(4) }
                FileHandle.standardOutput.write(Data("REFUSED\n".utf8))
            }
        case "hold", "probe":
            guard let directory = ProcessInfo.processInfo.environment["HOURLY_RATE_TEST_LOCK_DIR"],
                  directory.hasPrefix("/") else { exit(2) }
            do {
                let lock = try AppInstanceLock(lockDirectory: URL(fileURLWithPath: directory, isDirectory: true))
                withExtendedLifetime(lock) {
                    FileHandle.standardOutput.write(Data("ACQUIRED\n".utf8))
                    if CommandLine.arguments[1] == "hold" { _ = readLine() }
                }
            } catch let error as NSError {
                guard error.domain == "AppInstanceLock" && error.code == 4 else { exit(4) }
                FileHandle.standardOutput.write(Data("BUSY\n".utf8))
            }
        default:
            exit(2)
        }
    }
}
