// Renders only synthetic artwork in an offscreen window; no service or work data.
import AppKit
import SwiftUI

@main struct DonkeyAnimationRender {
    @MainActor static func main() {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: -10000, y: -10000, width: 88, height: 46),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        let host = NSHostingView(rootView: DonkeyPoseArtwork(pose: .typingUp).frame(width: 88, height: 46))
        window.contentView = host
        window.orderFrontRegardless()

        func alphaTotal() -> Int {
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
                fatalError("Could not capture the synthetic artwork")
            }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            var total = 0
            for y in 0..<bitmap.pixelsHigh {
                for x in 0..<bitmap.pixelsWide {
                    var components = [Int](repeating: 0, count: 4)
                    bitmap.getPixel(&components, atX: x, y: y)
                    total += components[3]
                }
            }
            return total
        }

        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        let baseline = alphaTotal()
        precondition(baseline > 100_000, "The synthetic artwork did not render")
        precondition(DonkeyArtwork.image(pose: .typingUp)?.tiffRepresentation !=
                     DonkeyArtwork.image(pose: .typingDown)?.tiffRepresentation,
                     "The two typing poses must remain distinct")

        // Sample during each former 180 ms fade, not just after it has ended.
        for pose in [DonkeyPose.typingDown, .typingUp, .typingDown] {
            withAnimation(.easeInOut(duration: 0.18)) {
                host.rootView = DonkeyPoseArtwork(pose: pose).frame(width: 88, height: 46)
            }
            for _ in 0..<4 {
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.04))
                let alpha = alphaTotal()
                precondition(Double(alpha) > Double(baseline) * 0.97,
                             "Artwork faded while changing typing poses")
            }
        }
        window.close()
        print("DONKEY_ANIMATION_RENDER_OK")
    }
}
