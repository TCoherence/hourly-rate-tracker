// Build with macos/Sources/FloatingPet.swift. Only mascot artwork is rendered.
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

private struct PetDockDemoFrame: View {
    let pose: DonkeyPose
    let elapsed: TimeInterval

    private let ink = Color(red: 0.98, green: 0.92, blue: 0.86)
    private let muted = Color(red: 0.76, green: 0.68, blue: 0.62)
    private let coral = Color(red: 0.99, green: 0.60, blue: 0.48)
    private let edge = PetDockEdge.right
    private let stageSize = CGSize(width: 128, height: 84)

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("小驴想下班")
                .font(.system(size: 58, weight: .black))
                .foregroundStyle(ink)
            Text("下班这事儿，它比我积极。")
                .font(.system(size: 27, weight: .medium))
                .foregroundStyle(muted)
                .padding(.top, 14)
            stage
                .padding(.top, 48)
            Text("小驴浮窗 · Mac 开发预览")
                .font(.system(size: 19, weight: .medium))
                .foregroundStyle(muted)
                .padding(.top, 22)
        }
        .frame(width: 504)
        .frame(width: 600, height: 750)
        .background(Color(red: 0.11, green: 0.09, blue: 0.09))
    }

    private var stage: some View {
        let handle = edge.handle(in: CGRect(origin: .zero, size: stageSize))
        let outline = RoundedRectangle(cornerRadius: 28)
        return outline
            .fill(Color(red: 0.19, green: 0.145, blue: 0.13))
            .overlay(outline.strokeBorder(coral.opacity(0.35), lineWidth: 2))
            .overlay(alignment: .trailing) {
                Capsule().fill(coral.opacity(0.8))
                    .frame(width: 3, height: 230)
            }
            .overlay(alignment: .topTrailing) {
                PetEdgeArtwork(edge: edge, pose: pose, elapsed: elapsed,
                               mascotCenter: CGPoint(x: 43, y: 37),
                               handleCenter: CGPoint(x: handle.midX, y: stageSize.height - handle.midY))
                    .frame(width: stageSize.width, height: stageSize.height)
                    .scaleEffect(3.6, anchor: .topTrailing)
            }
            .frame(height: 312)
    }
}

@main struct RenderPetDockDemo {
    @MainActor static func main() {
        guard CommandLine.arguments.count == 2 else {
            fatalError("Pass a path for the rendered GIF.")
        }
        let destination = URL(fileURLWithPath: CommandLine.arguments[1])
        let duration = PetEdgeMotion.tuckDuration
        let motionFrames = 14
        var frames: [(pose: DonkeyPose, elapsed: TimeInterval, delay: TimeInterval)] = [
            (.typingUp, 0, 0.38), (.typingDown, 0, 0.36),
            (.typingUp, 0, 0.38), (.typingDown, 0, 0.36),
        ]
        for frame in 1..<motionFrames {
            frames.append((.typingDown, duration * Double(frame) / Double(motionFrames), 0.07))
        }
        frames.append((.typingDown, duration, 1.35))
        for frame in (1..<motionFrames).reversed() {
            frames.append((.typingUp, duration * Double(frame) / Double(motionFrames), 0.05))
        }

        guard let gif = CGImageDestinationCreateWithURL(destination as CFURL, UTType.gif.identifier as CFString, frames.count, nil) else {
            fatalError("Cannot create GIF.")
        }
        CGImageDestinationSetProperties(gif, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for frame in frames {
            let renderer = ImageRenderer(content: PetDockDemoFrame(pose: frame.pose, elapsed: frame.elapsed)
                .environment(\.colorScheme, .dark))
            guard let image = renderer.cgImage else { fatalError("Cannot render the mascot.") }
            CGImageDestinationAddImage(gif, image, [kCGImagePropertyGIFDictionary: [
                kCGImagePropertyGIFDelayTime: frame.delay,
            ]] as CFDictionary)
        }
        guard CGImageDestinationFinalize(gif) else { fatalError("Cannot write GIF.") }
    }
}
