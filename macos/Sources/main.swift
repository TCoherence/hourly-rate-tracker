import AppKit
import Foundation
import SwiftUI
import WebKit

private func L(_ chinese: String, _ english: String) -> String { PetLanguage.isChinese ? chinese : english }
private var productName: String { L("小驴想下班", "Donkey Hours") }

/// A compact template image stays legible on both light and dark menu bars.
/// Its outlined ears and muzzle echo the floating donkey; a small mark signals
/// the broad state without exposing salary or working hours.
enum MenuBarVisual {
    static func icon(for status: PetTrackingStatus) -> NSImage {
        let image = NSImage(size: NSSize(width: 22, height: 18), flipped: false) { _ in
            NSColor.black.setStroke()
            NSColor.black.setFill()
            let outline = NSBezierPath()
            outline.lineWidth = 1.35
            outline.lineCapStyle = .round
            outline.lineJoinStyle = .round
            // Ears and head, simplified from the existing mascot artwork.
            outline.move(to: NSPoint(x: 5.7, y: 10))
            outline.curve(to: NSPoint(x: 5.5, y: 16.2), controlPoint1: NSPoint(x: 4.5, y: 13), controlPoint2: NSPoint(x: 4.7, y: 15.6))
            outline.curve(to: NSPoint(x: 8.5, y: 11.3), controlPoint1: NSPoint(x: 6.5, y: 16.5), controlPoint2: NSPoint(x: 8, y: 13.4))
            outline.move(to: NSPoint(x: 9.7, y: 11.3))
            outline.curve(to: NSPoint(x: 12.3, y: 16.2), controlPoint1: NSPoint(x: 10.1, y: 13.5), controlPoint2: NSPoint(x: 11.2, y: 16.3))
            outline.curve(to: NSPoint(x: 12.4, y: 10), controlPoint1: NSPoint(x: 13.2, y: 15.7), controlPoint2: NSPoint(x: 13.5, y: 12.6))
            outline.appendOval(in: NSRect(x: 3.2, y: 2, width: 12, height: 10))
            outline.appendOval(in: NSRect(x: 7.1, y: 3.1, width: 6, height: 4.1))
            outline.stroke()
            NSBezierPath(ovalIn: NSRect(x: 5.9, y: 8, width: 1.3, height: 1.3)).fill()
            NSBezierPath(ovalIn: NSRect(x: 11.1, y: 8, width: 1.3, height: 1.3)).fill()
            let mark = NSBezierPath()
            mark.lineWidth = 1.25
            mark.lineCapStyle = .round
            switch status {
            case .recording:
                NSBezierPath(ovalIn: NSRect(x: 17, y: 3.2, width: 3.2, height: 3.2)).fill()
            case .paused, .nightPaused:
                mark.move(to: NSPoint(x: 17.5, y: 3.4)); mark.line(to: NSPoint(x: 17.5, y: 6.5))
                mark.move(to: NSPoint(x: 19.5, y: 3.4)); mark.line(to: NSPoint(x: 19.5, y: 6.5)); mark.stroke()
            case .disconnected, .disabled:
                mark.move(to: NSPoint(x: 17.2, y: 4.9)); mark.line(to: NSPoint(x: 20, y: 4.9)); mark.stroke()
            case .unknown:
                mark.move(to: NSPoint(x: 17.4, y: 3.6)); mark.line(to: NSPoint(x: 19.8, y: 6))
                mark.move(to: NSPoint(x: 17.4, y: 6)); mark.line(to: NSPoint(x: 19.8, y: 3.6)); mark.stroke()
            }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = L("工作小驴", "Work donkey")
        return image
    }
}

private struct PetHiddenHint: View {
    static let size = NSSize(width: 342, height: 134)
    let restore: () -> Void
    let dismiss: () -> Void
    var skin: PetSkin?
    @Environment(\.colorScheme) private var colorScheme

