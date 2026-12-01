import Foundation
import Darwin

/// Talks only to the existing authenticated loopback service. Tokens are never
/// written to logs or passed in a process command line.
final class ServiceBridge: NSObject, URLSessionTaskDelegate {
    struct DisplayPreferences: Decodable {
        let numbersHidden: Bool
        let timeHidden: Bool
        let language: String
        let languageInitialized: Bool
        let revision: Int
        let numbersRevision: Int
        let timeRevision: Int
        let epoch: String

        enum CodingKeys: String, CodingKey {
            case numbersHidden = "numbers_hidden", timeHidden = "time_hidden"
            case language, languageInitialized = "language_initialized", revision, epoch
            case numbersRevision = "numbers_revision", timeRevision = "time_revision"
        }
    }
    struct Access: Decodable {
        let port: Int
        let sessionToken: String
        let pairToken: String?

        enum CodingKeys: String, CodingKey {
            case port
            case sessionToken = "session_token"
            case pairToken = "pair_token"
        }

        var origin: String { "http://127.0.0.1:\(port)" }
    }

    struct Dashboard: Decodable {
        struct Settings: Decodable {
            let trackingEnabled: Bool
            let theoreticalDailyHours: Double
            let currency: String
            let provider: String?
            let serviceID: String?
            let statusScriptPath: String?

            enum CodingKeys: String, CodingKey {
                case trackingEnabled = "tracking_enabled"
                case theoreticalDailyHours = "theoretical_daily_hours"
                case currency
                case provider
                case serviceID = "service_id"
                case statusScriptPath = "status_script_path"
            }
        }
        struct Collector: Decodable {
            let state: String
            let manualPaused: Bool
            let nightPaused: Bool

            enum CodingKeys: String, CodingKey {
                case state
                case manualPaused = "manual_paused"
                case nightPaused = "night_paused"
            }
        }
        struct Summary: Decodable {
            struct Day: Decodable {
                let date: String
                let dayKind: String?
                let workHours: Double
                let status: String?
                let workTimeStatus: String?

                enum CodingKeys: String, CodingKey {
                    case date, status
                    case dayKind = "day_kind"
                    case workHours = "work_hours"
                    case workTimeStatus = "work_time_status"
                }

                var recordedWorkHours: Double? {
                    guard workHours > 0 || status == "observed" || status == "partial"
                            || workTimeStatus == "known" || workTimeStatus == "paused" else { return nil }
                    return workHours
                }
            }

            let actualRate: Double?
            let theoreticalRate: Double?
            let workHours: Double
            let deltaPercent: Double?
            let periodDays: [Day]?
            let recentDays: [Day]?
            let yearDays: [Day]?

            enum CodingKeys: String, CodingKey {
                case actualRate = "actual_rate"
                case theoreticalRate = "theoretical_rate"
                case workHours = "work_hours"
                case deltaPercent = "delta_percent"
                case periodDays = "period_days"
                case recentDays = "heatmap_recent_days"
                case yearDays = "days"
            }

            var rateChange: Double? {
                deltaPercent ?? Self.change(actualRate, from: theoreticalRate)
            }

            var workChange: (percent: Double, date: String)? {
                guard let today = periodDays?.last, let hours = today.recordedWorkHours else { return nil }
                // Both calendars contain consecutive dates in the configured
                // time zone. The recent calendar includes the previous year.
                let calendar = recentDays ?? yearDays ?? []
                if let index = calendar.firstIndex(where: { $0.date == today.date }), index > 0 {
                    let yesterday = calendar[index - 1]
                    if let percent = Self.change(hours, from: yesterday.recordedWorkHours) {
                        return (percent, yesterday.date)
                    }
                }
                func isRecordedWorkday(_ day: Day) -> Bool {
                    day.date < today.date && day.dayKind == "workday" && day.workHours.isFinite && day.workHours > 0
                }
                guard let previous = calendar.last(where: isRecordedWorkday) ?? yearDays?.last(where: isRecordedWorkday),
                      let percent = Self.change(hours, from: previous.workHours) else { return nil }
                return (percent, previous.date)
            }

