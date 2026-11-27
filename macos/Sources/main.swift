import AppKit
import Foundation
import WebKit

private let usesChinese = Locale.preferredLanguages.first?.lowercased().hasPrefix("zh") ?? false
private func L(_ chinese: String, _ english: String) -> String { usesChinese ? chinese : english }

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    private let model = FloatingPetModel()
    private var uiLock: AppInstanceLock?
    private var pet: FloatingPetWindowController!
    private var client: ServiceBridge?
    private var dashboardWindow: NSWindow?
    private var webView: WKWebView?
    private var statusItem: NSStatusItem?
    private var pauseItem: NSMenuItem?
    private var stateItem: NSMenuItem?
    private var browserGrantItem: NSMenuItem?
    private var refreshTimer: Timer?
    private var refreshActive = false
    private var refreshPending = false
    private var starting = false
    private var grantCheckActive = false
    private var pendingSettingsOpen = false
    private var generation = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        do {
            uiLock = try AppInstanceLock()
        } catch let error as NSError {
            if error.domain == "AppInstanceLock" && error.code == 4 {
                let identifier = Bundle.main.bundleIdentifier ?? "org.hourlyrate.local.preview"
                DistributedNotificationCenter.default().post(name: Notification.Name(identifier + ".show-floating"),
                                                             object: nil, userInfo: nil)
            } else {
                let alert = NSAlert()
                alert.messageText = L("无法确认浮窗是否已运行", "Cannot verify whether the floating app is already running")
                alert.informativeText = L("请检查本机临时目录权限后重试。", "Check temporary-directory permissions and try again.")
                alert.runModal()
            }
            NSApp.terminate(nil)
            return
        }
        NSApp.setActivationPolicy(.accessory)
        pet = FloatingPetWindowController(model: model)
        if let uiLock {
            DistributedNotificationCenter.default().addObserver(self, selector: #selector(showExistingPet(_:)),
                                                                name: uiLock.notification, object: nil)
        }
        model.onTogglePause = { [weak self] in self?.togglePause() }
        model.onEnableTracking = { [weak self] in self?.enableTracking() }
        model.onOpenSettings = { [weak self] in self?.openTrackingSettings() }
        model.onOpenDashboard = { [weak self] in self?.openDashboard() }
        model.onHide = { [weak self] in self?.pet.close() }
        installMenu()
        pet.showWindow(nil)
        startOrReconnect(openDashboardAfter: true)
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        refreshTimer?.invalidate()
        DistributedNotificationCenter.default().removeObserver(self)
        // The service may also be used by a browser or login item. Do not stop it.
    }

    private func installMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "clock", accessibilityDescription: L("工作占用", "Work Time"))
        let menu = NSMenu()
        let state = NSMenuItem(title: L("正在连接本机服务…", "Connecting to local service…"), action: nil, keyEquivalent: "")
        state.isEnabled = false
        menu.addItem(state)
        menu.addItem(.separator())
        addMenu(menu, L("打开仪表盘", "Open Dashboard"), #selector(openDashboardAction), "")
        let grant = addMenu(menu, L("检查仪表盘授权中…", "Checking dashboard authorization…"), #selector(reauthorizeDashboardAction), "")
        grant.isEnabled = false
        browserGrantItem = grant
        addMenu(menu, L("显示浮窗", "Show Floating Pet"), #selector(showPetAction), "")
        let pause = addMenu(menu, L("暂停计时", "Pause Tracking"), #selector(togglePauseAction), "")
        pause.isEnabled = false
        addMenu(menu, L("重新连接", "Reconnect"), #selector(reconnectAction), "")
        menu.addItem(.separator())
        addMenu(menu, L("退出浮窗应用", "Quit Floating App"), #selector(quitAction), "q")
        item.menu = menu
        statusItem = item
        pauseItem = pause
        stateItem = state
    }

    @discardableResult
    private func addMenu(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
        return item
    }

    @objc private func openDashboardAction() { openDashboard() }
    @objc private func showPetAction() { pet.showWindow(nil) }
    @objc private func showExistingPet(_ notification: Notification) { pet.showWindow(nil) }
    @objc private func togglePauseAction() {
        if model.status == .disabled {
            model.canEnableTracking ? enableTracking() : openTrackingSettings()
        } else { togglePause() }
    }
    @objc private func reconnectAction() { startOrReconnect(openDashboardAfter: false) }
    @objc private func quitAction() { NSApp.terminate(nil) }
    @objc private func reauthorizeDashboardAction() {
        guard let client, let view = webView else { openDashboard(); return }
        let alert = NSAlert()
        alert.messageText = L("重新授权会刷新仪表盘", "Reauthorizing refreshes the dashboard")
        alert.informativeText = L("未保存的修改可能丢失。请先保存需要保留的草稿。", "Unsaved changes may be lost. Save any drafts you need first.")
        alert.addButton(withTitle: L("重新授权", "Reauthorize"))
        alert.addButton(withTitle: L("取消", "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn, let url = try? client.dashboardURL() else { return }
        browserGrantItem?.title = L("检查仪表盘授权中…", "Checking dashboard authorization…")
        browserGrantItem?.isEnabled = false
        view.load(URLRequest(url: url))
    }

    private func clear(_ message: String) {
        model.status = .unknown
        model.canEnableTracking = false
        model.actualRate = nil
        model.theoreticalRate = nil
        model.workHours = nil
        model.standardHours = nil
        model.isBusy = false
        pauseItem?.isEnabled = false
        stateItem?.title = message
    }

    private func startOrReconnect(openDashboardAfter: Bool) {
        guard !starting, !model.isBusy else { return }
        starting = true
        generation += 1
        client = nil
        clear(L("正在连接本机服务…", "Connecting to local service…"))
        Task {
            do {
                let directory = try await Task.detached { try ServiceLauncher.start() }.value
                self.client = ServiceBridge(directory: directory)
                self.starting = false
                self.refresh()
                if openDashboardAfter { self.openDashboard() }
            } catch {
                self.client = nil
                self.starting = false
                self.clear(L("无法连接本机服务，请检查应用日志", "Could not connect to the local service; check the logs"))
            }
        }
    }

    private func refresh() {
        guard let client, !starting, !model.isBusy else { return }
        if refreshActive { refreshPending = true; return }
        refreshActive = true
        let requestGeneration = generation
        Task {
            defer {
                self.refreshActive = false
                if self.refreshPending {
                    self.refreshPending = false
                    self.refresh()
                }
            }
            do {
                let data = try await client.dashboard()
                guard requestGeneration == self.generation else { return }
                self.apply(data)
            } catch {
                guard requestGeneration == self.generation else { return }
                self.clear(L("连接异常 · 可在菜单中重新连接", "Connection lost · reconnect from the menu"))
            }
        }
    }

    private func apply(_ data: ServiceBridge.Dashboard) {
        let settings = data.settings
        let collector = data.collector
        model.isTrackingEnabled = settings.trackingEnabled
        model.canEnableTracking = data.canEnableTracking
        if let port = webView?.url?.port, let access = try? client?.readAccess(), port != access.port {
            browserGrantItem?.title = L("服务地址已变 · 重新授权仪表盘…", "Service address changed · reauthorize dashboard…")
            browserGrantItem?.isEnabled = true
        }
        if collector.manualPaused {
            model.status = .paused
            stateItem?.title = settings.trackingEnabled ? L("已手动暂停", "Manually paused") : L("已暂停；VPN 计时未启用", "Paused; VPN tracking disabled")
        } else if !settings.trackingEnabled {
            model.status = .disabled
            stateItem?.title = L("VPN 计时尚未启用", "VPN tracking disabled")
        } else if collector.nightPaused {
            model.status = .nightPaused
            stateItem?.title = L("夜间规则暂停中", "Paused by nighttime rule")
        } else if collector.state == "connected" {
            model.status = .recording
            stateItem?.title = L("正在记录工时", "Recording work time")
        } else if collector.state == "disconnected" {
            model.status = .disconnected
            stateItem?.title = L("VPN 未连接", "VPN disconnected")
        } else {
            clear(L("VPN 状态未知", "VPN status unknown"))
            return
        }
        func rate(_ value: Double?) -> String? {
            guard let value, value.isFinite else { return nil }
            return "\(settings.currency) \(String(format: "%.2f", value)) \(L("/ 小时", "/ hr"))"
        }
        model.actualRate = rate(data.summary.actualRate)
        model.theoreticalRate = rate(data.summary.theoreticalRate)
        model.workHours = data.summary.workHours.isFinite ? String(format: "%.1f", data.summary.workHours) + L(" 小时", " h") : nil
        model.standardHours = settings.theoreticalDailyHours.isFinite ? String(format: "%.1f", settings.theoreticalDailyHours) + L(" 小时", " h") : nil
        model.isBusy = false
        if collector.manualPaused {
            pauseItem?.title = settings.trackingEnabled ? L("恢复计时", "Resume Tracking") : L("结束暂停", "End Pause")
        } else if !settings.trackingEnabled {
            pauseItem?.title = data.canEnableTracking ? L("开启计时", "Start Tracking") : L("设置计时…", "Set Up Tracking…")
        } else {
            pauseItem?.title = L("暂停计时", "Pause Tracking")
        }
        pauseItem?.isEnabled = true
        checkBrowserGrant()
    }

    private func togglePause() {
        guard let client, !model.isBusy else { return }
        switch model.status {
        case .unknown, .disabled: return
        default: break
        }
        let shouldPause = model.status != .paused
        generation += 1
        let requestGeneration = generation
        model.isBusy = true
        pauseItem?.isEnabled = false
        Task {
            do {
                try await client.setPaused(shouldPause)
                let confirmed = try await client.dashboard()
                guard requestGeneration == self.generation else { return }
                guard confirmed.collector.manualPaused == shouldPause else {
                    self.clear(L("未能确认计时状态 · 请重新连接", "Could not confirm tracking state · reconnect"))
                    return
                }
                self.apply(confirmed)
            } catch {
                guard requestGeneration == self.generation else { return }
                self.clear(L("操作未完成 · 可在菜单中重新连接", "Action incomplete · reconnect from the menu"))
            }
        }
    }

    private func enableTracking() {
        guard let client, !model.isBusy, model.status == .disabled, model.canEnableTracking else { return }
        generation += 1
        let requestGeneration = generation
        model.isBusy = true
        pauseItem?.isEnabled = false
        Task {
            do {
                // Recheck the user's current configuration before changing a
                // single field. A manual pause is never implicitly cleared.
                let current = try await client.dashboard()
                guard requestGeneration == self.generation else { return }
                guard !current.settings.trackingEnabled, !current.collector.manualPaused,
                      current.canEnableTracking else {
                    self.apply(current)
                    return
                }
                try await client.enableTracking()
                let confirmed = try await client.dashboard()
                guard requestGeneration == self.generation else { return }
                guard confirmed.settings.trackingEnabled else {
                    self.clear(L("未能确认计时已开启 · 请重新连接", "Could not confirm tracking started · reconnect"))
                    return
                }
                self.apply(confirmed)
            } catch {
                guard requestGeneration == self.generation else { return }
                self.clear(L("未能开启计时 · 请检查设置", "Could not start tracking · check settings"))
            }
        }
    }

    private func openTrackingSettings() {
        pendingSettingsOpen = true
        openDashboard()
        if let webView, !webView.isLoading { attemptOpenSettings(webView) }
    }

    private func attemptOpenSettings(_ view: WKWebView) {
        guard pendingSettingsOpen, view === webView else { return }
        pendingSettingsOpen = false
        let script = """
        for (let i = 0; i < 25; i++) {
          const settings = document.getElementById('settings-dialog');
          if (settings && settings.open) return 'opened';
          const history = document.getElementById('manual-dialog');
          if (history && history.open) return 'history';
          const button = document.getElementById('open-settings');
          if (!button) return 'unavailable';
          button.click();
          if (settings && settings.open) return 'opened';
          await new Promise(resolve => setTimeout(resolve, 200));
        }
        return 'unavailable';
        """
        view.callAsyncJavaScript(script, arguments: [:], in: nil, in: .page) { result in
            let value: String?
            if case .success(let output) = result { value = output as? String } else { value = nil }
            guard value != "opened" else { return }
            let alert = NSAlert()
            alert.messageText = L("请打开计时设置", "Open tracking settings")
            alert.informativeText = value == "history"
                ? L("请先保存或关闭工作历史，再点击仪表盘右上角的设置。", "Save or close Work History, then choose Settings in the dashboard.")
                : L("请在仪表盘右上角点击设置并配置 VPN 来源。", "Choose Settings in the dashboard and configure a VPN source.")
            alert.addButton(withTitle: L("确定", "OK"))
            alert.runModal()
        }
    }

    private func openDashboard() {
        guard let client else {
            startOrReconnect(openDashboardAfter: true)
            return
        }
        // Reopening an existing window must never discard a user's draft.
        if let window = dashboardWindow {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        do {
            let url = try client.dashboardURL()
            if webView == nil {
                let configuration = WKWebViewConfiguration()
                if ProcessInfo.processInfo.environment["HOURLY_RATE_PREVIEW_ISOLATED"] == "1" {
                    configuration.websiteDataStore = .nonPersistent()
                }
                let privacyBootstrap = """
                (() => {
                  try {
                    const current = localStorage.getItem('hourly-privacy-v2');
                    const legacy = localStorage.getItem('hourly-privacy-hidden');
                    if (current === null && legacy === null) {
                      localStorage.setItem('hourly-privacy-v2', JSON.stringify({numbers:true,time:true}));
                    }
                  } catch (_) {
                    const target = new URL(location.href); target.searchParams.set('privacy', '1');
                    try { history.replaceState(null, '', target.pathname + target.search + target.hash); }
                    catch (_) { if (new URL(location.href).searchParams.get('privacy') !== '1') location.replace(target.href); }
                  }
                })();
                """
                configuration.userContentController.addUserScript(WKUserScript(source: privacyBootstrap,
                    injectionTime: .atDocumentStart, forMainFrameOnly: true))
                let view = WKWebView(frame: .zero, configuration: configuration)
                view.navigationDelegate = self
                view.uiDelegate = self
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 780),
                                      styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                      backing: .buffered, defer: false)
                window.title = L("工作占用", "Work Time")
                window.contentView = view
                window.center()
                window.isReleasedWhenClosed = false
                webView = view
                dashboardWindow = window
            }
            webView?.load(URLRequest(url: url))
            dashboardWindow?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } catch {
            clear(L("无法打开仪表盘 · 可在菜单中重新连接", "Could not open dashboard · reconnect from the menu"))
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url, let access = try? client?.readAccess() else {
            decisionHandler(.cancel)
            return
        }
        let local = url.scheme == "http" && url.host == "127.0.0.1" && url.port == access.port
        let localBlob = url.scheme == "blob" && url.absoluteString.hasPrefix("blob:" + access.origin + "/")
        guard local || (localBlob && navigationAction.shouldPerformDownload) else {
            decisionHandler(.cancel)
            return
        }
        decisionHandler(navigationAction.shouldPerformDownload ? .download : .allow)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        guard let url = navigationResponse.response.url, let access = try? client?.readAccess() else {
            decisionHandler(.cancel)
            return
        }
        let local = url.scheme == "http" && url.host == "127.0.0.1" && url.port == access.port
        let localBlob = url.scheme == "blob" && url.absoluteString.hasPrefix("blob:" + access.origin + "/")
        guard local || localBlob else { decisionHandler(.cancel); return }
        let response = navigationResponse.response as? HTTPURLResponse
        let attachment = response?.value(forHTTPHeaderField: "Content-Disposition")?.lowercased().contains("attachment") == true
        decisionHandler(attachment || !navigationResponse.canShowMIMEType ? .download : .allow)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                  suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = URL(fileURLWithPath: suggestedFilename).lastPathComponent
        panel.begin { result in completionHandler(result == .OK ? panel.url : nil) }
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        guard frame.isMainFrame else { completionHandler(nil); return }
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.begin { result in completionHandler(result == .OK ? panel.urls : nil) }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // A concurrent browser can consume the one-time pairing token first.
        // Do not reload a possibly edited form: report the failure and offer an
        // explicit reauthorization action instead. Never return the token to Swift.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.checkBrowserGrant() }
        attemptOpenSettings(webView)
    }

    private func checkBrowserGrant() {
        guard !grantCheckActive, let webView, let access = try? client?.readAccess(),
              webView.url?.host == "127.0.0.1", webView.url?.port == access.port else { return }
        grantCheckActive = true
        let checkedGeneration = generation
        let checkedPort = access.port
        let check = """
        try {
          const a = JSON.parse(localStorage.getItem('hourly-browser-auth-v1') || 'null');
          if (!(a && typeof a.token === 'string' && Number.isFinite(a.expires_at) && a.expires_at * 1000 > Date.now())) return false;
          const result = await fetch('/api/session', {credentials:'omit', cache:'no-store', headers:{'X-Browser-Token':a.token}});
          return result.ok;
        } catch (_) { return false; }
        """
        webView.callAsyncJavaScript(check, arguments: [:], in: nil, in: .page) { [weak self] result in
            guard let self else { return }
            self.grantCheckActive = false
            guard checkedGeneration == self.generation, self.webView?.url?.port == checkedPort,
                  (try? self.client?.readAccess())?.port == checkedPort else { return }
            let valid: Bool
            if case .success(let value) = result { valid = (value as? Bool) == true } else { valid = false }
            self.browserGrantItem?.title = valid ? L("仪表盘授权已记住", "Dashboard authorized") : L("重新授权仪表盘…", "Reauthorize dashboard…")
            self.browserGrantItem?.isEnabled = !valid
        }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        guard frame.isMainFrame else { completionHandler(false); return }
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: L("确定", "OK"))
        alert.addButton(withTitle: L("取消", "Cancel"))
        completionHandler(alert.runModal() == .alertFirstButtonReturn)
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        guard frame.isMainFrame else { completionHandler(); return }
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: L("确定", "OK"))
        alert.runModal()
        completionHandler()
    }
}

MainActor.assumeIsolated {
    let application = NSApplication.shared
    let delegate = AppDelegate()
    application.delegate = delegate
    application.run()
}
