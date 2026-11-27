// Standalone mock-only test entry point. It does not start or contact a service.
import AppKit
import Foundation

@main struct FloatingPetSmoke {
    @MainActor static func main() {
        _ = NSApplication.shared
        let model = FloatingPetModel()
        precondition(model.status == .unknown)
        precondition(!model.showNumbers && !model.showTime)

        // Unknown service data must not show stale values even after the user
        // has explicitly revealed both categories in the floating window.
        let fakeValue = "example-only-987654"
        precondition(PetPrivacyDisplay.value(fakeValue, reveal: true, status: .unknown) == "—")
        precondition(PetPrivacyDisplay.value(fakeValue, reveal: false, status: .recording) == "***")
        precondition(PetPrivacyDisplay.value(fakeValue, reveal: true, status: .recording) == fakeValue)
        precondition(PetPrivacyDisplay.value(nil, reveal: true, status: .recording) == "—")

        precondition(!PetTrackingStatus.unknown.canTogglePause)
        precondition(!PetTrackingStatus.disabled.canTogglePause)
        precondition(PetTrackingStatus.recording.canTogglePause)
        precondition(PetTrackingStatus.paused.canTogglePause)
        precondition(PetTrackingStatus.nightPaused.canTogglePause)
        precondition(PetTrackingStatus.disconnected.canTogglePause)
        precondition(PetTrackingStatus.recording.mood == .work)
        precondition(PetTrackingStatus.paused.mood == .rest)
        precondition(PetTrackingStatus.nightPaused.mood == .sleep)
        precondition(DonkeyArtwork.image(.sleep) != nil)

        // Starting tracking is separate from ending a manual pause. A stale
        // or unknown state must never offer an action that changes the timer.
        precondition(PetPrimaryAction.resolve(status: .disabled, isTrackingEnabled: false,
                                              canEnableTracking: true) == .enableTracking)
        precondition(PetPrimaryAction.resolve(status: .disabled, isTrackingEnabled: false,
                                              canEnableTracking: false) == .openSettings)
        precondition(PetPrimaryAction.resolve(status: .paused, isTrackingEnabled: false,
                                              canEnableTracking: true) == .endPause)
        precondition(PetPrimaryAction.resolve(status: .paused, isTrackingEnabled: true,
                                              canEnableTracking: true) == .resume)
        precondition(PetPrimaryAction.resolve(status: .unknown, isTrackingEnabled: false,
                                              canEnableTracking: true) == .unavailable)
        precondition(PetPrimaryAction.resolve(status: .nightPaused, isTrackingEnabled: true,
                                              canEnableTracking: true) == .pause)

        model.showNumbers = true
        model.showTime = true
        model.resetPrivacy()
        precondition(!model.showNumbers && !model.showTime)

        let controller = FloatingPetWindowController(model: model)
        precondition(controller.window is NSPanel)
        precondition(controller.window?.level == .floating)
        precondition(controller.window?.isOpaque == false)
        precondition(controller.window?.hasShadow == false)
        print("Floating pet privacy and state checks passed")
    }
}
