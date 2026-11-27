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
        throw Failure.timedOut
    }

    @MainActor static func main() async {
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
            let controller = FloatingPetWindowController(model: model)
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
            // A drag must move even with one coalesced move event, and must
            // not also act as a click and pin the panel open on mouse-up.
            let initial = panel.frame.origin
            try send(.leftMouseDown, NSPoint(x: 64, y: 50))
            try send(.leftMouseDragged, NSPoint(x: 84, y: 60))
            try send(.leftMouseUp, NSPoint(x: 64, y: 50))
            try await Task.sleep(nanoseconds: 300_000_000)
            guard abs(panel.frame.origin.x - initial.x - 20) < 1,
                  abs(panel.frame.origin.y - initial.y - 10) < 1,
                  !model.pinned, panel.frame.size == NSSize(width: 128, height: 84)
            else { throw Failure.invalidState }
            // Click the collapsed animal to pin open, then the primary button.
            try click(NSPoint(x: 64, y: 50))
            try await Task.sleep(nanoseconds: 300_000_000)
            guard panel.frame.size == NSSize(width: 228, height: 140) else { throw Failure.invalidState }
            try click(NSPoint(x: 16, y: 13))
            try await waitFor(.paused, model: model)
            guard try await bridge.dashboard().collector.manualPaused else { throw Failure.invalidState }
            try click(NSPoint(x: 16, y: 13))
            try await waitFor(.recording, model: model)
            guard try await !bridge.dashboard().collector.manualPaused else { throw Failure.invalidState }

            // Opening at the right screen edge should keep the pet under the
            // same pointer location instead of shifting it away on hover.
            try click(NSPoint(x: 41, y: 120))
            try await Task.sleep(nanoseconds: 300_000_000)
            guard let screen = NSScreen.main, panel.frame.size == NSSize(width: 128, height: 84)
            else { throw Failure.invalidState }
            panel.setFrameOrigin(NSPoint(x: screen.visibleFrame.maxX - 128 - 24, y: screen.visibleFrame.midY))
            let petCenter = panel.frame.minX + 64
            try click(NSPoint(x: 64, y: 50))
            try await Task.sleep(nanoseconds: 300_000_000)
            guard panel.frame.size == NSSize(width: 228, height: 140),
                  abs(panel.frame.minX + 187 - petCenter) < 1
            else { throw Failure.invalidState }
            print("FLOATING_WINDOW_EVENTS_OK")
        } catch {
            fputs("Isolated floating window event check failed: \(error)\n", stderr)
            exit(1)
        }
    }
}
