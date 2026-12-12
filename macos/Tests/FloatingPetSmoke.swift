// Standalone mock-only test entry point. It does not start or contact a service.
import AppKit
import Foundation

@main struct FloatingPetSmoke {
    @MainActor static func main() {
        _ = NSApplication.shared
        let model = FloatingPetModel()
        precondition(model.status == .unknown)
        for interval: TimeInterval in [4, 8, 16, 32] {
            let playback = PetPlayback(seconds: interval * 2 + 0.5, mood: .work, stage: "ready", reducedMotion: false, interval: interval)
            precondition(playback.time == interval + 0.5 && playback.stage == nil)
            precondition(DonkeyPose.forTime(playback.time, mood: .work, reducedMotion: false, interval: interval) == .lookLeft)
            precondition(DonkeyPose.forTime(interval * 2, mood: .rest, reducedMotion: false, interval: interval) == .phone)
            precondition(PetPlayback(seconds: interval, mood: .work, stage: "tired", reducedMotion: false, interval: interval).stage == "tired")
        }
        for stage in ["ready", "tired", "spent"] {
            let frames = (0..<6).map { PetPlayback(seconds: Double($0 * 8) + 0.5, mood: .work, stage: stage, reducedMotion: false) }
            precondition(frames.map(\.stage) == [nil, stage, nil, stage, nil, stage])
            precondition(frames.map(\.time) == [0.5, 0.5, 8.5, 8.5, 16.5, 16.5])
            for mood in [DonkeyMood.sleep, .rest, .neutral] {
                precondition(PetPlayback(seconds: 9, mood: mood, stage: stage, reducedMotion: false).stage == nil)
            }
            precondition(PetPlayback(seconds: 9, mood: .work, stage: stage, reducedMotion: true).stage == nil)
        }
        precondition(!model.showNumbers && !model.showTime)

        // Unknown service data must not show stale values even after the user
        // has explicitly revealed both categories in the floating window.
        let fakeValue = "example-only-987654"
        precondition(PetPrivacyDisplay.value(fakeValue, reveal: true, status: .unknown) == "—")
        precondition(PetPrivacyDisplay.value(fakeValue, reveal: false, status: .recording) == "***")
        precondition(PetPrivacyDisplay.value(fakeValue, reveal: true, status: .recording) == fakeValue)
        precondition(PetPrivacyDisplay.value(nil, reveal: true, status: .recording) == "—")

        PetLanguage.setPreference("en")
        model.rateChange = 25
        model.workChange = 17.5
        model.status = .recording
        model.showNumbers = true
        precondition(model.visibleRateChange?.text == "+25%" && model.visibleRateChange?.tone == .favorable)
        precondition(model.visibleWorkChange == nil)
        model.showNumbers = false
        model.showTime = true
        precondition(model.visibleRateChange == nil)
        precondition(model.visibleWorkChange?.text == "+17.5%" && model.visibleWorkChange?.tone == .unfavorable)
        model.workChange = -12.5
        precondition(model.visibleWorkChange?.text == "-12.5%" && model.visibleWorkChange?.tone == .favorable)
        model.workChange = 0
        precondition(model.visibleWorkChange?.text == "0%" && model.visibleWorkChange?.tone == .neutral)
        model.status = .unknown
        precondition(model.visibleWorkChange == nil)
        model.status = .recording
        model.workChange = .infinity
        precondition(model.visibleWorkChange == nil)
        model.showTime = false
        PetLanguage.setPreference("system")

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
        precondition(DonkeyPose.forTime(0, mood: .work, reducedMotion: false) == .typingUp)
        precondition(DonkeyPose.forTime(0.5, mood: .work, reducedMotion: false) == .typingDown)
        precondition(DonkeyPose.forTime(9, mood: .work, reducedMotion: false) == .lookLeft)
        precondition(DonkeyPose.forTime(11, mood: .work, reducedMotion: false) == .lookRight)
        precondition(DonkeyPose.forTime(15, mood: .work, reducedMotion: false) == .worried)
        precondition(DonkeyPose.forTime(16, mood: .work, reducedMotion: false) == .writingUp)
        precondition(DonkeyPose.forTime(16.5, mood: .work, reducedMotion: false) == .writingDown)
        precondition(DonkeyPose.forTime(24, mood: .work, reducedMotion: false) == .typingUp)
        precondition(DonkeyPose.forTime(8, mood: .rest, reducedMotion: false) == .coffee)
        precondition(DonkeyPose.forTime(16, mood: .rest, reducedMotion: false) == .phone)
        precondition(DonkeyPose.forTime(24, mood: .rest, reducedMotion: false) == .stretchUp)
        precondition(DonkeyPose.forTime(25, mood: .rest, reducedMotion: false) == .stretchDown)
        precondition(DonkeyPose.forTime(32, mood: .rest, reducedMotion: false) == .resting)
        precondition(DonkeyPose.forTime(15, mood: .work, reducedMotion: true) == .typingUp)
        precondition(DonkeyPose.forTime(25, mood: .rest, reducedMotion: true) == .resting)
        precondition(DonkeyPose.forTime(12, mood: .sleep, reducedMotion: false) == .sleep)
        for pose in DonkeyPose.allCases { precondition(DonkeyArtwork.image(pose: pose) != nil) }
        precondition(DonkeyArtwork.image(pose: .lookLeft)?.tiffRepresentation != DonkeyArtwork.image(pose: .lookRight)?.tiffRepresentation)
        precondition(DonkeyArtwork.image(pose: .coffee)?.tiffRepresentation != DonkeyArtwork.image(pose: .phone)?.tiffRepresentation)
        precondition(DonkeyArtwork.image(pose: .writingUp)?.tiffRepresentation != DonkeyArtwork.image(pose: .writingDown)?.tiffRepresentation)
        precondition(DonkeyArtwork.image(pose: .stretchUp)?.tiffRepresentation != DonkeyArtwork.image(pose: .stretchDown)?.tiffRepresentation)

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
        model.closeDetails()
        // Hiding/reopening the pet does not overwrite authenticated shared
        // display choices; service disconnection explicitly hides in delegate.
        precondition(model.showNumbers && model.showTime)

        let controller = FloatingPetWindowController(model: model)
        precondition(controller.window is NSPanel)
        precondition(controller.window?.level == .floating)
        precondition(controller.window?.isOpaque == false)
        precondition(controller.window?.hasShadow == false)
        print("Floating pet privacy and state checks passed")
    }
}
