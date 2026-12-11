// Compiled against test-only visibility copies of the production Swift views
// and delegate. The backend is a disposable Python service with fake VPN data.
import AppKit
import SwiftUI

@main struct FloatingButtonIntegration {
    enum Failure: Error { case missingButton, actionTimedOut, invalidState }

    @MainActor static func pressButton(_ title: String, in view: FloatingPetView) throws {
        var matches: [@MainActor () -> Void] = []
        func walk(_ value: Any, depth: Int) {
            guard depth < 40 else { return }
            let mirror = Mirror(reflecting: value)
            let name = String(reflecting: mirror.subjectType)
            if name.hasPrefix("SwiftUI.Button<SwiftUI.Text>") {
                let label = mirror.descendant("label", "storage", "verbatim") as? String
                if label == title, let action = mirror.descendant("action", "closure") as? @MainActor () -> Void {
                    matches.append(action)
                }
                return
            }
            for child in mirror.children { walk(child.value, depth: depth + 1) }
        }
        // Start at the controls so outer layout modifiers cannot push the
        // button beyond the traversal limit. Window tests exercise the layout.
        walk(view.expandedDetails, depth: 0)
        guard matches.count == 1 else { throw Failure.missingButton }
        // Execute the action stored in the actual SwiftUI Button, rather than
        // calling ServiceBridge.setPaused directly. This is not a mouse click.
        matches[0]()
    }

    @MainActor static func waitFor(_ status: PetTrackingStatus, model: FloatingPetModel) async throws {
        for _ in 0..<100 {
            if model.status == status && !model.isBusy { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        throw Failure.actionTimedOut
    }

    @MainActor static func main() async {
        do {
            guard CommandLine.arguments.count == 2 else { throw Failure.invalidState }
            _ = NSApplication.shared
            let bridge = ServiceBridge(directory: URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true))
            let delegate = AppDelegate()
            delegate.client = bridge
            delegate.apply(try await bridge.dashboard())
            let model = delegate.model
            model.onTogglePause = { [weak delegate] in delegate?.togglePause() }
            model.detailsOpen = true
            let view = FloatingPetView(model: model, onExpand: { _ in }, onDrag: { _ in }, onDragEnd: {})
            guard model.status == .recording, model.workStage == "ready" else { throw Failure.invalidState }
            try pressButton(PetPrimaryAction.pause.compactTitle, in: view)
            try await waitFor(.paused, model: model)
            let paused = try await bridge.dashboard()
            guard paused.collector.manualPaused, model.workStage == nil else { throw Failure.invalidState }
            try pressButton(PetPrimaryAction.resume.compactTitle, in: view)
            try await waitFor(.recording, model: model)
            let resumed = try await bridge.dashboard()
            guard !resumed.collector.manualPaused, model.workStage == "ready" else { throw Failure.invalidState }
            print("FLOATING_BUTTON_OK")
        } catch {
            fputs("Isolated floating button check failed: \(error)\n", stderr)
            exit(1)
        }
    }
}
