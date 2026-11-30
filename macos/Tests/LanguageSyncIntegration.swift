// Integration harness for the production AppDelegate and local HTTP bridge.
// The caller starts a disposable service with synthetic data and an ephemeral
// port. This test does not touch the user's running service or database.
import AppKit
import Combine
import Foundation
import WebKit

@main struct LanguageSyncIntegration {
    enum Failure: Error { case invalidArguments, timeout, missingMenu }

    // The once-per-second authenticated poll must not invalidate the SwiftUI
    // pet if visibility is unchanged. Real changes and fail-closed handling
    // must still be published so the display reflects them immediately.
    @MainActor static func checkPrivacyPollNotifications() {
        let delegate = AppDelegate()
        let epoch = String(repeating: "a", count: 32)
        func preferences(_ hideNumbers: Bool, _ hideTime: Bool, revision: Int) -> ServiceBridge.DisplayPreferences {
            ServiceBridge.DisplayPreferences(numbersHidden: hideNumbers, timeHidden: hideTime,
                language: "system", languageInitialized: true, revision: revision,
                numbersRevision: revision, timeRevision: revision, epoch: epoch)
        }
        let hidden = preferences(true, true, revision: 0)
        delegate.applyDisplayPreferences(hidden)
        precondition(delegate.model.privacyAvailable && !delegate.model.showNumbers && !delegate.model.showTime)
        var changes = 0
        let observer = delegate.model.objectWillChange.sink { _ in changes += 1 }
        for _ in 0..<5 { delegate.applyDisplayPreferences(hidden) }
        precondition(changes == 0, "unchanged polls should not redraw the pet")
        let visible = preferences(false, false, revision: 1)
        delegate.applyDisplayPreferences(visible)
        precondition(changes == 2 && delegate.model.showNumbers && delegate.model.showTime)
        changes = 0
        delegate.applyDisplayPreferences(visible)
        precondition(changes == 0, "unchanged visible state should not redraw the pet")
        delegate.hideDisplayValues()
        precondition(changes == 3 && !delegate.model.showNumbers && !delegate.model.showTime && !delegate.model.privacyAvailable)
        changes = 0
        delegate.hideDisplayValues()
        precondition(changes == 0, "repeated disconnects should not redraw the pet")
        observer.cancel()
    }

    @MainActor static func waitFor(_ language: String, delegate: AppDelegate) async throws {
        for _ in 0..<100 {
            if PetLanguage.preference == language { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        throw Failure.timeout
    }

    @MainActor static func main() async {
        do {
            guard CommandLine.arguments.count == 2 else { throw Failure.invalidArguments }
            let application = NSApplication.shared
            application.setActivationPolicy(.accessory)
            checkPrivacyPollNotifications()
            let bridge = ServiceBridge(directory: URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true))
            let delegate = AppDelegate()
            delegate.client = bridge
            delegate.pet = FloatingPetWindowController(model: delegate.model)
            delegate.installMenu()
            delegate.model.status = .recording
            delegate.showPet()
            guard let visibility = delegate.petVisibilityItem, let menu = delegate.statusItem?.menu,
                  delegate.pet.window?.isVisible == true else { throw Failure.missingMenu }

            let initialRevision = delegate.model.languageRevision
            let initialPreferences = try await bridge.displayPreferences()
            let chinesePreferences = try await bridge.setDisplayPreferences(language: "zh", expectedEpoch: initialPreferences.epoch)
            delegate.refreshDisplayPreferences()
            try await waitFor("zh", delegate: delegate)
            precondition(menu.items.contains { $0.title == "打开仪表盘" })
            precondition(menu.items.contains { $0.title == "设置…" })
            precondition(menu.items.contains { $0.title == "靠边自动隐藏" })
            precondition(visibility.title == "隐藏浮窗")
            precondition(PetTrackingStatus.recording.text == "正在记录")
            precondition(PetPrimaryAction.pause.title == "暂停计时")
            precondition(delegate.model.languageRevision > initialRevision)

            let chineseRevision = delegate.model.languageRevision
            _ = try await bridge.setDisplayPreferences(language: "en", expectedEpoch: chinesePreferences.epoch)
            delegate.refreshDisplayPreferences()
            try await waitFor("en", delegate: delegate)
            precondition(menu.items.contains { $0.title == "Open Dashboard" })
            precondition(visibility.title == "Hide Floating Pet")
            precondition(PetTrackingStatus.recording.text == "Tracking")
            precondition(PetPrimaryAction.pause.title == "Pause")
            precondition(delegate.model.languageRevision > chineseRevision)
            // Invoke the actual menu action against the isolated WebKit page.
            guard let settings = menu.items.first(where: { $0.title == "Settings…" }),
                  let action = settings.action, application.sendAction(action, to: settings.target, from: settings),
                  let view = delegate.webView else { throw Failure.missingMenu }
            var opened = false
            for _ in 0..<100 {
                let value = try? await view.evaluateJavaScript("document.getElementById('settings-dialog')?.open === true")
                if value as? Bool == true { opened = true; break }
                try await Task.sleep(for: .milliseconds(50))
            }
            guard opened else { throw Failure.timeout }
            view.window?.close()
            delegate.pet.close()
            print("LANGUAGE_SYNC_INTEGRATION_OK")
        } catch {
            fputs("Isolated language integration failed: \(error)\n", stderr)
            exit(1)
        }
    }
}