    private let coral = Color(red: 0.95, green: 0.56, blue: 0.49)
    private var surface: Color {
        colorScheme == .dark ? Color(red: 0.19, green: 0.14, blue: 0.12) : Color(red: 1, green: 0.96, blue: 0.93)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14)
        HStack(spacing: 12) {
            PetSkinArtwork(pose: .packed, skin: skin)
                .frame(width: 82, height: 48)
                .frame(width: 90, height: 92)
                .background(coral.opacity(0.18), in: RoundedRectangle(cornerRadius: 12))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(L("桌宠躲起来了", "Your pet is tucked away"))
                    .font(.system(size: 15, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                Text(L("也可以从菜单栏的小驴图标找回。", "Find it again from the donkey icon in the menu bar."))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: restore) {
                    Label(L("显示浮窗", "Show Floating Pet"), systemImage: "arrow.uturn.backward")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color(red: 0.17, green: 0.10, blue: 0.08))
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(coral, in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("floating.restoreFromHint")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, 14)
        }
        .padding(.horizontal, 14)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(surface, in: shape)
        .overlay(shape.strokeBorder(coral.opacity(0.5)).allowsHitTesting(false))
        .overlay(alignment: .topTrailing) {
            Button(action: dismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 24, height: 24)
                    .background(.primary.opacity(0.08), in: Circle())
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("关闭提示", "Dismiss tip"))
            .padding(8)
        }
    }
}