            private static func change(_ value: Double?, from baseline: Double?) -> Double? {
                guard let value, value.isFinite, value >= 0,
                      let baseline, baseline.isFinite, baseline > 0 else { return nil }
                let change = (value / baseline - 1) * 100
                return change.isFinite ? change : nil
            }
        }
        struct VPNVerification: Decodable {
            let serviceID: String?
            let verified: Bool?
            enum CodingKeys: String, CodingKey {
                case serviceID = "service_id"
                case verified
            }
        }
        let settings: Settings
        let collector: Collector
        let summary: Summary
        let vpnVerification: VPNVerification?

        enum CodingKeys: String, CodingKey {
            case settings, collector, summary
            case vpnVerification = "vpn_verification"
        }

        /// Do not turn on a missing or incompletely verified source. The
        /// server remains authoritative and validates again on the POST.
        var canEnableTracking: Bool {
            switch settings.provider {
            case "script":
                guard let path = settings.statusScriptPath, path.hasPrefix("/"),
                      !path.contains("\0"), FileManager.default.isExecutableFile(atPath: path) else { return false }
                var info = stat()
                return stat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG
            case "system", "verified_system":
                guard let id = settings.serviceID, UUID(uuidString: id) != nil else { return false }
                if settings.provider == "verified_system" {
                    return vpnVerification?.verified == true && vpnVerification?.serviceID == id
                }
                return true
            case "cisco":
                return ["/opt/cisco/secureclient/bin/vpn", "/opt/cisco/anyconnect/bin/vpn"]
                    .contains { FileManager.default.isExecutableFile(atPath: $0) }
            default:
                return false
            }
        }
    }

    enum BridgeError: LocalizedError {
        case unavailable, invalidAccess, unauthorized, invalidResponse
        var errorDescription: String? {
            switch self {
            case .unavailable: return "本机服务暂不可用"
            case .invalidAccess: return "无法安全读取本机授权信息"
            case .unauthorized: return "本机服务授权已变化，请重试"
            case .invalidResponse: return "本机服务返回的数据不完整"
            }
        }
    }

