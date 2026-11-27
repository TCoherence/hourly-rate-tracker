import Foundation

/// Invoked only by test_service_bridge.py against a temporary mock server.
@main
struct ServiceBridgeSmoke {
    static func main() async {
        do {
            guard CommandLine.arguments.count == 3 else { throw TestError.failed }
            let bridge = ServiceBridge(directory: URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true))
            switch CommandLine.arguments[2] {
            case "normal":
                let first = try await bridge.dashboard()
                guard first.settings.trackingEnabled, first.collector.state == "connected",
                      first.summary.workHours == 6.9, !first.collector.manualPaused else { throw TestError.failed }
                try await bridge.setPaused(true)
                let paused = try await bridge.dashboard()
                guard paused.collector.manualPaused else { throw TestError.failed }
                // The fixture rotates the session and access file after pause.
                try await bridge.setPaused(false)
                let resumed = try await bridge.dashboard()
                guard !resumed.collector.manualPaused else { throw TestError.failed }
            case "real-app":
                let initial = try await bridge.dashboard()
                guard initial.settings.trackingEnabled, !initial.collector.manualPaused else { throw TestError.failed }
                try await bridge.setPaused(true)
                try await bridge.setPaused(true)
                let paused = try await bridge.dashboard()
                guard paused.collector.manualPaused else { throw TestError.failed }
                try await bridge.setPaused(false)
                try await bridge.setPaused(false)
                let resumed = try await bridge.dashboard()
                guard !resumed.collector.manualPaused, resumed.settings.trackingEnabled else { throw TestError.failed }
            case "unauthorized":
                do {
                    _ = try await bridge.dashboard()
                    throw TestError.failed
                } catch ServiceBridge.BridgeError.unauthorized { }
            case "redirect":
                do {
                    _ = try await bridge.dashboard()
                    throw TestError.failed
                } catch ServiceBridge.BridgeError.unavailable { }
            case "enable":
                let initial = try await bridge.dashboard()
                guard !initial.settings.trackingEnabled, initial.canEnableTracking,
                      !initial.collector.manualPaused else { throw TestError.failed }
                try await bridge.enableTracking()
                let enabled = try await bridge.dashboard()
                guard enabled.settings.trackingEnabled, !enabled.collector.manualPaused else { throw TestError.failed }
            case "source-ready":
                let data = try await bridge.dashboard()
                guard !data.settings.trackingEnabled, data.canEnableTracking else { throw TestError.failed }
            case "source-missing":
                let data = try await bridge.dashboard()
                guard !data.settings.trackingEnabled, !data.canEnableTracking else { throw TestError.failed }
            default: throw TestError.failed
            }
            print("OK")
        } catch {
            // Do not print request headers, URLs, response bodies or credentials.
            fputs("Service bridge smoke test failed\n", stderr)
            exit(1)
        }
    }
    enum TestError: Error { case failed }
}
