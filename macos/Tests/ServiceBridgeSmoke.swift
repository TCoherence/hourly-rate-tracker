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
                guard first.summary.rateChange == -36, let workChange = first.summary.workChange,
                      abs(workChange.percent + 25) < 1e-8, workChange.date == "2026-12-31" else { throw TestError.failed }
                try checkWeekendFallback()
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
                      data.summary.rateChange == 0, data.summary.workChange == nil else { throw TestError.failed }
            default: throw TestError.failed
            }
            print("OK")
        } catch {
            // Do not print request headers, URLs, response bodies or credentials.
            fputs("Service bridge smoke test failed\n", stderr)
            exit(1)
        }
    }

    static func checkWeekendFallback() throws {
        typealias Summary = ServiceBridge.Dashboard.Summary
        let thursday = Summary.Day(date: "2026-11-26", dayKind: "workday", workHours: 8, status: "partial", workTimeStatus: "known")
        let friday = Summary.Day(date: "2026-11-27", dayKind: "paid_holiday", workHours: 4, status: "partial", workTimeStatus: "known")
        let saturday = Summary.Day(date: "2026-11-28", dayKind: "off", workHours: 2, status: "partial", workTimeStatus: "known")
        let sunday = Summary.Day(date: "2026-11-29", dayKind: "off", workHours: 0, status: "unknown", workTimeStatus: "unknown")
        let monday = Summary.Day(date: "2026-11-30", dayKind: "workday", workHours: 10, status: "partial", workTimeStatus: "known")
        let recent = [friday, saturday, sunday, monday]
        let summary = Summary(actualRate: 80, theoreticalRate: 100, workHours: 10, deltaPercent: nil,
                              periodDays: [monday], recentDays: recent, yearDays: [thursday] + recent)
        guard let comparison = summary.workChange, comparison.date == thursday.date, comparison.percent == 25,
              let rateChange = summary.rateChange, abs(rateChange + 20) < 1e-8 else { throw TestError.failed }
        let withoutWorkdays = Summary(actualRate: 80, theoreticalRate: 100, workHours: 10, deltaPercent: -20,
                                      periodDays: [monday], recentDays: recent, yearDays: nil)
        guard withoutWorkdays.workChange == nil, withoutWorkdays.rateChange == -20 else { throw TestError.failed }
    }

    enum TestError: Error { case failed }
}
