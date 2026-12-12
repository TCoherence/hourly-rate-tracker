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
                guard first.summary.rateChange == -36,
                      let workChange = first.summary.workChange(from: first.settings.theoreticalDailyHours),
                      abs(workChange + 13.75) < 1e-8 else { throw TestError.failed }
                try checkWorkBaseline()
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
                guard !data.settings.trackingEnabled, !data.canEnableTracking,
                      data.summary.rateChange == 0,
                      data.summary.workChange(from: data.settings.theoreticalDailyHours) == nil else { throw TestError.failed }
            default: throw TestError.failed
            }
            print("OK")
        } catch {
            // Do not print request headers, URLs, response bodies or credentials.
            fputs("Service bridge smoke test failed\n", stderr)
            exit(1)
        }
    }

    static func checkWorkBaseline() throws {
        typealias Summary = ServiceBridge.Dashboard.Summary
        let recorded = Summary(actualRate: 80, theoreticalRate: 100, workHours: 9.4, deltaPercent: nil, periodDays: nil, petStage: "ready")
        guard let comparison = recorded.workChange(from: 8), abs(comparison - 17.5) < 1e-8,
              recorded.workChange(from: 9.4) == 0, recorded.workChange(from: 0) == nil,
              let rateChange = recorded.rateChange, abs(rateChange + 20) < 1e-8 else { throw TestError.failed }
        let paused = Summary.Day(status: "unknown", workTimeStatus: "paused")
        let confirmedZero = Summary(actualRate: nil, theoreticalRate: 100, workHours: 0, deltaPercent: nil, periodDays: [paused], petStage: nil)
        let info = ServiceBridge.Dashboard.Service(version: "1.2.3", revision: 2)
        precondition(info.matches("1.2.3") && !info.matches("1.2.4"))
        precondition(!ServiceBridge.Dashboard.Service(version: "1.2.3", revision: 1).matches("1.2.3"))
        guard confirmedZero.workChange(from: 8) == -100 else { throw TestError.failed }
    }

    enum TestError: Error { case failed }
}
