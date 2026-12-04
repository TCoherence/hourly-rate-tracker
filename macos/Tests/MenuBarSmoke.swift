// Opt-in AppKit menu test using an isolated in-memory model. No service,
// user database, or real VPN is accessed.
import AppKit
import Foundation

@main struct MenuBarSmoke {
    @MainActor static func main() {
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        let hintKey = "hourly.menuBar.hideHintShown.v2"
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
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                let popoverShown = delegate.hideHint?.isShown == true
                let fallbackShown = delegate.hideFallback?.isVisible == true
                let shown = popoverShown || fallbackShown
                if shown {
                    precondition(UserDefaults.standard.bool(forKey: hintKey))
                    print(popoverShown ? "MENU_BAR_POPOVER_SHOWN" : "MENU_BAR_FALLBACK_SHOWN")
                    let root = popoverShown ? delegate.hideHint?.contentViewController?.view : delegate.hideFallback?.contentView
                    guard let root, let hintWindow = root.window else { fatalError("Missing the restore hint window") }
                    capture(hintWindow, "hide-hint")
                    let y = root.isFlipped ? root.bounds.maxY - 28 : root.bounds.minY + 28
                    let location = root.convert(NSPoint(x: 163, y: y), to: nil)
                    for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                        guard let event = NSEvent.mouseEvent(with: kind, location: location, modifierFlags: [],
                            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: hintWindow.windowNumber,
                            context: nil, eventNumber: 1, clickCount: 1, pressure: kind == .leftMouseDown ? 1 : 0)
                        else { fatalError("Could not create a restore button test event") }
                        hintWindow.sendEvent(event)
                    }
                    try? await Task.sleep(for: .milliseconds(150))
                } else {
                    precondition(!UserDefaults.standard.bool(forKey: hintKey))
                    print("MENU_BAR_HINT_UNAVAILABLE")
                    print("MENU_BAR_ANCHOR_VISIBLE=\(menuButton.window?.isVisible == true)")
                    precondition(application.sendAction(item.action!, to: item.target, from: item))
                }
                precondition(delegate.pet.window?.isVisible == true, "The restore button must bring the pet back")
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
                    try? await Task.sleep(for: .milliseconds(300))
                    precondition(delegate.hideHint?.isShown != true)
                    precondition(delegate.hideFallback?.isVisible != true)
                    precondition(application.sendAction(item.action!, to: item.target, from: item))
                }
                await checkEdgeDocking(delegate, movePointer: { pointer = $0 }, setReduceMotion: { reduceMotion = $0 })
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
        precondition(!pet.isTucked && window.frame == anchor,
                     "Tuck art must not resize the hit region in flight: tucked=\(pet.isTucked), frame=\(window.frame), expected=\(anchor)")
        capture(window, "packing")
        movePointer(NSPoint(x: anchor.midX, y: anchor.midY))
        pet.handleHover(true)
        try? await Task.sleep(for: .milliseconds(760))
        precondition(!pet.isTucked && window.frame == anchor,
                     "Re-entry should cancel the tuck without opening details")
        movePointer(NSPoint(x: -100_000, y: -100_000))
        pet.handleHover(false)
        try? await Task.sleep(for: .milliseconds(1_700))
        precondition(pet.isTucked && window.frame == handleFrame)
        capture(window, "peek")
        let handle = window.frame
        movePointer(NSPoint(x: handle.midX, y: handle.midY))
        pet.handleHover(true)
        try? await Task.sleep(for: .milliseconds(250))
        precondition(pet.isTucked && window.frame == handle, "Hover must not reveal the docked pet")
        delegate.menuWillOpen(menu)
        precondition(visibility.title == "Show Floating Pet")
        precondition(application.sendAction(visibility.action!, to: visibility.target, from: visibility))
        precondition(!pet.isTucked && window.frame == anchor, "Menu restore: tucked=\(pet.isTucked), actual \(window.frame), expected \(anchor)")
        try? await Task.sleep(for: .milliseconds(600))

        let low = NSScreen.screens.min { $0.frame.minY < $1.frame.minY }!.visibleFrame
        let high = NSScreen.screens.max { $0.frame.maxY < $1.frame.maxY }!.visibleFrame
        setReduceMotion(true)
        for (edge, bounds) in [(PetDockEdge.bottom, low), (.top, high)] {
            movePointer(NSPoint(x: -100_000, y: -100_000))
            let y = edge == .top ? bounds.maxY - 84 : bounds.minY
            window.setFrame(NSRect(x: floor(bounds.midX) - 64, y: y, width: 128, height: 84), display: true)
            let anchor = window.frame
            pet.setEdgeAutoHide(true)
            try? await Task.sleep(for: .milliseconds(900))
            let tab = edge.handle(in: anchor)
            precondition(pet.isTucked && window.frame == tab,
                         "Expected the \(edge) edge tab at \(tab), actual \(window.frame)")
            movePointer(NSPoint(x: tab.midX, y: tab.midY))
            pet.handleHover(true)
            precondition(pet.isTucked && window.frame == tab)
            delegate.menuWillOpen(menu)
            precondition(application.sendAction(visibility.action!, to: visibility.target, from: visibility))
            precondition(!pet.isTucked && window.frame == anchor)
            movePointer(NSPoint(x: -100_000, y: -100_000))
            pet.handleHover(false)
            try? await Task.sleep(for: .milliseconds(900))
            precondition(pet.isTucked && window.frame == tab)
            precondition(application.sendAction(toggle.action!, to: toggle.target, from: toggle))
            precondition(toggle.state == .off && !pet.isTucked && window.frame == anchor)
        }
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
