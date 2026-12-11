import Foundation

/// Development shell: run the existing Python launcher, which owns the
/// directory lock and reuses an already-running service. No shell is involved.
enum ServiceLauncher {
    enum LaunchError: LocalizedError {
        case backendMissing, pythonMissing, startFailed, invalidDirectory
        var errorDescription: String? {
            switch self {
            case .backendMissing: return "应用资源不完整，找不到本机服务"
            case .pythonMissing: return "需要本机 Python 3.10 或更新版本"
            case .startFailed: return "本机服务未能启动；请查看应用日志"
            case .invalidDirectory: return "无法确定本机数据目录，请检查迁移状态"
            }
        }
    }

    private static func run(_ executable: String, _ arguments: [String], cwd: URL,
                            timeout: TimeInterval = 30) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = cwd
        var environment = ProcessInfo.processInfo.environment
        environment["PYTHONDONTWRITEBYTECODE"] = "1"
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
        if process.isRunning {
            process.terminate()
            throw LaunchError.startFailed
        }
        guard process.terminationStatus == 0 else { throw LaunchError.startFailed }
        return output.fileHandleForReading.readDataToEndOfFile()
    }

    private static func python(backend: URL) throws -> String {
        var candidates: [String] = []
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("runtime/bin/python3").path,
           FileManager.default.fileExists(atPath: bundled) {
            candidates.append(bundled)
        }
        if let explicit = ProcessInfo.processInfo.environment["HOURLY_RATE_PYTHON"], !explicit.isEmpty {
            guard explicit.hasPrefix("/") else { throw LaunchError.pythonMissing }
            candidates.append(explicit)
        } else {
            candidates += ["/opt/homebrew/bin/python3.12", "/opt/homebrew/bin/python3", "/usr/local/bin/python3.12", "/usr/local/bin/python3", "/usr/bin/python3"]
        }
        for candidate in candidates where FileManager.default.isExecutableFile(atPath: candidate) {
            if (try? run(candidate, ["-c", "import sys; sys.exit(sys.version_info < (3, 10))"], cwd: backend, timeout: 5)) != nil {
                return candidate
            }
        }
        throw LaunchError.pythonMissing
    }

    static func start(restartIfIncompatible: Bool = false) throws -> URL {
        guard let resources = Bundle.main.resourceURL else { throw LaunchError.backendMissing }
        let backend = resources.appendingPathComponent("backend", isDirectory: true)
        guard FileManager.default.isReadableFile(atPath: backend.appendingPathComponent("launcher.py").path) else {
            throw LaunchError.backendMissing
        }
        let executable = try python(backend: backend)
        let env = ProcessInfo.processInfo.environment
        let override = env["HOURLY_RATE_DATA_DIR"]?.trimmingCharacters(in: .whitespacesAndNewlines)
        var arguments = [backend.appendingPathComponent("launcher.py").path, "--no-browser"]
        if restartIfIncompatible { arguments.append("--restart-if-incompatible") }
        if let portText = env["HOURLY_RATE_PORT"], !portText.isEmpty {
            guard let port = Int(portText), (0...65535).contains(port) else { throw LaunchError.startFailed }
            arguments += ["--port", String(port)]
        }
        let directory: URL
        if let override, !override.isEmpty {
            directory = URL(fileURLWithPath: NSString(string: override).expandingTildeInPath, isDirectory: true)
            guard directory.path.hasPrefix("/") else { throw LaunchError.invalidDirectory }
            arguments += ["--data-dir", directory.path]
        } else {
            let output = try run(executable, [backend.appendingPathComponent("data_directory.py").path, "--print"], cwd: backend)
            guard let path = String(data: output, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  path.hasPrefix("/"), !path.contains("\n") else { throw LaunchError.invalidDirectory }
            directory = URL(fileURLWithPath: path, isDirectory: true)
        }
        _ = try run(executable, arguments, cwd: backend)
        return directory
    }
}
