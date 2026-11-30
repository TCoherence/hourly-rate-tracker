// Opt-in AppKit menu test using an isolated in-memory model. No service,
// user database, or real VPN is accessed.
import AppKit
import Foundation

@main struct MenuBarSmoke {
    @MainActor static func main() {
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        let hintKey = "hourly.menuBar.hideHintShown"
        // The temporary test executable has its own process preference domain.
        UserDefaults.standard.removeObject(forKey: hintKey)
        let delegate = AppDelegate()
        var pointer = NSPoint(x: -100_000, y: -100_000)
        var reduceMotion = false
        delegate.pet = FloatingPetWindowController(model: delegate.model, pointerLocation: { pointer },
                                                    reduceMotion: { reduceMotion })
        delegate.pet.setEdgeAutoHide(false)
        delegate.installMenu()
        guard let item = delegate.petVisibilityItem, let menuButton = delegate.statusItem?.button else {
            fatalError("Missing menu-bar controls")
        }
        DispatchQueue.main.async {
            delegate.showPet()
            precondition(delegate.pet.window?.isVisible == true)
            precondition(item.title == "隐藏浮窗" || item.title == "Hide Floating Pet")
            let languageRevision = delegate.model.languageRevision
            delegate.applyLanguagePreference("zh")
            precondition(item.title == "隐藏浮窗")
            precondition(delegate.statusItem?.menu?.items.contains(where: { $0.title == "打开仪表盘" }) == true)
            precondition(PetTrackingStatus.recording.text == "正在记录")
            precondition(PetPrimaryAction.pause.title == "暂停计时")
            precondition(delegate.model.languageRevision > languageRevision)
            delegate.applyLanguagePreference("en")
            precondition(item.title == "Hide Floating Pet")
            precondition(delegate.statusItem?.menu?.items.contains(where: { $0.title == "Open Dashboard" }) == true)
            precondition(PetTrackingStatus.recording.text == "Tracking")
            precondition(PetPrimaryAction.pause.title == "Pause")
            let beforeInvalid = delegate.model.languageRevision
            delegate.applyLanguagePreference("not-a-language")
            precondition(delegate.model.languageRevision == beforeInvalid)
            precondition(application.sendAction(item.action!, to: item.target, from: item))
            precondition(delegate.pet.window?.isVisible == false)
            precondition(item.title == "显示浮窗" || item.title == "Show Floating Pet")
            // A genuine NSApplication loop drains the deferred menu callback.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                let popoverShown = delegate.hideHint?.isShown == true
                let fallbackShown = delegate.hideFallback?.isVisible == true
                let shown = popoverShown || fallbackShown
                if shown {
                    precondition(UserDefaults.standard.bool(forKey: hintKey))
                    print(popoverShown ? "MENU_BAR_POPOVER_SHOWN" : "MENU_BAR_FALLBACK_SHOWN")
                } else {
                    precondition(!UserDefaults.standard.bool(forKey: hintKey))
                    print("MENU_BAR_HINT_UNAVAILABLE")
                    print("MENU_BAR_ANCHOR_VISIBLE=\(menuButton.window?.isVisible == true)")
                }
                precondition(application.sendAction(item.action!, to: item.target, from: item))
                precondition(delegate.pet.window?.isVisible == true)
                precondition(item.title == "隐藏浮窗" || item.title == "Hide Floating Pet")
                precondition(delegate.hideHint?.isShown != true)
                precondition(delegate.hideFallback?.isVisible != true)
                delegate.setMenuState(.recording, "synthetic recording")
                precondition(delegate.stateItem?.title == "synthetic recording")
                precondition(menuButton.image?.isTemplate == true)
                precondition(menuButton.toolTip?.contains("synthetic recording") == true)
                delegate.setMenuState(.unknown, "synthetic unknown")
                precondition(delegate.stateItem?.title == "synthetic unknown")
                precondition(menuButton.image?.isTemplate == true)
                precondition(menuButton.toolTip?.contains("synthetic unknown") == true)
                if shown {
                    precondition(application.sendAction(item.action!, to: item.target, from: item))
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        precondition(delegate.hideHint?.isShown != true)
                        precondition(delegate.hideFallback?.isVisible != true)
                        precondition(application.sendAction(item.action!, to: item.target, from: item))
                        Task { await checkEdgeDocking(delegate, movePointer: { pointer = $0 }, setReduceMotion: { reduceMotion = $0 }) }
                    }
                } else {
                    Task { await checkEdgeDocking(delegate, movePointer: { pointer = $0 }, setReduceMotion: { reduceMotion = $0 }) }
                }
            }
        }
        application.run()
    }

    @MainActor private static func checkEdgeDocking(_ delegate: AppDelegate, movePointer: (NSPoint) -> Void,
                                                    setReduceMotion: (Bool) -> Void) async {
        let pet = delegate.pet!
        let window = pet.window!
        let menu = delegate.statusItem!.menu!
        let visibility = delegate.petVisibilityItem!
        let toggle = menu.items.first { $0.title == "Auto-hide at Screen Edge" }!
        // Exercise exterior boundaries even if a second display is adjacent to
        // the main one. Internal seams intentionally do not auto-hide.
        let right = NSScreen.screens.max { $0.frame.maxX < $1.frame.maxX }!.visibleFrame
        window.setFrame(NSRect(x: right.maxX - 128, y: right.midY - 42, width: 128, height: 84), display: true)
        let anchor = window.frame
        let handleFrame = PetDockEdge.right.handle(in: anchor)
        let application = NSApplication.shared
        precondition(application.sendAction(toggle.action!, to: toggle.target, from: toggle))
        precondition(toggle.state == .on)
        try? await Task.sleep(for: .milliseconds(850))
        precondition(!pet.isTucked && window.frame == anchor, "Tuck art must not resize the hit region in flight")
        capture(window, "packing")
        movePointer(NSPoint(x: anchor.midX, y: anchor.midY))
        pet.handleHover(true)
        let reopened = window.frame
        try? await Task.sleep(for: .milliseconds(760))
        precondition(!pet.isTucked && window.frame == reopened && reopened.width == 228,
                     "A canceled tuck must not complete after re-entry")
        movePointer(NSPoint(x: -100_000, y: -100_000))
        pet.handleHover(false)
        try? await Task.sleep(for: .milliseconds(1_700))
        precondition(pet.isTucked && window.frame == handleFrame)
        capture(window, "peek")
        var handle = window.frame
        movePointer(NSPoint(x: handle.midX, y: handle.midY))
        pet.handleHover(true)
        precondition(!pet.isTucked && window.frame.contains(handle))
        pet.handleHover(false) // A stale exit during resize must not collapse the card.
        try? await Task.sleep(for: .milliseconds(250))
        precondition(window.frame.width == 228)
        movePointer(NSPoint(x: -100_000, y: -100_000))
        pet.handleHover(false)
        try? await Task.sleep(for: .milliseconds(1_700))
        precondition(pet.isTucked && window.frame == handle)
        delegate.menuWillOpen(menu)
        precondition(visibility.title == "Show Floating Pet")
        precondition(application.sendAction(visibility.action!, to: visibility.target, from: visibility))
        precondition(!pet.isTucked && window.frame == anchor, "Menu restore: tucked=\(pet.isTucked), actual \(window.frame), expected \(anchor)")

        let low = NSScreen.screens.min { $0.frame.minY < $1.frame.minY }!.visibleFrame
        window.setFrame(NSRect(x: low.midX - 64, y: low.minY, width: 128, height: 84), display: true)
        let bottom = window.frame
        setReduceMotion(true)
        pet.setEdgeAutoHide(true)
        try? await Task.sleep(for: .milliseconds(850))
        precondition(pet.isTucked && window.frame == PetDockEdge.bottom.handle(in: bottom),
                     "Bottom handle: tucked=\(pet.isTucked), actual \(window.frame), anchor \(bottom), displays \(NSScreen.screens.map(\.frame))")
        handle = window.frame
        movePointer(NSPoint(x: handle.midX, y: handle.midY))
        pet.handleHover(true)
        precondition(window.frame.height == 186 && window.frame.contains(handle))
        movePointer(NSPoint(x: -100_000, y: -100_000))
        pet.handleHover(false)
        try? await Task.sleep(for: .milliseconds(1_050))
        precondition(pet.isTucked)
        precondition(application.sendAction(toggle.action!, to: toggle.target, from: toggle))
        precondition(toggle.state == .off && !pet.isTucked && window.frame == bottom)
        finish(delegate)
    }

    @MainActor private static func capture(_ window: NSWindow, _ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["HOURLY_DOCK_SCREENSHOTS"],
              let view = window.contentView else { return }
        view.layoutSubtreeIfNeeded()
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?
            .write(to: URL(fileURLWithPath: folder).appendingPathComponent(name + ".png"))
    }

    @MainActor private static func finish(_ delegate: AppDelegate) {
        delegate.pet.close()
        print("MENU_BAR_SMOKE_OK")
        fflush(stdout)
        NSApplication.shared.terminate(nil)
    }
}
