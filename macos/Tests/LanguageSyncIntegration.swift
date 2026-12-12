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
                numbersRevision: revision, timeRevision: revision, epoch: epoch, appearance: nil)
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
            _ = try await view.evaluateJavaScript("document.getElementById('settings-dialog').close()")
            try await checkAppearance(delegate, menu: menu, bridge: bridge, view: view)
            view.window?.close()
            delegate.pet.close()
            print("LANGUAGE_SYNC_INTEGRATION_OK")
        } catch {
            fputs("Isolated language integration failed: \(error)\n", stderr)
            exit(1)
        }
    }

    @MainActor static func checkAppearance(_ delegate: AppDelegate, menu: NSMenu, bridge: ServiceBridge, view: WKWebView) async throws {
        guard let item = menu.items.first(where: { $0.title == "Appearance…" }), let action = item.action,
              NSApp.sendAction(action, to: item.target, from: item) else { throw Failure.missingMenu }
        let ready = "document.getElementById('appearance-dialog')?.open && !document.getElementById('appearance-theme').disabled && document.getElementById('appearance-theme').options.length > 2"
        for _ in 0..<100 {
            if (try? await view.evaluateJavaScript(ready)) as? Bool == true { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        guard try await view.evaluateJavaScript(ready) as? Bool == true else { throw Failure.timeout }
        _ = try await view.evaluateJavaScript("""
          if (document.getElementById('appearance-advanced').open) throw new Error('Individual controls should start collapsed');
          for (const [name, value] of Object.entries({theme:'cat',mode:'dark',interval:'16',tired:'1.5',spent:'3'})) {
            const input = document.getElementById('appearance-' + name);
            input.value = value;
            input.dispatchEvent(new Event('change'));
          }
          document.getElementById('appearance-apply').click();
          true;
        """)
        for _ in 0..<100 {
            delegate.refreshDisplayPreferences()
            if delegate.model.skin?.poses["work"]?.animation != nil { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        let appearance = try await bridge.displayPreferences().appearance
        precondition(appearance?.pet.poses?["idle"] == "/api/appearance/assets/cat/idle.png")
        precondition(appearance?.motion?.tiredAfter == 1.5 && appearance?.motion?.spentAfter == 3)
        precondition(delegate.model.actionInterval == 16)
        precondition(delegate.model.skin?.poses["work"]?.animation != nil)
        precondition(delegate.model.skin?.poses["docked"]?.still != nil)
        for stage in ["ready", "tired", "spent"] {
            precondition(delegate.model.skin?.poses[stage]?.animation != nil)
        }
        guard let skin = delegate.model.skin, let alternatives = skin.variants["work"], alternatives.count == 2 else { throw Failure.missingMenu }
        precondition(skin.image(for: "work", reduceMotion: false, at: 0)?.still === skin.poses["work"]?.still)
        precondition(skin.image(for: "work", reduceMotion: false, at: 8)?.still === alternatives[0].still)
        precondition(skin.image(for: "work", reduceMotion: false, at: 8, interval: 16)?.still === skin.poses["work"]?.still)
        precondition(skin.image(for: "work", reduceMotion: false, at: 16, interval: 16)?.still === alternatives[0].still)
        precondition(skin.image(for: "work", reduceMotion: false, at: 16)?.still === alternatives[1].still)
        precondition(skin.image(for: "work", reduceMotion: false, at: 24)?.still === skin.poses["work"]?.still)
        precondition(skin.image(for: "work", reduceMotion: true, at: 8)?.still === skin.poses["idle"]?.still)
        precondition(delegate.model.palettes["dark"]?.accent == "#90ded3" && delegate.model.colorMode == .dark)
        let updated = try await view.evaluateJavaScript("document.documentElement.hasAttribute('data-custom-palette') && document.getElementById('work-pet-image').src.includes('/cat/') && document.getElementById('work-pet-image').naturalWidth > 0 && document.getElementById('work-donkey').hasAttribute('hidden')")
        precondition(updated as? Bool == true)
        try await checkPetLayout(delegate, prefix: "cat")
        delegate.showPet()

        let importScript = """
          document.getElementById('open-appearance').click();
          const upload = document.getElementById('appearance-import');
          for (let i = 0; i < 100 && upload.disabled; i++) await new Promise(resolve => setTimeout(resolve, 50));
          const response = await fetch('/api/appearance/example.zip');
          if (!response.ok) return 'download-' + response.status;
          const files = new DataTransfer();
          files.items.add(new File([await response.blob()], 'example.zip', {type:'application/zip'}));
          const input = document.getElementById('appearance-file');
          input.files = files.files;
          input.dispatchEvent(new Event('change'));
          for (let i = 0; i < 100; i++) {
            if (document.getElementById('appearance-message').dataset.code === 'imported') {
              if (!/^[a-f0-9]{64}$/.test(document.getElementById('appearance-theme').value)) return 'missing-theme-pair';
              document.getElementById('appearance-advanced').open = true;
              const palette = document.getElementById('appearance-palette');
              palette.value = 'original';
              palette.dispatchEvent(new Event('change'));
              if (document.getElementById('appearance-theme').value !== '') return 'missing-custom-mix';
              document.getElementById('appearance-apply').click();
              return 'imported';
            }
            await new Promise(resolve => setTimeout(resolve, 50));
          }
          return 'import-' + (document.getElementById('appearance-error').dataset.code || 'timeout');
        """
        let imported: Any = try await withCheckedThrowingContinuation { continuation in
            view.callAsyncJavaScript(importScript, arguments: [:], in: nil, in: .page) { result in
                continuation.resume(with: result)
            }
        }
        precondition(imported as? String == "imported", "ZIP import failed: \(imported)")
        for _ in 0..<100 {
            delegate.refreshDisplayPreferences()
            if delegate.model.palettes.isEmpty && delegate.model.skin?.poses["work"]?.animation != nil { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        precondition(delegate.model.palettes.isEmpty && delegate.model.skin?.poses["work"]?.animation != nil)
        let stored = try await bridge.displayPreferences().appearance
        precondition(stored?.motion == appearance?.motion && delegate.model.actionInterval == 16)
        precondition(stored?.pet.poses?["idle"]?.range(of: #"/assets/[a-f0-9]{64}/idle\.png$"#, options: .regularExpression) != nil)
        for (id, firstAction, accent) in [
            ("rain-cafe", "notes", "#f3b18a"), ("jungle-monkey", "inbox", "#b4df78"),
            ("sky-pup", "inbox", "#91c9ff"), ("aurora-penguin", "inbox", "#d3afff")
        ] {
            let previous = delegate.model.skin?.poses["idle"]?.still
            delegate.showPet()
            _ = try await view.evaluateJavaScript("document.getElementById('open-appearance').click()")
            for _ in 0..<100 {
                if (try? await view.evaluateJavaScript(ready)) as? Bool == true { break }
                try await Task.sleep(for: .milliseconds(50))
            }
            guard try await view.evaluateJavaScript(ready) as? Bool == true else { throw Failure.timeout }
            _ = try await view.evaluateJavaScript("""
              (() => {
                const theme = document.getElementById('appearance-theme');
                theme.value = '\(id)';
                theme.dispatchEvent(new Event('change'));
                document.getElementById('appearance-next-action').click();
                if (!document.getElementById('appearance-pet-image').src.endsWith('/\(id)/\(firstAction).gif')) {
                  throw new Error('Action preview unavailable for \(id)');
                }
                document.getElementById('appearance-apply').click();
              })();
            """)
            for _ in 0..<100 {
                delegate.refreshDisplayPreferences()
                if delegate.model.palettes["dark"]?.accent == accent,
                   let image = delegate.model.skin?.poses["idle"]?.still, image !== previous { break }
                try await Task.sleep(for: .milliseconds(50))
            }
            guard delegate.model.palettes["dark"]?.accent == accent, let skin = delegate.model.skin,
                  let image = skin.poses["idle"]?.still, image !== previous else { throw Failure.timeout }
            for pose in ["work", "rest"] {
                precondition(skin.variants[pose]?.count == 2)
                precondition(skin.variants[pose]?.allSatisfy { $0.animation != nil } == true)
            }
            precondition(skin.poses["pack"] != nil && skin.poses["docked"] != nil)
            for stage in ["ready", "tired", "spent"] { precondition(skin.poses[stage]?.animation != nil) }
            try await checkPetLayout(delegate, prefix: id)
        }
        print("APPEARANCE_SYNC_INTEGRATION_OK")
    }

    @MainActor static func checkPetLayout(_ delegate: AppDelegate, prefix: String) async throws {
        guard let window = delegate.pet.window, let screen = NSScreen.main, let content = window.contentView else {
            throw Failure.missingMenu
        }
        delegate.model.status = .recording
        window.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX - 64, y: screen.visibleFrame.midY))
        let anchor = window.frame

        // Moving paws and props change the colored pixel bounds even if the
        // GIF stays fixed. Compare its actual AppKit frame in screen coordinates.
        func animationFrame(in view: NSView) -> NSRect? {
            if let image = view as? NSImageView, image.animates, image.image != nil {
                return window.convertToScreen(image.convert(image.bounds, to: nil))
            }
            for child in view.subviews {
                if let frame = animationFrame(in: child) { return frame }
            }
            return nil
        }

        // Measure the coat or cheek colors in the drawn AppKit window. A
        // valid model and a nominal SwiftUI frame can both miss GIF overflow.
        func paintedPet(_ name: String) throws -> NSRect {
            content.layoutSubtreeIfNeeded()
            content.displayIfNeeded()
            guard let bitmap = content.bitmapImageRepForCachingDisplay(in: content.bounds) else { throw Failure.missingMenu }
            content.cacheDisplay(in: content.bounds, to: bitmap)
            if let directory = ProcessInfo.processInfo.environment["HOURLY_CAT_SCREENSHOTS"] {
                try bitmap.representation(using: .png, properties: [:])?
                    .write(to: URL(fileURLWithPath: directory).appendingPathComponent(name + ".png"))
            }
            var minX = bitmap.pixelsWide, minY = bitmap.pixelsHigh, maxX = -1, maxY = -1
            for y in 0..<bitmap.pixelsHigh {
                for x in 0..<bitmap.pixelsWide {
                    guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                          color.alphaComponent > 0.95 else { continue }
                    if prefix == "cat" || prefix == "rain-cafe" {
                        guard color.redComponent > 0.72, color.greenComponent > 0.38,
                              color.greenComponent < 0.78, color.blueComponent < 0.49 else { continue }
                    } else {
                        guard color.redComponent > 0.90, (0.56...0.66).contains(color.greenComponent),
                              (0.42...0.68).contains(color.blueComponent) else { continue }
                    }
                    minX = min(minX, x); maxX = max(maxX, x)
                    minY = min(minY, y); maxY = max(maxY, y)
                }
            }
            guard maxX > minX, maxY > minY else { throw Failure.missingMenu }
            let sx = content.bounds.width / CGFloat(bitmap.pixelsWide), sy = content.bounds.height / CGFloat(bitmap.pixelsHigh)
            return NSRect(x: window.frame.minX + CGFloat(minX) * sx, y: window.frame.maxY - CGFloat(maxY + 1) * sy,
                          width: CGFloat(maxX - minX + 1) * sx, height: CGFloat(maxY - minY + 1) * sy)
        }

        try await Task.sleep(for: .milliseconds(250))
        let compact = try paintedPet(prefix + "-compact")
        let slot = NSRect(x: anchor.midX - 44, y: anchor.maxY - 50, width: 88, height: 46)
        guard let originalFrame = animationFrame(in: content) else { throw Failure.missingMenu }
        precondition(originalFrame.size == slot.size, "\(prefix) unexpected GIF size: \(originalFrame)")
        precondition(slot.insetBy(dx: -1, dy: -1).contains(compact), "Compact GIF paint escaped its slot: \(compact), expected \(slot)")
        for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: kind, location: NSPoint(x: 64, y: 50), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: kind == .leftMouseUp ? 0 : 1) else { throw Failure.missingMenu }
            window.sendEvent(event)
        }
        try await Task.sleep(for: .milliseconds(250))
        precondition(window.frame.width == 228, "Clicking the animated pet should open details")
        let expanded = try paintedPet(prefix + "-expanded")
        precondition(slot.insetBy(dx: -1, dy: -1).contains(expanded), "Expanded GIF paint escaped its original slot: \(expanded), expected \(slot)")
        precondition(animationFrame(in: content) == originalFrame, "\(prefix) moved or resized when expanded")
        delegate.model.status = .paused
        try await Task.sleep(for: .milliseconds(200))
        let resting = try paintedPet(prefix + "-resting")
        precondition(slot.insetBy(dx: -1, dy: -1).contains(resting), "The resting GIF should stay in the same slot")
    }
}
