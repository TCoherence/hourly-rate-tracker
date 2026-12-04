// Exercises a real production floating window using events directed to this
// test window only. This does not move the system pointer or synthesize HID.
import AppKit
import SwiftUI

@main struct FloatingWindowEvents {
    enum Failure: Error { case invalidState, timedOut, eventCreation }

    @MainActor static func waitFor(_ status: PetTrackingStatus, model: FloatingPetModel) async throws {
        for _ in 0..<100 {
            if model.status == status && !model.isBusy { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        fputs("Timed out waiting for \(status); actual=\(model.status), busy=\(model.isBusy)\n", stderr)
        throw Failure.timedOut
    }

    @MainActor static func main() async {
        var step = "setup"
        do {
            guard CommandLine.arguments.count == 2 else { throw Failure.invalidState }
            let application = NSApplication.shared
            application.setActivationPolicy(.accessory)
            let bridge = ServiceBridge(directory: URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true))
            let delegate = AppDelegate()
            delegate.client = bridge
            delegate.apply(try await bridge.dashboard())
            let model = delegate.model
            model.onTogglePause = { [weak delegate] in delegate?.togglePause() }
            model.privacyAvailable = true
            model.onPrivacyChange = { numbers, hours in
                if let numbers { model.showNumbers = numbers }
                if let hours { model.showTime = hours }
            }
            var pointer = NSPoint(x: -10_000, y: -10_000)
            let controller = FloatingPetWindowController(model: model, pointerLocation: { pointer },
                                                         reduceMotion: { false })
            controller.showWindow(nil)
            guard let panel = controller.window else { throw Failure.invalidState }
            defer { panel.close() }
            if let screen = NSScreen.main {
                panel.setFrameOrigin(NSPoint(x: screen.visibleFrame.midX - 64, y: screen.visibleFrame.midY))
            }
            try await Task.sleep(nanoseconds: 300_000_000)
            guard panel.frame.size == NSSize(width: 128, height: 84), model.status == .recording else { throw Failure.invalidState }

            func send(_ kind: NSEvent.EventType, _ point: NSPoint) throws {
                    guard let event = NSEvent.mouseEvent(with: kind, location: point, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                        context: nil, eventNumber: 1, clickCount: 1, pressure: kind == .leftMouseUp ? 0 : 1)
                    else { throw Failure.eventCreation }
                    panel.sendEvent(event)
            }
            func click(_ point: NSPoint) throws {
                try send(.leftMouseDown, point)
                try send(.leftMouseUp, point)
            }
            // Inspect the rendered donkey body itself, not just the declared
            // frame: SwiftUI may compress a fixed frame inside an HStack.
            // The opaque #b6a194 coat is independent of the card material.
            func paintedBody() throws -> NSRect {
                guard let view = panel.contentView,
                      let rendered = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw Failure.invalidState }
                view.layoutSubtreeIfNeeded()
                view.displayIfNeeded()
                view.cacheDisplay(in: view.bounds, to: rendered)
                // Convert the bitmap from the screen profile to the SVG's sRGB.
                guard let bitmap = rendered.converting(to: .sRGB, renderingIntent: .relativeColorimetric)
                else { throw Failure.invalidState }
                var minX = bitmap.pixelsWide, minY = bitmap.pixelsHigh, maxX = -1, maxY = -1
                for y in 0..<bitmap.pixelsHigh {
                    for x in 0..<bitmap.pixelsWide {
                        guard let color = bitmap.colorAt(x: x, y: y) else { continue }
                        if abs(color.redComponent - 182.0/255) < 0.012 &&
                           abs(color.greenComponent - 161.0/255) < 0.012 &&
                           abs(color.blueComponent - 148.0/255) < 0.012 && color.alphaComponent > 0.98 {
                            minX = min(minX, x); maxX = max(maxX, x)
                            minY = min(minY, y); maxY = max(maxY, y)
                        }
                    }
                }
                guard maxX > minX, maxY > minY else { throw Failure.invalidState }
                let scaleX = view.bounds.width / CGFloat(bitmap.pixelsWide)
                let scaleY = view.bounds.height / CGFloat(bitmap.pixelsHigh)
                return NSRect(x: panel.frame.minX + CGFloat(minX) * scaleX,
                              y: panel.frame.maxY - CGFloat(maxY + 1) * scaleY,
                              width: CGFloat(maxX - minX + 1) * scaleX,
                              height: CGFloat(maxY - minY + 1) * scaleY)
            }
            func waitUntilDocked() async throws {
                for _ in 0..<55 {
                    if controller.isTucked { return }
                    try await Task.sleep(for: .milliseconds(50))
                }
                throw Failure.timedOut
            }
            step = "hover over the compact desktop pet"
            pointer = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
            controller.handleHover(true)
            guard !model.detailsOpen, panel.frame.size == NSSize(width: 128, height: 84)
            else { throw Failure.invalidState }

            // A coalesced drag event must move the pet. Releasing the drag
            // with the pointer over the pet must keep the details closed.
            step = "drag the compact pet"
            let initial = panel.frame.origin
            try send(.leftMouseDown, NSPoint(x: 64, y: 50))
            try send(.leftMouseDragged, NSPoint(x: 84, y: 60))
            pointer = NSPoint(x: panel.frame.midX, y: panel.frame.midY)
            try send(.leftMouseUp, NSPoint(x: 64, y: 50))
            try await Task.sleep(nanoseconds: 300_000_000)
            guard abs(panel.frame.origin.x - initial.x - 20) < 1,
                  abs(panel.frame.origin.y - initial.y - 10) < 1,
                  !model.detailsOpen, panel.frame.size == NSSize(width: 128, height: 84)
            else { throw Failure.invalidState }
            // Desktop details stay open until an explicit close.
            step = "measure compact artwork"
            let closedBody = try paintedBody()
            step = "expand at the center"
            try click(NSPoint(x: 64, y: 50))
            try await Task.sleep(nanoseconds: 300_000_000)
            pointer = NSPoint(x: -10_000, y: -10_000)
            controller.handleHover(false)
            try await Task.sleep(for: .milliseconds(180))
            guard model.detailsOpen, panel.frame.size == NSSize(width: 228, height: 152)
            else { throw Failure.invalidState }
            step = "measure expanded artwork"
            let openBody = try paintedBody()
            guard abs(openBody.minX - closedBody.minX) <= 1,
                  abs(openBody.minY - closedBody.minY) <= 1,
                  abs(openBody.width - closedBody.width) <= 1,
                  abs(openBody.height - closedBody.height) <= 1 else {
                fputs("Rendered artwork shifted or resized: closed=\(closedBody), open=\(openBody)\n", stderr)
                throw Failure.invalidState
            }
            // The larger header keeps the action row higher than the previous
            // compact layout; click the actual centre of the Pause button.
            step = "pause through the expanded widget"
            try click(NSPoint(x: 32, y: 23))
            try await waitFor(.paused, model: model)
            guard try await bridge.dashboard().collector.manualPaused else { throw Failure.invalidState }
            step = "resume through the expanded widget"
            try click(NSPoint(x: 32, y: 23))
            try await waitFor(.recording, model: model)
            guard try await !bridge.dashboard().collector.manualPaused else { throw Failure.invalidState }

            // Expanding must cover every part of the closed window. Otherwise
            // entering near an edge can cause an immediate hover exit, then
            // re-entry on collapse. Closing must not drift even when screen
            // constraints move the expanded frame.
            step = "expand and close near each screen edge"
            try click(NSPoint(x: 64, y: 125))
            try await Task.sleep(nanoseconds: 300_000_000)
            guard let screen = NSScreen.main, panel.frame.size == NSSize(width: 128, height: 84)
            else { throw Failure.invalidState }
            let bounds = screen.visibleFrame
            let positions = [
                NSPoint(x: bounds.minX, y: bounds.midY),
                NSPoint(x: bounds.maxX - 128, y: bounds.midY),
                NSPoint(x: bounds.midX - 64, y: bounds.minY),
                NSPoint(x: bounds.midX - 64, y: bounds.maxY - 84),
                NSPoint(x: bounds.minX, y: bounds.minY),
                NSPoint(x: bounds.maxX - 128, y: bounds.minY),
                NSPoint(x: bounds.minX, y: bounds.maxY - 84),
                NSPoint(x: bounds.maxX - 128, y: bounds.maxY - 84),
            ]
            for origin in positions {
                panel.setFrameOrigin(origin)
                let closed = panel.frame
                let bodyAtEdge = try paintedBody()
                try click(NSPoint(x: 64, y: 50))
                try await Task.sleep(nanoseconds: 300_000_000)
                let expanded = panel.frame
                let bottom = closed.maxY - 152 < bounds.minY
                guard expanded.size == NSSize(width: 228, height: bottom ? 186 : 152),
                      expanded.contains(closed), bounds.contains(expanded) else { throw Failure.invalidState }
                let onRight = closed.midX - 64 + 228 > bounds.maxX
                let petX: CGFloat = onRight ? 164 : 64
                guard abs(expanded.minX + petX - closed.midX) <= 0.01 else { throw Failure.invalidState }
                let expandedBody = try paintedBody()
                guard abs(expandedBody.minX - bodyAtEdge.minX) <= 1,
                      abs(expandedBody.minY - bodyAtEdge.minY) <= 1,
                      abs(expandedBody.width - bodyAtEdge.width) <= 1,
                      abs(expandedBody.height - bodyAtEdge.height) <= 1 else {
                    fputs("Rendered edge artwork shifted: closed=\(bodyAtEdge), open=\(expandedBody)\n", stderr)
                    throw Failure.invalidState
                }
                try click(NSPoint(x: petX, y: bottom ? 57 : 125))
                try await Task.sleep(nanoseconds: 300_000_000)
                guard panel.frame == closed else { throw Failure.invalidState }
            }
            // Drag an already expanded card all the way to the bottom-right.
            // Clamp the animal, not the large card, then flip both directions.
            step = "drag an expanded panel and restore its last position"
            panel.setFrameOrigin(NSPoint(x: bounds.midX - 64, y: bounds.midY))
            let beforeDrag = panel.frame
            let bodyBeforeDrag = try paintedBody()
            try click(NSPoint(x: 64, y: 50))
            try await Task.sleep(nanoseconds: 300_000_000)
            let delta = NSPoint(x: bounds.maxX - 128 - beforeDrag.minX,
                                y: bounds.minY - beforeDrag.minY)
            try send(.leftMouseDown, NSPoint(x: 64, y: 125))
            try send(.leftMouseDragged, NSPoint(x: 64 + delta.x, y: 125 + delta.y))
            try send(.leftMouseUp, NSPoint(x: 64, y: 125))
            try await Task.sleep(nanoseconds: 300_000_000)
            guard panel.frame.size == NSSize(width: 228, height: 186),
                  abs(panel.frame.maxX - bounds.maxX) < 1,
                  abs(panel.frame.minY - bounds.minY) < 1 else {
                fputs("Expanded drag snapped away from edge: \(panel.frame)\n", stderr)
                throw Failure.invalidState
            }
            let draggedBody = try paintedBody()
            guard abs(draggedBody.minX - bodyBeforeDrag.minX - delta.x) <= 1,
                  abs(draggedBody.minY - bodyBeforeDrag.minY - delta.y) <= 1 else {
                fputs("Expanded drag moved pet unexpectedly: before=\(bodyBeforeDrag), after=\(draggedBody), delta=\(delta)\n", stderr)
                throw Failure.invalidState
            }
            if let path = ProcessInfo.processInfo.environment["HOURLY_EDGE_SCREENSHOT"], let view = panel.contentView,
               let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                view.cacheDisplay(in: view.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
            // The saved location is the animal anchor, not the larger card.
            let restored = FloatingPetWindowController(model: FloatingPetModel())
            restored.showWindow(nil)
            guard let restoredPanel = restored.window,
                  restoredPanel.frame.size == NSSize(width: 128, height: 84),
                  abs(restoredPanel.frame.minX - (bounds.maxX - 128)) < 1,
                  abs(restoredPanel.frame.minY - bounds.minY) < 1 else {
                fputs("Reopening lost the animal anchor: \(String(describing: restored.window?.frame))\n", stderr)
                throw Failure.invalidState
            }
            restored.close()
            // Both privacy buttons stay visible and clickable in the narrow
            // header when the animal sits on the right and the card opens up.
            step = "interact with the card near the bottom edge"
            try click(NSPoint(x: 27, y: 48))
            try await Task.sleep(nanoseconds: 100_000_000)
            guard model.showNumbers else { fputs("Amount toggle missed\n", stderr); throw Failure.invalidState }
            try click(NSPoint(x: 70, y: 48))
            try await Task.sleep(nanoseconds: 100_000_000)
            guard model.showTime else { fputs("Time toggle missed\n", stderr); throw Failure.invalidState }
            try click(NSPoint(x: 27, y: 48))
            try click(NSPoint(x: 70, y: 48))
            try await Task.sleep(nanoseconds: 100_000_000)
            guard !model.showNumbers && !model.showTime else { throw Failure.invalidState }
            // Pause/resume remain usable when the card opens upward.
            try click(NSPoint(x: 32, y: 102))
            try await waitFor(.paused, model: model)
            try click(NSPoint(x: 32, y: 102))
            try await waitFor(.recording, model: model)
            try click(NSPoint(x: 164, y: 57))
            try await Task.sleep(nanoseconds: 300_000_000)
            guard abs(panel.frame.minX - (bounds.maxX - 128)) < 1,
                  abs(panel.frame.minY - bounds.minY) < 1,
                  panel.frame.size == NSSize(width: 128, height: 84) else { throw Failure.invalidState }
            // Hover keeps the tab tucked, dragging repositions it, and a
            // click anywhere on the tab reveals the compact mascot.
            step = "dock at the right edge"
            let dockAnchor = NSRect(x: bounds.maxX - 128, y: floor(bounds.midY) - 42, width: 128, height: 84)
            panel.setFrame(dockAnchor, display: true)
            controller.setEdgeAutoHide(true)
            try await waitUntilDocked()
            var handle = PetDockEdge.right.handle(in: dockAnchor)
            guard controller.isTucked, panel.frame == handle else {
                fputs("Expected right-edge tab at \(handle), actual \(panel.frame)\n", stderr)
                throw Failure.invalidState
            }
            step = "hover over and drag the tab"
            pointer = NSPoint(x: handle.midX, y: handle.midY)
            controller.handleHover(true)
            try await Task.sleep(for: .milliseconds(200))
            guard controller.isTucked, panel.frame == handle, !model.detailsOpen else {
                fputs("Hover expanded the dock\n", stderr)
                throw Failure.invalidState
            }
            try send(.leftMouseDown, NSPoint(x: 19, y: 46))
            try send(.leftMouseDragged, NSPoint(x: 19, y: 76))
            try send(.leftMouseUp, NSPoint(x: 19, y: 46))
            handle = handle.offsetBy(dx: 0, dy: 30)
            guard controller.isTucked, panel.frame == handle, !model.detailsOpen else {
                fputs("Dragging along the edge moved or opened the wrong frame: \(panel.frame)\n", stderr)
                throw Failure.invalidState
            }
            try await Task.sleep(for: .milliseconds(100))
            step = "click the mascot artwork and let it return"
            pointer = NSPoint(x: handle.midX, y: handle.midY)
            try click(NSPoint(x: 19, y: 46))
            try await Task.sleep(for: .milliseconds(650))
            controller.handleHover(true)
            guard !controller.isTucked, !model.detailsOpen, panel.frame.size == NSSize(width: 128, height: 84),
                  panel.frame.maxX == bounds.maxX else {
                fputs("Clicking the artwork must show only the compact pet\n", stderr)
                throw Failure.invalidState
            }
            let bodyAfterReveal = try paintedBody()
            guard bodyAfterReveal.midX < handle.midX else { throw Failure.invalidState }

            step = "redock after leaving the compact mascot"
            pointer = NSPoint(x: -10_000, y: -10_000)
            controller.handleHover(false)
            try await waitUntilDocked()
            guard panel.frame == handle else { throw Failure.invalidState }

            step = "click the tab background beside the artwork"
            pointer = NSPoint(x: handle.minX + 4, y: handle.minY + 35)
            try click(NSPoint(x: 4, y: 35))
            try await Task.sleep(for: .milliseconds(650))
            guard !controller.isTucked, panel.frame.size == NSSize(width: 128, height: 84)
            else { throw Failure.invalidState }
            pointer = NSPoint(x: -10_000, y: -10_000)
            controller.handleHover(false)
            try await waitUntilDocked()

            step = "open details temporarily from the dock"
            pointer = NSPoint(x: handle.midX, y: handle.midY)
            try click(NSPoint(x: 19, y: 13))
            try await Task.sleep(for: .milliseconds(650))
            try click(NSPoint(x: 64, y: 50))
            try await Task.sleep(for: .milliseconds(200))
            guard !controller.isTucked, model.detailsOpen, panel.frame.size == NSSize(width: 228, height: 152)
            else { throw Failure.invalidState }
            pointer = NSPoint(x: -10_000, y: -10_000)
            controller.handleHover(false)
            try await waitUntilDocked()
            guard panel.frame == handle else { throw Failure.invalidState }

            step = "drag the tab away from the edge"
            try send(.leftMouseDown, NSPoint(x: 19, y: 46))
            try send(.leftMouseDragged, NSPoint(x: -105, y: 46))
            pointer = NSPoint(x: handle.midX - 124, y: handle.midY)
            try send(.leftMouseUp, NSPoint(x: 19, y: 46))
            controller.handleHover(true)
            guard !controller.isTucked, !model.detailsOpen, panel.frame.size == NSSize(width: 128, height: 84) else {
                fputs("Dragging away from the edge expanded the details\n", stderr)
                throw Failure.invalidState
            }
            print("FLOATING_WINDOW_EVENTS_OK")
        } catch {
            fputs("Isolated floating window event check failed (\(step)): \(error)\n", stderr)
            exit(1)
        }
    }
}