private final class PetHiddenHintHost: NSHostingView<PetHiddenHint> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    private let model = FloatingPetModel()
    private var uiLock: AppInstanceLock?
    private var pet: FloatingPetWindowController!
    private var client: ServiceBridge?
    private var dashboardWindow: NSWindow?
    private var webView: WKWebView?
    private var statusItem: NSStatusItem?
    private var pauseItem: NSMenuItem?
    private var stateItem: NSMenuItem?
    private var petVisibilityItem: NSMenuItem?
    private var hideHint: NSPopover?
    private var hideFallback: NSPanel?
    private var hideHintDismissal: Task<Void, Never>?
    private var browserGrantItem: NSMenuItem?
    private var refreshTimer: Timer?
    private var displayTimer: Timer?
    private var displayReadActive = false
    private var displayEpoch: String?
    private var displayReadGeneration = 0
    private var displayRevision = -1
    private var numberRevision = 0, timeRevision = 0
    private var pendingNumberHides = 0, pendingTimeHides = 0
    private struct PrivacyChange {
        let numbers: Bool?, hours: Bool?, epoch: String, numberRevision: Int, timeRevision: Int
    }
    private var privacyQueue: [PrivacyChange] = []
    private var retiredDisplayEpochs = Set<String>()
    private var refreshActive = false
    private var refreshPending = false
    private var lastDashboard: ServiceBridge.Dashboard?
    private var starting = false
    private var grantCheckActive = false
    private var pendingDashboardPanel: String?
    private var requestedPet: ServiceBridge.Appearance.Pet?
    private var petMotion: ServiceBridge.Appearance.Motion?
    private var serviceWarning: NSMenuItem?
    private var artworkRetryAfter: Date?
    private var petArtworkTask: Task<Void, Never>?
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
        model.onHide = { [weak self] in self?.hidePet() }
        model.onPrivacyChange = { [weak self] numbers, hours in self?.changePrivacy(numbers: numbers, hours: hours) }
        installMenu()
        NotificationCenter.default.addObserver(self, selector: #selector(systemLocaleChanged),
                                               name: NSLocale.currentLocaleDidChangeNotification, object: nil)
        showPet()
        startOrReconnect(openDashboardAfter: true)
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        displayTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshDisplayPreferences() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        refreshTimer?.invalidate()
        displayTimer?.invalidate()
        DistributedNotificationCenter.default().removeObserver(self)
        NotificationCenter.default.removeObserver(self)
        // The service may also be used by a browser or login item. Do not stop it.
    }

    private func installMenu() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = MenuBarVisual.icon(for: .unknown)
        item.button?.toolTip = productName + L(" · 正在连接", " · Connecting")
        let menu = NSMenu()
        menu.delegate = self
        let state = NSMenuItem(title: L("正在连接本机服务…", "Connecting to local service…"), action: nil, keyEquivalent: "")
        state.isEnabled = false
        menu.addItem(state)
        serviceWarning = addMenu(menu, "", #selector(explainServiceUpdate), "")
        serviceWarning?.isHidden = true
        menu.addItem(.separator())
        addMenu(menu, L("打开仪表盘", "Open Dashboard"), #selector(openDashboardAction), "")
        addMenu(menu, L("设置…", "Settings…"), #selector(openSettingsAction), ",")
        addMenu(menu, L("外观…", "Appearance…"), #selector(openAppearanceAction), "")
        let grant = addMenu(menu, L("检查仪表盘授权中…", "Checking dashboard authorization…"), #selector(reauthorizeDashboardAction), "")
        grant.isEnabled = false
        browserGrantItem = grant
        petVisibilityItem = addMenu(menu, L("显示浮窗", "Show Floating Pet"), #selector(togglePetAction), "")
        let edgeHide = addMenu(menu, L("靠边自动隐藏", "Auto-hide at Screen Edge"), #selector(toggleEdgeHideAction), "")
        edgeHide.state = pet.edgeAutoHide ? .on : .off
        let pause = addMenu(menu, L("暂停计时", "Pause Tracking"), #selector(togglePauseAction), "")
        pause.isEnabled = false
        addMenu(menu, L("重新连接", "Reconnect"), #selector(reconnectAction), "")
        menu.addItem(.separator())
        addMenu(menu, L("退出浮窗（不停止后台）", "Quit Floating App (keep service)"), #selector(quitAction), "q")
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

    @objc private func explainServiceUpdate() {
        guard !starting, !model.isBusy, serviceWarning?.isHidden == false else { return }
        let alert = NSAlert()
        alert.messageText = L("浮窗与后台版本不匹配", "The floating app and service versions don’t match")
        alert.informativeText = L("请先保存各窗口的编辑。切换到此 App 自带的后台会短暂中断计时，刷新仪表盘并丢弃未保存的草稿。其他浏览器窗口请手动刷新。",
                                  "Save edits in all windows first. Switching to the bundled service briefly interrupts tracking and reloads this dashboard, discarding unsaved drafts. Reload other browser tabs manually.")
        alert.addButton(withTitle: L("取消", "Cancel"))
        alert.addButton(withTitle: L("切换并刷新", "Switch and reload"))
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        startOrReconnect(openDashboardAfter: true, restartIfIncompatible: true)
    }

    /// Called for every authenticated preference response, including changes
    /// made by another browser. Avoid rebuilding the window or losing drafts.
    func applyLanguagePreference(_ value: String) {
        let previous = PetLanguage.preference
        guard PetLanguage.setPreference(value), previous != value else { return }
        refreshLanguagePresentation()
    }

    private func refreshLanguagePresentation() {
        model.languageRevision &+= 1
        for item in statusItem?.menu?.items ?? [] {
            switch item.action {
            case #selector(openDashboardAction): item.title = L("打开仪表盘", "Open Dashboard")
            case #selector(openSettingsAction): item.title = L("设置…", "Settings…")
            case #selector(openAppearanceAction): item.title = L("外观…", "Appearance…")
            case #selector(toggleEdgeHideAction): item.title = L("靠边自动隐藏", "Auto-hide at Screen Edge")
            case #selector(reconnectAction): item.title = L("重新连接", "Reconnect")
            case #selector(quitAction): item.title = L("退出浮窗（不停止后台）", "Quit Floating App (keep service)")
            default: break
            }
        }
        updatePetVisibilityItem()
        webView?.window?.title = productName
        // Re-render the last authenticated snapshot immediately; do not wait
        // for the slower dashboard poll or reload a possibly edited page.
        if let lastDashboard, !model.isBusy { apply(lastDashboard) }
        else { refresh() }
    }

    @objc private func systemLocaleChanged() {
        if PetLanguage.preference == "system" { refreshLanguagePresentation() }
    }

    @objc private func openDashboardAction() { openDashboard() }
    @objc private func openSettingsAction() { openTrackingSettings() }
    @objc private func openAppearanceAction() { openDashboardPanel("appearance") }

    func menuWillOpen(_ menu: NSMenu) { updatePetVisibilityItem() }

    private func updatePetVisibilityItem() {
        petVisibilityItem?.title = pet.window?.isVisible == true && !pet.isTucked
            ? L("隐藏浮窗", "Hide Floating Pet") : L("显示浮窗", "Show Floating Pet")
    }

    private func showPet() {
        dismissHideHint()
        pet.showWindow(nil)
        updatePetVisibilityItem()
    }

    private func hidePet() {
        let visibleFrame = pet.window?.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
        pet.close()
        updatePetVisibilityItem()
        // A menu action runs while the menu is still tracking. Defer the hint
        // until it closes, or the closing click can immediately dismiss it.
        DispatchQueue.main.async { [weak self] in self?.showHideHintIfNeeded(visibleFrame: visibleFrame) }
    }

    private func dismissHideHint() {
        hideHintDismissal?.cancel()
        hideHintDismissal = nil
        hideHint?.close()
        hideFallback?.close()
        hideHint = nil
        hideFallback = nil
    }

    private func showHideHintIfNeeded(visibleFrame: NSRect?) {
        let key = "hourly.menuBar.hideHintShown.v2"
        guard pet.window?.isVisible == false, !UserDefaults.standard.bool(forKey: key) else { return }
        let content = PetHiddenHint(restore: { [weak self] in self?.showPet() },
                                    dismiss: { [weak self] in self?.dismissHideHint() }, skin: model.skin)
        let size = PetHiddenHint.size
        let popoverShown: Bool
        if let button = statusItem?.button, button.window?.isVisible == true {
            let controller = NSViewController()
            controller.view = PetHiddenHintHost(rootView: content)
            let popover = NSPopover()
            popover.contentViewController = controller
            popover.contentSize = size
            popover.behavior = .transient
            hideHint = popover
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popoverShown = popover.isShown
        } else {
            popoverShown = false
        }
        if !popoverShown {
            hideHint = nil
            // Keep the recovery instructions near the menu bar even if its
            // status item has no usable popover anchor.
            guard let bounds = visibleFrame else { return }
            let origin = NSPoint(x: max(bounds.minX, bounds.maxX - size.width - 16),
                                 y: max(bounds.minY, bounds.maxY - size.height - 12))
            let panel = NSPanel(contentRect: NSRect(origin: origin, size: size),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.level = .floating
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.isReleasedWhenClosed = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.contentView = PetHiddenHintHost(rootView: content)
            panel.orderFrontRegardless()
            guard panel.isVisible else { return }
            hideFallback = panel
        }
        UserDefaults.standard.set(true, forKey: key)
        hideHintDismissal = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            self?.dismissHideHint()
        }
    }

    @objc private func togglePetAction() {
        if pet.window?.isVisible == true && !pet.isTucked { hidePet() } else { showPet() }
    }
    @objc private func toggleEdgeHideAction(_ sender: NSMenuItem) {
        pet.setEdgeAutoHide(!pet.edgeAutoHide)
        sender.state = pet.edgeAutoHide ? .on : .off
        updatePetVisibilityItem()
    }
    @objc private func showExistingPet(_ notification: Notification) { showPet() }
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

    private func setMenuState(_ status: PetTrackingStatus, _ description: String) {
        stateItem?.title = description
        statusItem?.button?.image = MenuBarVisual.icon(for: status)
        statusItem?.button?.toolTip = productName + " · " + description
        statusItem?.button?.setAccessibilityLabel(productName + " · " + description)
    }

    private func hideDisplayValues() {
        displayReadGeneration += 1
        if model.showNumbers { model.showNumbers = false }
        if model.showTime { model.showTime = false }
        if model.privacyAvailable { model.privacyAvailable = false }
    }

    private func applyDisplayPreferences(_ value: ServiceBridge.DisplayPreferences) {
        guard ["system", "zh", "en"].contains(value.language), value.revision >= 0,
              value.epoch.range(of: "^[a-f0-9]{32}$", options: .regularExpression) != nil else {
            hideDisplayValues(); return
        }
        if displayEpoch != value.epoch {
            guard !retiredDisplayEpochs.contains(value.epoch) else { return }
            if let displayEpoch { retiredDisplayEpochs.insert(displayEpoch) }
            hideDisplayValues()
            displayEpoch = value.epoch
            displayRevision = -1
        }
        guard value.revision >= displayRevision else { return }
        displayRevision = value.revision
        numberRevision = value.numbersRevision
        timeRevision = value.timeRevision
        let showNumbers = !value.numbersHidden && pendingNumberHides == 0
        let showTime = !value.timeHidden && pendingTimeHides == 0
        if model.showNumbers != showNumbers { model.showNumbers = showNumbers }
        if model.showTime != showTime { model.showTime = showTime }
        if !model.privacyAvailable { model.privacyAvailable = true }
        applyLanguagePreference(value.language)
        applyAppearance(value.appearance)
    }

    private func applyAppearance(_ value: ServiceBridge.Appearance?) {
        if value?.motion != petMotion {
            petMotion = value?.motion
            let seconds = petMotion?.intervalSeconds ?? 8
            model.actionInterval = [4, 8, 16, 32].contains(seconds) ? Double(seconds) : 8
            if petMotion?.enabled == false { model.workStage = nil }
            // Ask the service to apply the new thresholds to the cached workday.
            if model.status == .recording { refresh() }
        }
        let mode: ColorScheme? = switch value?.selection.mode {
        case "light": .light
        case "dark": .dark
        default: nil
        }
        if model.colorMode != mode { model.colorMode = mode }
        let palettes = value?.palette.colors?.mapValues { PetPalette(surface: $0.surface, text: $0.text, accent: $0.accent) } ?? [:]
        if model.palettes != palettes { model.palettes = palettes }
        let pet = value?.pet
        guard pet != requestedPet || artworkRetryAfter.map({ $0 <= Date() }) == true else { return }
        artworkRetryAfter = nil
        requestedPet = pet
        petArtworkTask?.cancel()
        guard let client, let poses = pet?.poses, !poses.isEmpty else {
            model.skin = nil
            return
        }
        let variants = pet?.variants ?? [:]
        petArtworkTask = Task {
            var images: [String: PetRaster] = [:]
            let paths = Set(Array(poses.values) + variants.values.flatMap { $0 })
            for path in paths {
                guard !Task.isCancelled else { return }
                if let data = try? await client.appearanceAsset(path) {
                    images[path] = PetRaster(data: data, animated: path.hasSuffix(".gif"))
                }
            }
            guard !Task.isCancelled, requestedPet == pet else { return }
            let artwork = poses.compactMapValues { images[$0] }
            // The built-in vector donkey has only the extra workday GIFs.
            if images.count < paths.count { artworkRetryAfter = Date().addingTimeInterval(30) }
            if artwork["idle"] != nil || (poses["idle"] == nil && !artwork.isEmpty) {
                model.skin = PetSkin(poses: artwork, variants: variants.mapValues { $0.compactMap { images[$0] } })
            } else {
                model.skin = nil
            }
        }
    }

    private func refreshDisplayPreferences() {
        guard let client, !displayReadActive, !model.privacyBusy, !starting else { return }
        displayReadActive = true
        let requestGeneration = generation
        let readGeneration = displayReadGeneration
        Task {
            defer { self.displayReadActive = false }
            do {
                let value = try await client.displayPreferences()
                guard requestGeneration == self.generation, readGeneration == self.displayReadGeneration, !self.model.privacyBusy else { return }
                self.applyDisplayPreferences(value)
            } catch {
                guard requestGeneration == self.generation, readGeneration == self.displayReadGeneration, !self.model.privacyBusy else { return }
                self.hideDisplayValues()
            }
        }
    }

    private func changePrivacy(numbers: Bool?, hours: Bool?) {
        guard model.privacyAvailable, let epoch = displayEpoch,
              !model.privacyBusy || numbers == false || hours == false else { return }
        if numbers == false { model.showNumbers = false; pendingNumberHides += 1 }
        if hours == false { model.showTime = false; pendingTimeHides += 1 }
        privacyQueue.append(PrivacyChange(numbers: numbers, hours: hours, epoch: epoch,
                                          numberRevision: numberRevision, timeRevision: timeRevision))
        if !model.privacyBusy { processPrivacyQueue() }
    }

    private func processPrivacyQueue() {
        guard let client, !privacyQueue.isEmpty else { model.privacyBusy = false; return }
        model.privacyBusy = true
        let change = privacyQueue.removeFirst()
        let requestGeneration = generation
        Task {
            do {
                let value = try await client.setDisplayPreferences(
                    numbersHidden: change.numbers.map(!), timeHidden: change.hours.map(!),
                    expectedEpoch: change.epoch,
                    expectedNumbersRevision: change.numbers == true ? change.numberRevision : nil,
                    expectedTimeRevision: change.hours == true ? change.timeRevision : nil)
                if change.numbers == false { self.pendingNumberHides -= 1 }
                if change.hours == false { self.pendingTimeHides -= 1 }
                if requestGeneration == self.generation { self.applyDisplayPreferences(value) }
            } catch {
                if change.numbers == false { self.pendingNumberHides -= 1 }
                if change.hours == false { self.pendingTimeHides -= 1 }
                if requestGeneration == self.generation { self.hideDisplayValues() }
            }
            self.processPrivacyQueue()
        }
    }

    private func clear(_ message: String, hidePrivacy: Bool = true) {
        lastDashboard = nil
        model.workStage = nil
        if hidePrivacy { hideDisplayValues() }
        model.status = .unknown
        model.canEnableTracking = false
        model.actualRate = nil
        model.theoreticalRate = nil
        model.rateChange = nil
        model.workHours = nil
        model.standardHours = nil
        model.workChange = nil
        model.isBusy = false
        pauseItem?.isEnabled = false
        setMenuState(.unknown, message)
    }

    private func startOrReconnect(openDashboardAfter: Bool, restartIfIncompatible: Bool = false) {
        guard !starting, !model.isBusy else { return }
        starting = true
        generation += 1
        client = nil
        clear(L("正在连接本机服务…", "Connecting to local service…"))
        Task {
            do {
                let directory = try await Task.detached {
                    try ServiceLauncher.start(restartIfIncompatible: restartIfIncompatible)
                }.value
                self.client = ServiceBridge(directory: directory)
                self.starting = false
                self.refresh()
                self.refreshDisplayPreferences()
                if restartIfIncompatible, let view = self.webView, let url = try? self.client?.dashboardURL() {
                    view.load(URLRequest(url: url))
                }
                if openDashboardAfter || self.pendingDashboardPanel != nil { self.openDashboard() }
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
        lastDashboard = data
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        serviceWarning?.isHidden = data.service?.matches(version) == true
        serviceWarning?.title = L("⚠ 后台版本不匹配 · 如何更新…", "⚠ Service version mismatch · How to update…")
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
            setMenuState(.paused, settings.trackingEnabled ? L("手动暂停 · 直到手动恢复", "Manually paused · resume manually") : L("手动暂停 · VPN 计时未启用", "Manually paused · VPN tracking disabled"))
        } else if !settings.trackingEnabled {
            model.status = .disabled
            setMenuState(.disabled, L("计时未开启 · 请先配置来源", "Tracking disabled · configure a source"))
        } else if collector.nightPaused {
            model.status = .nightPaused
            setMenuState(.nightPaused, L("夜间自动暂停 · 规则结束后恢复", "Night pause · resumes after the rule"))
        } else if collector.state == "connected" {
            model.status = .recording
            setMenuState(.recording, L("正在记录 · VPN 已连接", "Recording · VPN connected"))
        } else if collector.state == "disconnected" {
            model.status = .disconnected
            setMenuState(.disconnected, L("VPN 未连接 · 暂不计时", "VPN disconnected · not tracking"))
        } else {
            clear(L("VPN 状态未知 · 暂不计时", "VPN status unknown · not tracking"), hidePrivacy: false)
            return
        }
        func rate(_ value: Double?) -> String? {
            guard let value, value.isFinite else { return nil }
            return "\(settings.currency) \(String(format: "%.2f", value)) \(L("/ 小时", "/ hr"))"
        }
        let stage = model.status == .recording && petMotion?.enabled != false ? data.summary.petStage : nil
        if model.workStage != stage { model.workStage = stage }
        model.actualRate = rate(data.summary.actualRate)
        model.theoreticalRate = rate(data.summary.theoreticalRate)
        model.rateChange = data.summary.rateChange
        model.workHours = data.summary.workHours.isFinite ? String(format: "%.1f", data.summary.workHours) + L(" 小时", " h") : nil
        model.standardHours = settings.theoreticalDailyHours.isFinite ? String(format: "%.1f", settings.theoreticalDailyHours) + L(" 小时", " h") : nil
        model.workChange = data.summary.workChange(from: settings.theoreticalDailyHours)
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
        openDashboardPanel("settings")
    }

    private func openDashboardPanel(_ panel: String) {
        pendingDashboardPanel = panel
        openDashboard()
        if let webView, !webView.isLoading { attemptOpenDashboardPanel(webView) }
    }

    private func attemptOpenDashboardPanel(_ view: WKWebView) {
        guard let panel = pendingDashboardPanel, view === webView else { return }
        pendingDashboardPanel = nil
        let script = """
        for (let i = 0; i < 25; i++) {
          const target = document.getElementById(panel + '-dialog');
          if (target?.open) return 'opened';
          if (document.querySelector('dialog[open]')) return 'blocked';
          const button = document.getElementById('open-' + panel);
          if (!button) return 'unavailable';
          button.click();
          if (target?.open) return 'opened';
          await new Promise(resolve => setTimeout(resolve, 200));
        }
        return 'unavailable';
        """
        view.callAsyncJavaScript(script, arguments: ["panel": panel], in: nil, in: .page) { result in
            let value: String?
            if case .success(let output) = result { value = output as? String } else { value = nil }
            guard value != "opened" else { return }
            let alert = NSAlert()
            alert.messageText = panel == "appearance" ? L("打开外观", "Open Appearance") : L("打开设置", "Open Settings")
            alert.informativeText = value == "blocked"
                ? L("请先保存或关闭当前窗口，再从菜单栏重新打开。", "Save or close the current dialog, then try again from the menu bar.")
                : L("请在仪表盘右上角打开。", "Open it from the top right of the dashboard.")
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
                window.title = productName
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
        attemptOpenDashboardPanel(webView)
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