    let directory: URL
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.connectionProxyDictionary = ["HTTPEnable": 0, "HTTPSEnable": 0, "SOCKSEnable": 0]
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 5
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }()

    init(directory: URL) {
        self.directory = directory.standardizedFileURL
        super.init()
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        // Never forward a local session header to a redirect destination.
        completionHandler(nil)
    }

    func readAccess() throws -> Access {
        let path = directory.appendingPathComponent("access.json").path
        let fd = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { throw BridgeError.unavailable }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFREG,
              info.st_uid == getuid(), (info.st_mode & 0o077) == 0,
              info.st_size > 0, info.st_size <= 65_536 else {
            throw BridgeError.invalidAccess
        }
        var bytes = [UInt8](repeating: 0, count: Int(info.st_size))
        let length = bytes.count
        var offset = 0
        while offset < length {
            let amount = bytes.withUnsafeMutableBytes { ptr in
                read(fd, ptr.baseAddress!.advanced(by: offset), length - offset)
            }
            guard amount > 0 else { throw BridgeError.invalidAccess }
            offset += amount
        }
        let access = try JSONDecoder().decode(Access.self, from: Data(bytes))
        guard (1...65_535).contains(access.port), !access.sessionToken.isEmpty else {
            throw BridgeError.invalidAccess
        }
        return access
    }

    private func request(_ path: String, access: Access, method: String = "GET", body: Data? = nil,
                         csrf: String? = nil) async throws -> Data {
        guard path.hasPrefix("/api/"), let url = URL(string: access.origin + path) else {
            throw BridgeError.invalidResponse
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = path.hasPrefix("/api/display-preferences") ? 1.2 : 5
        request.httpMethod = method
        request.setValue(access.sessionToken, forHTTPHeaderField: "X-Session-Token")
        if method == "POST" {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(access.origin, forHTTPHeaderField: "Origin")
            request.setValue(csrf, forHTTPHeaderField: "X-CSRF-Token")
            request.httpBody = body
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw BridgeError.invalidResponse }
        guard http.statusCode != 401 && http.statusCode != 403 else { throw BridgeError.unauthorized }
        guard (200..<300).contains(http.statusCode) else { throw BridgeError.unavailable }
        return data
    }

    func dashboard() async throws -> Dashboard {
        let access = try readAccess()
        let data = try await request("/api/dashboard?period=today", access: access)
        return try JSONDecoder().decode(Dashboard.self, from: data)
    }

    func displayPreferences() async throws -> DisplayPreferences {
        let access = try readAccess()
        let data = try await request("/api/display-preferences", access: access)
        return try JSONDecoder().decode(DisplayPreferences.self, from: data)
    }

    func setDisplayPreferences(numbersHidden: Bool? = nil, timeHidden: Bool? = nil,
                               language: String? = nil, expectedEpoch: String,
                               expectedNumbersRevision: Int? = nil, expectedTimeRevision: Int? = nil) async throws -> DisplayPreferences {
        let access = try readAccess()
        let sessionData = try await request("/api/session", access: access)
        struct Session: Decodable { let csrf_token: String }
        let csrf = try JSONDecoder().decode(Session.self, from: sessionData).csrf_token
        guard !csrf.isEmpty else { throw BridgeError.invalidResponse }
        var values: [String: Any] = [:]
        if let numbersHidden { values["numbers_hidden"] = numbersHidden }
        if let timeHidden { values["time_hidden"] = timeHidden }
        if let language { values["language"] = language }
        guard !values.isEmpty else { throw BridgeError.invalidResponse }
        values["expected_epoch"] = expectedEpoch
        if let expectedNumbersRevision { values["expected_numbers_revision"] = expectedNumbersRevision }
        if let expectedTimeRevision { values["expected_time_revision"] = expectedTimeRevision }
        let body = try JSONSerialization.data(withJSONObject: values)
        let data = try await request("/api/display-preferences", access: access, method: "POST", body: body, csrf: csrf)
        return try JSONDecoder().decode(DisplayPreferences.self, from: data)
    }

    func setPaused(_ paused: Bool) async throws {
        let access = try readAccess()
        let sessionData = try await request("/api/session", access: access)
        struct Session: Decodable { let csrf_token: String }
        let csrf = try JSONDecoder().decode(Session.self, from: sessionData).csrf_token
        guard !csrf.isEmpty else { throw BridgeError.invalidResponse }
        let body = try JSONSerialization.data(withJSONObject: ["paused": paused])
        _ = try await request("/api/manual-pause", access: access, method: "POST", body: body, csrf: csrf)
    }

    func enableTracking() async throws {
        let access = try readAccess()
        let sessionData = try await request("/api/session", access: access)
        struct Session: Decodable { let csrf_token: String }
        let csrf = try JSONDecoder().decode(Session.self, from: sessionData).csrf_token
        guard !csrf.isEmpty else { throw BridgeError.invalidResponse }
        // A partial patch preserves salary, calendar, manual pauses and every
        // other independently editable setting; the server validates the source.
        let body = try JSONSerialization.data(withJSONObject: ["tracking_enabled": true])
        _ = try await request("/api/settings", access: access, method: "POST", body: body, csrf: csrf)
    }

    func dashboardURL() throws -> URL {
        let access = try readAccess()
        guard var components = URLComponents(string: access.origin + "/?period=today") else {
            throw BridgeError.invalidResponse
        }
        // The fragment never reaches the server or an external browser. The
        // dashboard removes it immediately after acquiring the session.
        let pair = access.pairToken.map { "&pair=" + $0 } ?? ""
        components.fragment = "access=" + access.sessionToken + pair
        guard let url = components.url else { throw BridgeError.invalidResponse }
        return url
    }
}
