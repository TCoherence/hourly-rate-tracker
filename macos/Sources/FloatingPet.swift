import AppKit
import ImageIO
import SwiftUI

/// The explicit preference is shared with the local dashboard. `system`
/// remains dynamic so the native surface follows macOS language changes.
enum PetLanguage {
    private(set) static var preference = "system"

    static var isChinese: Bool {
        if preference == "zh" { return true }
        if preference == "en" { return false }
        return (Locale.preferredLanguages.first?.lowercased() ?? "en").hasPrefix("zh")
    }

    @discardableResult static func setPreference(_ value: String) -> Bool {
        guard ["system", "zh", "en"].contains(value) else { return false }
        preference = value
        return true
    }
}

private func petText(_ chinese: String, _ english: String) -> String {
    PetLanguage.isChinese ? chinese : english
}

enum PetTrackingStatus: Equatable {
    case recording, paused, nightPaused, disconnected, disabled, unknown

    var text: String {
        switch self {
        case .recording: return petText("正在记录", "Tracking")
        case .paused: return petText("已手动暂停", "Paused")
        case .nightPaused: return petText("夜间自动暂停", "Night pause")
        case .disconnected: return petText("VPN 未连接", "VPN disconnected")
        case .disabled: return petText("计时未开启", "Tracking disabled")
        case .unknown: return petText("状态未知", "Status unknown")
        }
    }

    var mood: DonkeyMood {
        switch self {
        case .recording: return .work
        case .paused: return .rest
        case .nightPaused: return .sleep
        case .disconnected, .disabled, .unknown: return .neutral
        }
    }

    var canTogglePause: Bool { self != .disabled && self != .unknown }
}

enum PetPrivacyDisplay {
    struct Comparison {
        enum Tone { case favorable, unfavorable, neutral }
        let text: String
        let tone: Tone
    }

    static func value(_ value: String?, reveal: Bool, status: PetTrackingStatus) -> String {
        if status == .unknown { return "—" }
        return reveal ? (value ?? "—") : "***"
    }

    static func comparison(_ percent: Double?, reveal: Bool, status: PetTrackingStatus,
                           higherIsBetter: Bool) -> Comparison? {
        guard reveal, status != .unknown, let percent, percent.isFinite else { return nil }
        let locale = Locale(identifier: PetLanguage.isChinese ? "zh-CN" : "en")
        let text = (percent / 100).formatted(.percent.locale(locale)
            .precision(.fractionLength(0...1)).sign(strategy: .always(includingZero: false)))
        let tone: Comparison.Tone
        if text.hasPrefix("+") { tone = higherIsBetter ? .favorable : .unfavorable }
        else if text.hasPrefix("-") || text.hasPrefix("−") { tone = higherIsBetter ? .unfavorable : .favorable }
        else { tone = .neutral }
        return Comparison(text: text, tone: tone)
    }
}

enum PetPrimaryAction: Equatable {
    case pause, resume, endPause, enableTracking, openSettings, unavailable

    static func resolve(status: PetTrackingStatus, isTrackingEnabled: Bool,
                        canEnableTracking: Bool) -> PetPrimaryAction {
        switch status {
        case .unknown: return .unavailable
        case .paused: return isTrackingEnabled ? .resume : .endPause
        case .disabled: return canEnableTracking ? .enableTracking : .openSettings
        case .recording, .nightPaused, .disconnected: return .pause
        }
    }

    var title: String {
        switch self {
        case .pause: return petText("暂停计时", "Pause")
        case .resume: return petText("恢复计时", "Resume")
        case .endPause: return petText("结束暂停", "End pause")
        case .enableTracking: return petText("开启计时", "Start tracking")
        case .openSettings: return petText("设置计时", "Set up tracking")
        case .unavailable: return petText("状态未知", "Status unknown")
        }
    }

    /// The floating panel is deliberately narrower than the menu-bar menu.
    /// Keep the full title for accessibility and use a short visible label.
    var compactTitle: String {
        switch self {
        case .pause: return petText("暂停", "Pause")
        case .resume: return petText("恢复", "Resume")
        case .endPause: return petText("结束暂停", "End pause")
        case .enableTracking: return petText("开启", "Start")
        case .openSettings: return petText("设置计时", "Set up")
        case .unavailable: return petText("状态未知", "Unknown")
        }
    }

    var help: String {
        switch self {
        case .pause, .resume: return petText("暂停后仍会检测 VPN 状态", "VPN detection continues while paused")
        case .endPause: return petText("结束暂停后，仍需在设置中开启 VPN 计时", "Ending this pause does not enable VPN tracking")
        case .enableTracking: return petText("开启后按 VPN 状态和暂停规则计时", "Tracking follows VPN status and pause rules")
        case .openSettings: return petText("请先在设置中配置可用的 VPN 来源", "Configure a usable VPN source in Settings first")
        case .unavailable: return petText("请等待重新读取状态", "Wait until the status is available")
        }
    }
}

enum PetDockEdge {
    case left, right, top, bottom

    var isHorizontal: Bool { self == .top || self == .bottom }

    func handle(in anchor: NSRect) -> NSRect {
        switch self {
        case .left: return NSRect(x: anchor.minX, y: anchor.midY - 33, width: 38, height: 66)
        case .right: return NSRect(x: anchor.maxX - 38, y: anchor.midY - 33, width: 38, height: 66)
        case .top: return NSRect(x: anchor.midX - 37, y: anchor.maxY - 32, width: 74, height: 32)
        case .bottom: return NSRect(x: anchor.midX - 37, y: anchor.minY, width: 74, height: 32)
        }
    }

    var expandChevron: String {
        switch self {
        case .left: return "chevron.right"
        case .right: return "chevron.left"
        case .top: return "chevron.down"
        case .bottom: return "chevron.up"
        }
    }

    func towardEdge(_ distance: CGFloat) -> CGSize {
        switch self {
        case .left: return CGSize(width: -distance, height: 0)
        case .right: return CGSize(width: distance, height: 0)
        case .top: return CGSize(width: 0, height: -distance)
        case .bottom: return CGSize(width: 0, height: distance)
        }
    }
}

fileprivate struct PetTuck {
    let edge: PetDockEdge
    let start: Date
    let pose: DonkeyPose
}

fileprivate struct PetReveal {
    let edge: PetDockEdge
    let start: Date
    let handleCenter: CGPoint
}

enum PetEdgeMotion {
    static let tuckDuration = 0.68
    static let revealDuration = 0.50
}

struct PetPalette: Equatable {
    let surface: String
    let text: String
    let accent: String

    static func color(_ hex: String) -> Color {
        let rgb = UInt32(hex.dropFirst(), radix: 16) ?? 0
        return Color(red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255)
    }
}

struct PetRaster {
    let still: NSImage
    let animation: NSImage?
    let isGIF: Bool

    init?(data: Data, animated: Bool) {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let frame = CGImageSourceCreateImageAtIndex(source, 0, nil),
              (1...1024).contains(frame.width), (1...1024).contains(frame.height) else { return nil }
        still = NSImage(cgImage: frame, size: NSSize(width: frame.width, height: frame.height))
        isGIF = animated
        if animated, CGImageSourceGetCount(source) > 1, let bitmap = NSBitmapImageRep(data: data) {
            let image = NSImage(size: bitmap.size)
            image.addRepresentation(bitmap)
            animation = image
        } else { animation = nil }
    }
}

struct PetSkin {
    let poses: [String: PetRaster]
    var variants: [String: [PetRaster]] = [:]

    func image(for key: String, reduceMotion: Bool, at seconds: TimeInterval? = nil,
               interval: TimeInterval = 8) -> PetRaster? {
        guard let pose = poses[key] else { return poses["idle"] }
        if reduceMotion { return pose.isGIF ? poses["idle"] : pose }
        if let seconds, let alternatives = variants[key], !alternatives.isEmpty {
            let slot = Int(max(0, seconds) / interval) % (1 + alternatives.count)
            if slot > 0 { return alternatives[slot - 1] }
        }
        return pose
    }
}

/// Interleave a milestone with the normal work slots. Keep the
/// time within each slot so the native typing and writing frames still move.
struct PetPlayback {
    let time: TimeInterval
    let stage: String?

    init(seconds: TimeInterval, mood: DonkeyMood, stage: String?, reducedMotion: Bool, interval: TimeInterval = 8) {
        guard mood == .work, !reducedMotion, let stage, ["ready", "tired", "spent"].contains(stage) else {
            self.time = seconds
            self.stage = nil
            return
        }
        let slot = Int(seconds / interval)
        self.time = Double(slot / 2) * interval + seconds.truncatingRemainder(dividingBy: interval)
        self.stage = slot % 2 == 1 ? stage : nil
    }
}

private struct AnimatedPetImage: NSViewRepresentable {
    let image: NSImage

    private final class FittedImageView: NSImageView {
        override var intrinsicContentSize: NSSize {
            NSSize(width: NSView.noIntrinsicMetric, height: NSView.noIntrinsicMetric)
        }
    }

    func makeNSView(context: Context) -> NSImageView {
        let view = FittedImageView()
        view.imageScaling = .scaleProportionallyUpOrDown
        return view
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSImageView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 0, height: proposal.height ?? 0)
    }

    func updateNSView(_ view: NSImageView, context: Context) {
        if view.image !== image {
            view.animates = false
            view.image = image
            view.animates = true
        }
    }
}

@MainActor final class FloatingPetModel: ObservableObject {
    // Trigger a fresh SwiftUI rendering when the shared language changes.
    @Published var languageRevision = 0
    @Published var colorMode: ColorScheme?
    @Published var palettes: [String: PetPalette] = [:]
    @Published var skin: PetSkin?
    @Published var workStage: String?
    @Published var actionInterval: TimeInterval = 8
    @Published var status: PetTrackingStatus = .unknown
    @Published var actualRate: String?
    @Published var theoreticalRate: String?
    @Published var rateChange: Double?
    @Published var workHours: String?
    @Published var standardHours: String?
    @Published var workChange: Double?
    @Published var isBusy = false
    @Published var isTrackingEnabled = false
    @Published var canEnableTracking = false
    // Fail closed until the authenticated shared display state is received.
    @Published var showNumbers = false
    @Published var showTime = false
    @Published var privacyBusy = false
    @Published var privacyAvailable = false
    @Published fileprivate var detailsOpen = false
    @Published fileprivate var petOnRight = false
    @Published fileprivate var petOnBottom = false
    @Published fileprivate var dockEdge: PetDockEdge?
    @Published fileprivate var revealedFromEdge = false
    @Published fileprivate var tucking: PetTuck?
    @Published fileprivate var revealing: PetReveal?
    fileprivate var dragging = false
    var onTogglePause: (() -> Void)?
    var onEnableTracking: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onOpenDashboard: (() -> Void)?
    var onHide: (() -> Void)?
    var onPrivacyChange: ((Bool?, Bool?) -> Void)?

    var visibleRateChange: PetPrivacyDisplay.Comparison? {
        PetPrivacyDisplay.comparison(rateChange, reveal: showNumbers, status: status, higherIsBetter: true)
    }

    var visibleWorkChange: PetPrivacyDisplay.Comparison? {
        PetPrivacyDisplay.comparison(workChange, reveal: showTime, status: status, higherIsBetter: false)
    }

    func closeDetails() { detailsOpen = false }
}

private final class PetPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor final class FloatingPetWindowController: NSWindowController {
    private static let collapsedOriginKey = "hourly.floatingPet.collapsedOrigin"
    private static let edgeHideKey = "hourly.floatingPet.edgeHide"
    private let model: FloatingPetModel
    private let collapsed = NSSize(width: 128, height: 84)
    private let expanded = NSSize(width: 228, height: 152)
    // When the pet is at the bottom, the details are above its header. Extra
    // height preserves room for the controls and the animal's exact anchor.
    private let expandedUp = NSSize(width: 228, height: 186)
    private var dragOrigin: NSPoint?
    // Preserve the collapsed position relative to the expanded panel. This
    // also follows a drag of the expanded panel without accumulating drift.
    private var collapsedOffset: NSPoint?
    private var tuckedAnchor: NSRect?
    private var hideTask: Task<Void, Never>?
    private var exitTask: Task<Void, Never>?
    private var revealTask: Task<Void, Never>?
    private let pointerLocation: () -> NSPoint
    private let reduceMotion: () -> Bool
    var isTucked: Bool { tuckedAnchor != nil }
    var edgeAutoHide: Bool { UserDefaults.standard.object(forKey: Self.edgeHideKey) as? Bool ?? true }

    init(model: FloatingPetModel, pointerLocation: @escaping () -> NSPoint = { NSEvent.mouseLocation },
         reduceMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }) {
        self.model = model
        self.pointerLocation = pointerLocation
        self.reduceMotion = reduceMotion
        let frame = NSRect(origin: .zero, size: NSSize(width: 128, height: 84))
        let panel = PetPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.setFrameAutosaveName("HourlyRateFloatingPet")
        super.init(window: panel)
        panel.contentView = NSHostingView(rootView: FloatingPetView(model: model,
            onExpand: { [weak self] expand in self?.resize(expand) },
            onDrag: { [weak self] translation in self?.drag(translation) },
            onDragEnd: { [weak self] in self?.finishDrag() },
            onHover: { [weak self] inside in self?.handleHover(inside) },
            onDockClick: { [weak self] in self?.revealDockedPet() }))
        let restoredFrame = panel.setFrameUsingName("HourlyRateFloatingPet")
        if let saved = UserDefaults.standard.dictionary(forKey: Self.collapsedOriginKey),
           let x = saved["x"] as? Double, let y = saved["y"] as? Double,
           x.isFinite, y.isFinite {
            panel.setFrame(NSRect(x: x, y: y, width: collapsed.width, height: collapsed.height), display: false)
        } else if !restoredFrame, let screen = NSScreen.main {
            let bounds = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: bounds.maxX - collapsed.width - 24,
                                         y: bounds.midY - collapsed.height / 2))
        }
        constrainToScreen()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func showWindow(_ sender: Any?) {
        if isTucked, window?.isVisible == true {
            revealDockedPet(autoHideDelay: .seconds(3))
            return
        }
        // Reopen with the details collapsed.
        model.closeDetails()
        model.revealedFromEdge = false
        exitTask?.cancel()
        restoreFromEdge()
        resize(false)
        constrainToScreen()
        super.showWindow(sender)
        scheduleEdgeHide(after: .seconds(3))
    }

    override func close() {
        cancelEdgeHide()
        endReveal()
        exitTask?.cancel()
        super.close()
    }

    func setEdgeAutoHide(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: Self.edgeHideKey)
        cancelEdgeHide()
        if enabled { scheduleEdgeHide() }
        else {
            model.revealedFromEdge = false
            restoreFromEdge()
        }
    }

    private func resize(_ open: Bool) {
        guard let panel = window else { return }
        if open {
            cancelEdgeHide()
            guard panel.frame.size == collapsed else { return }
            placeExpanded(anchoredAt: panel.frame)
        } else {
            guard !isTucked else { return }
            endReveal()
            defer { scheduleEdgeHide() }
            guard panel.frame.size != collapsed else { panel.hasShadow = false; return }
            let old = panel.frame
            let offset = collapsedOffset ?? NSPoint(x: model.petOnRight ? old.width - collapsed.width : 0,
                                                    y: model.petOnBottom ? 0 : old.height - collapsed.height)
            collapsedOffset = nil
            panel.hasShadow = false
            panel.setFrame(constrained(NSRect(origin: NSPoint(x: old.minX + offset.x, y: old.minY + offset.y), size: collapsed)), display: true)
        }
    }

    /// Position the card around the collapsed animal, never around the card's
    /// previous bounds. This prevents a right/bottom-edge drag from snapping
    /// the animal inward when the wider/taller controls must fit on-screen.
    private func placeExpanded(anchoredAt proposed: NSRect) {
        guard let panel = window else { return }
        let anchor = constrained(proposed)
        guard let bounds = screenBounds(for: anchor) else { return }
        let right = anchor.minX + expanded.width > bounds.maxX
        let bottom = anchor.maxY - expanded.height < bounds.minY
        model.petOnRight = right
        model.petOnBottom = bottom
        let size = bottom ? expandedUp : expanded
        let x = right ? anchor.maxX - size.width : anchor.minX
        let y = bottom ? anchor.minY : anchor.maxY - size.height
        let frame = constrained(NSRect(x: x, y: y, width: size.width, height: size.height), on: bounds)
        collapsedOffset = NSPoint(x: anchor.minX - frame.minX, y: anchor.minY - frame.minY)
        panel.hasShadow = true
        panel.setFrame(frame, display: true)
    }

    private func drag(_ value: CGSize) {
        guard let panel = window else { return }
        if dragOrigin == nil {
            dragOrigin = panel.frame.origin
            model.dragging = true
            cancelEdgeHide()
            endReveal()
            exitTask?.cancel()
        }
        guard let origin = dragOrigin else { return }
        panel.setFrameOrigin(NSPoint(x: origin.x + value.width, y: origin.y + value.height))
    }

    private func finishDrag() {
        dragOrigin = nil
        guard let panel = window else { model.dragging = false; return }
        let old = panel.frame
        if isTucked {
            finishDockedDrag(in: old)
            return
        }
        let isExpanded = old.width == expanded.width
        let offset = isExpanded ? (collapsedOffset ?? .zero) : .zero
        var anchor = constrained(NSRect(x: old.minX + offset.x, y: old.minY + offset.y,
                                        width: collapsed.width, height: collapsed.height))
        if edgeAutoHide, let (edge, bounds) = dockingEdge(for: anchor, tolerance: 12) {
            anchor = snapped(anchor, to: edge, in: bounds)
        }
        model.dragging = false
        if model.revealedFromEdge {
            model.revealedFromEdge = false
            model.closeDetails()
        }
        if model.detailsOpen {
            placeExpanded(anchoredAt: anchor)
        } else {
            collapsedOffset = nil
            panel.hasShadow = false
            panel.setFrame(anchor, display: true)
            scheduleEdgeHide()
        }
        saveAnchor(anchor, panel: panel)
    }

    private func finishDockedDrag(in frame: NSRect) {
        guard let panel = window else { return }
        let handle = constrained(frame)
        var anchor = constrained(NSRect(x: handle.midX - collapsed.width / 2, y: handle.midY - collapsed.height / 2,
                                        width: collapsed.width, height: collapsed.height))
        model.dragging = false
        if edgeAutoHide, let (edge, bounds) = dockingEdge(for: handle, tolerance: 12) {
            anchor = snapped(anchor, to: edge, in: bounds)
            tuckedAnchor = anchor
            model.dockEdge = edge
            panel.setFrame(edge.handle(in: anchor), display: true)
        } else {
            tuckedAnchor = nil
            model.dockEdge = nil
            panel.setFrame(anchor, display: true)
            scheduleEdgeHide()
        }
        saveAnchor(anchor, panel: panel)
    }

    private func snapped(_ frame: NSRect, to edge: PetDockEdge, in bounds: NSRect) -> NSRect {
        var anchor = frame
        switch edge {
        case .left: anchor.origin.x = bounds.minX
        case .right: anchor.origin.x = bounds.maxX - anchor.width
        case .top: anchor.origin.y = bounds.maxY - anchor.height
        case .bottom: anchor.origin.y = bounds.minY
        }
        return anchor
    }

    private func saveAnchor(_ anchor: NSRect, panel: NSWindow) {
        UserDefaults.standard.set(["x": Double(anchor.minX), "y": Double(anchor.minY)],
                                  forKey: Self.collapsedOriginKey)
        panel.saveFrame(usingName: "HourlyRateFloatingPet")
    }

    func handleHover(_ inside: Bool) {
        guard let panel = window, panel.isVisible, !model.dragging, !isTucked else { return }
        if inside {
            guard panel.frame.contains(pointerLocation()) else { return }
            exitTask?.cancel()
            cancelEdgeHide()
            return
        }
        guard !panel.frame.contains(pointerLocation()) else { return }
        guard model.detailsOpen else {
            scheduleEdgeHide()
            return
        }
        guard model.revealedFromEdge else { return }
        exitTask?.cancel()
        // The tracking region can emit a stale exit during a frame change.
        exitTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(140)) } catch { return }
            guard let self, let panel = self.window, panel.isVisible, !self.model.dragging,
                  self.model.revealedFromEdge, self.model.detailsOpen,
                  !panel.frame.contains(self.pointerLocation()) else { return }
            self.model.closeDetails()
            self.resize(false)
        }
    }

    private func revealDockedPet(autoHideDelay: Duration = .milliseconds(650)) {
        guard !model.dragging, let anchor = tuckedAnchor, let panel = window, let edge = model.dockEdge else { return }
        exitTask?.cancel()
        model.closeDetails()
        model.revealedFromEdge = true
        let handle = panel.frame
        let frame = constrained(anchor)
        let animate = !reduceMotion()
        if animate {
            let center = CGPoint(x: handle.midX - frame.minX, y: frame.maxY - handle.midY)
            endReveal()
            model.revealing = PetReveal(edge: edge, start: .now, handleCenter: center)
        }
        tuckedAnchor = nil
        model.dockEdge = nil
        panel.setFrame(frame, display: true)
        guard animate else {
            scheduleEdgeHide(after: autoHideDelay)
            return
        }
        revealTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(PetEdgeMotion.revealDuration)) } catch { return }
            self?.model.revealing = nil
            self?.scheduleEdgeHide(after: autoHideDelay)
        }
    }

    private func endReveal() {
        revealTask?.cancel()
        if model.revealing != nil { model.revealing = nil }
    }

    private func cancelEdgeHide() {
        hideTask?.cancel()
        if model.tucking != nil { model.tucking = nil }
    }

    private func restoreFromEdge() {
        guard let anchor = tuckedAnchor, let panel = window else { return }
        tuckedAnchor = nil
        model.dockEdge = nil
        panel.setFrame(constrained(anchor), display: true)
    }

    private func scheduleEdgeHide(after delay: Duration = .milliseconds(650)) {
        cancelEdgeHide()
        guard edgeAutoHide, !isTucked, !model.detailsOpen, !model.dragging, model.revealing == nil,
              let panel = window, panel.frame.size == collapsed,
              dockingEdge(for: panel.frame) != nil else { return }
        hideTask = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, let panel = self.window, panel.isVisible, self.edgeAutoHide,
                  !self.model.detailsOpen, !self.model.dragging,
                  panel.frame.size == self.collapsed, !panel.frame.contains(self.pointerLocation()),
                  let (edge, _) = self.dockingEdge(for: panel.frame) else { return }
            let anchor = panel.frame
            if !self.reduceMotion() {
                let now = Date.now
                let pose = DonkeyPose.forTime(now.timeIntervalSince1970, mood: self.model.status.mood,
                                              reducedMotion: false, interval: self.model.actionInterval)
                self.model.tucking = PetTuck(edge: edge, start: now, pose: pose)
                do { try await Task.sleep(for: .seconds(PetEdgeMotion.tuckDuration)) } catch { return }
                self.model.tucking = nil
            }
            guard panel.isVisible, panel.frame == anchor, !self.model.detailsOpen,
                  !self.model.dragging, !anchor.contains(self.pointerLocation()) else { return }
            self.tuckedAnchor = anchor
            self.model.revealedFromEdge = false
            self.model.dockEdge = edge
            panel.setFrame(edge.handle(in: anchor), display: true)
        }
    }

    private func dockingEdge(for frame: NSRect, tolerance: CGFloat = 1) -> (PetDockEdge, NSRect)? {
        guard let screen = screen(for: frame) else { return nil }
        let bounds = screen.visibleFrame
        let physical = screen.frame
        func isOuterEdge(at point: NSPoint) -> Bool {
            !NSScreen.screens.contains { $0.frame != physical && $0.frame.contains(point) }
        }
        // A seam to another display is a transit path, not a docking edge.
        if abs(frame.minX - bounds.minX) <= tolerance, isOuterEdge(at: NSPoint(x: physical.minX - 1, y: frame.midY)) { return (.left, bounds) }
        if abs(frame.maxX - bounds.maxX) <= tolerance, isOuterEdge(at: NSPoint(x: physical.maxX + 1, y: frame.midY)) { return (.right, bounds) }
        if abs(frame.maxY - bounds.maxY) <= tolerance, isOuterEdge(at: NSPoint(x: frame.midX, y: physical.maxY + 1)) { return (.top, bounds) }
        if abs(frame.minY - bounds.minY) <= tolerance, isOuterEdge(at: NSPoint(x: frame.midX, y: physical.minY - 1)) { return (.bottom, bounds) }
        return nil
    }

    private func screen(for frame: NSRect) -> NSScreen? {
        // Pick the display containing most of the window; recover to the main
        // display when a previously attached monitor is no longer present.
        NSScreen.screens.filter { !$0.visibleFrame.intersection(frame).isEmpty }.max { a, b in
            let aa = a.visibleFrame.intersection(frame), bb = b.visibleFrame.intersection(frame)
            return max(0, aa.width) * max(0, aa.height) < max(0, bb.width) * max(0, bb.height)
        } ?? NSScreen.main
    }

    private func screenBounds(for frame: NSRect) -> NSRect? { screen(for: frame)?.visibleFrame }

    private func constrained(_ frame: NSRect, on bounds: NSRect) -> NSRect {
        let x = min(max(frame.minX, bounds.minX), max(bounds.minX, bounds.maxX - frame.width))
        let y = min(max(frame.minY, bounds.minY), max(bounds.minY, bounds.maxY - frame.height))
        return NSRect(x: x, y: y, width: frame.width, height: frame.height)
    }

    private func constrained(_ frame: NSRect) -> NSRect {
        guard let bounds = screenBounds(for: frame) else { return frame }
        return constrained(frame, on: bounds)
    }

    private func constrainToScreen() {
        guard let panel = window else { return }
        let next = constrained(panel.frame)
        if next.origin != panel.frame.origin { panel.setFrameOrigin(next.origin) }
    }
}

enum DonkeyMood: Equatable { case neutral, work, rest, sleep }

/// A small, deterministic set of poses. A paused timeline always resolves to
/// one still image, so Reduce Motion does not hide any controls or data.
enum DonkeyPose: Hashable, CaseIterable {
    case neutral, typingUp, typingDown, lookLeft, lookRight, worried, writingUp, writingDown
    case resting, coffee, phone, stretchUp, stretchDown, sleep, packed

    var mood: DonkeyMood {
        switch self {
        case .neutral, .packed: return .neutral
        case .typingUp, .typingDown, .lookLeft, .lookRight, .worried, .writingUp, .writingDown: return .work
        case .resting, .coffee, .phone, .stretchUp, .stretchDown: return .rest
        case .sleep: return .sleep
        }
    }

    var skinKey: String {
        if self == .packed { return "pack" }
        switch mood {
        case .neutral: return "idle"
        case .work: return "work"
        case .rest: return "rest"
        case .sleep: return "sleep"
        }
    }

    static func forTime(_ seconds: TimeInterval, mood: DonkeyMood, reducedMotion: Bool,
                        interval: TimeInterval = 8) -> DonkeyPose {
        let time = max(0, seconds)
        // Keep the subframes at their natural speed; only rotate poses faster or slower.
        let slot = Int(time / interval)
        switch mood {
        case .neutral: return .neutral
        case .sleep: return .sleep
        case .work:
            guard !reducedMotion else { return .typingUp }
            let firstFrame = Int(time * 2) % 2 == 0
            switch slot % 3 {
            case 1:
                let fraction = time / interval - Double(slot)
                if fraction < 0.25 { return .lookLeft }
                if fraction < 0.5 { return .lookRight }
                return .worried
            case 2: return firstFrame ? .writingUp : .writingDown
            default: return firstFrame ? .typingUp : .typingDown
            }
        case .rest:
            guard !reducedMotion else { return .resting }
            switch slot % 4 {
            case 1: return .coffee
            case 2: return .phone
            case 3: return Int(time) % 2 == 0 ? .stretchUp : .stretchDown
            default: return .resting
            }
        }
    }
}

/// Replace only the artwork when the pose changes. Fading the entire image on
/// each typing frame makes the donkey flash twice per second on the desktop.
struct DonkeyPoseArtwork: View {
    let pose: DonkeyPose

    var body: some View {
        if let image = DonkeyArtwork.image(pose: pose) {
            Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
        }
    }
}

// SwiftUI's Button and DragGesture can both finish on mouse-up, causing a
// drag to toggle the card as well. Capture the mouse sequence once, distinguish
// click from drag, and keep the Button itself available to keyboard/VoiceOver.
private struct PetMouseCapture: NSViewRepresentable {
    var click: () -> Void
    var drag: (CGSize) -> Void
    var endDrag: () -> Void

    func makeNSView(context: Context) -> CaptureView { CaptureView() }
    func updateNSView(_ view: CaptureView, context: Context) {
        view.click = click
        view.drag = drag
        view.endDrag = endDrag
    }

    final class CaptureView: NSView {
        var click: (() -> Void)?
        var drag: ((CGSize) -> Void)?
        var endDrag: (() -> Void)?
        private var start: NSPoint?
        private var dragging = false

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func isAccessibilityElement() -> Bool { false }

        private func position(_ event: NSEvent) -> NSPoint? {
            window?.convertPoint(toScreen: event.locationInWindow)
        }
        override func mouseDown(with event: NSEvent) {
            start = position(event)
            dragging = false
        }
        override func mouseDragged(with event: NSEvent) {
            guard let start, let current = position(event) else { return }
            let delta = CGSize(width: current.x - start.x, height: current.y - start.y)
            if !dragging && hypot(delta.width, delta.height) < 5 { return }
            dragging = true
            drag?(delta)
        }
        override func mouseUp(with event: NSEvent) {
            guard start != nil else { return }
            start = nil
            if dragging { endDrag?() } else { click?() }
            dragging = false
        }
    }
}

enum DonkeyArtwork {
    // The same vector as the dashboard mascot. The display-only image has no
    // script, network, or user data; expressions are selected in memory.
    static let source = #"""
<svg xmlns="http://www.w3.org/2000/svg" width="150" height="78" viewBox="0 0 150 78">
          <ellipse cx="73" cy="70" rx="67" ry="3" fill="#8a7565" opacity=".15"/>
          <g class="donkey-bob">
            <path d="M22 57c-3-8-6-10-10-10 3 4 3 8 3 12" fill="none" stroke="#665c55" stroke-width="3" stroke-linecap="round"/>
            <path d="M26 54c-1 8 1 14 5 14h7l1-16m28 0 2 16h8c3-3 2-10 1-15" fill="#948277" stroke="#5f554e" stroke-width="2.2" stroke-linejoin="round"/>
            <path d="M20 43c0-13 10-19 27-19 18 0 29 7 29 19v10c-5 6-15 9-29 9-15 0-25-4-27-11z" fill="#b6a194" stroke="#5f554e" stroke-width="2.2"/>
            <path d="M30 40c8 4 23 5 35 0" fill="none" stroke="#8d776a" stroke-width="1.5" opacity=".65"/>
            <path d="M57 29c-3-9-5-19-2-24 5 1 10 12 11 20M70 24C70 14 73 5 77 4c4 5 3 16 1 25" fill="#a69083" stroke="#5f554e" stroke-width="2.2" stroke-linejoin="round"/>
            <path d="M58 10c1 4 3 9 4 12M76 9c-1 4-1 9-1 13" fill="none" stroke="#dcaaa0" stroke-width="2" stroke-linecap="round"/>
            <path d="M52 39c-1-12 6-18 17-18 12 0 19 8 18 19l-2 9c-2 6-8 9-16 8-10-1-16-7-17-18z" fill="#c4ada0" stroke="#5f554e" stroke-width="2.2"/>
            <path d="M70 42c3-5 13-5 17-1 3 4 1 11-4 13-5 2-12 1-15-3-2-3-1-6 2-9z" fill="#e6cec0" stroke="#5f554e" stroke-width="2"/>
            <path d="M76 48h2m5 0h2" stroke="#7b665d" stroke-width="1.6" stroke-linecap="round"/>
            <g class="donkey-face-neutral" fill="none" stroke="#4c4541" stroke-width="2" stroke-linecap="round"><path d="M62 36h3m13 0h3"/><path d="M76 52h7"/></g>
            <g class="donkey-face-work" fill="none" stroke="#4c4541" stroke-width="2" stroke-linecap="round"><path d="M61 34l6 2m10-1 5-1"/><path d="M62 39h4m12 0h4"/><path d="M75 53q4-4 9 0"/></g>
            <path class="donkey-face-work" d="M89 27c-2.4 3-4.2 5.5-4.2 7.1a4.2 4.2 0 0 0 8.4 0c0-1.6-1.8-4.1-4.2-7.1z" fill="#8cc4d3" stroke="#527c8a" stroke-width="1"/>
            <g class="donkey-face-rest" fill="none" stroke="#4c4541" stroke-width="2" stroke-linecap="round"><path d="M61 37q3-4 6 0m10 0q3-4 6 0"/><path d="M74 51q5 6 10 0"/></g>
            <g class="donkey-face-rest" fill="#df9185" opacity=".75"><circle cx="60" cy="44" r="3"/><circle cx="85" cy="43" r="2.4"/></g>
            <g class="donkey-face-sleep" fill="none" stroke="#4c4541" stroke-width="2" stroke-linecap="round"><path d="M61 36q3 3 6 0m10 0q3 3 6 0"/><path d="M76 52q3 2 6 0"/></g>
            <path class="donkey-hoof" d="M61 56c4 1 8 4 13 4l7-1" fill="none" stroke="#695a50" stroke-width="5" stroke-linecap="round"/>
          </g>
          <path class="donkey-table" d="M82 63h57M87 64v6m47-6v6" fill="none" stroke="#9e8a79" stroke-width="2.4" stroke-linecap="round"/>
          <g class="donkey-work-props">
            <path d="M91 38h32l-3 23H95z" fill="#d47c68" stroke="#935a4d" stroke-width="2" stroke-linejoin="round"/>
            <path d="M91 61h34" stroke="#935a4d" stroke-width="2.5" stroke-linecap="round"/>
            <circle cx="107" cy="50" r="2.3" fill="#f9e5d8"/>
            <path d="M130 53h9v8c-1 3-8 3-9 0zM139 54h2c3 0 3 5-2 5" fill="#f2d3bd" stroke="#9d7768" stroke-width="1.5"/>
            <path class="donkey-steam" d="M132 49c-3-3 3-4 1-7m4 7c-3-3 3-4 1-7" fill="none" stroke="#9d7768" stroke-width="1.5" stroke-linecap="round"/>
          </g>
          <g class="donkey-rest-props">
            <g class="donkey-sparkle"><path d="M107 12v5m0 15v5M94 24h5m16 0h5m-22-9 4 4m10 10 4 4m0-18-4 4m-10 10-4 4" stroke="#e2ae4d" stroke-width="2.2" stroke-linecap="round"/><circle cx="107" cy="24" r="7" fill="#f4cd75"/></g>
            <path d="M113 62V46m0 9q-7-7-11-4 3 5 11 6m0-2q7-7 11-4-3 5-11 6" fill="#a8c6a0" stroke="#6b9370" stroke-width="1.5"/>
            <g fill="#efaa9d"><circle cx="113" cy="40" r="4"/><circle cx="108" cy="44" r="4"/><circle cx="118" cy="44" r="4"/><circle cx="110" cy="48" r="4"/><circle cx="116" cy="48" r="4"/></g><circle cx="113" cy="44" r="3" fill="#f8db86"/>
          </g>
          <g class="donkey-work-worry" fill="#a87e70">
            <circle cx="103" cy="26" r="1.5"/><circle cx="109" cy="26" r="1.5"/><circle cx="115" cy="26" r="1.5"/>
          </g>
          <g class="donkey-work-notes" stroke-linecap="round" stroke-linejoin="round">
            <path d="M91 54l19-9 23 9-6 8H97z" fill="#f3d6a3" stroke="#9d7162" stroke-width="1.8"/>
            <path d="M109 48l4 12m-15-5 7-3m-5 7 7-3m10-3 8 3" fill="none" stroke="#b8866c" stroke-width="1.3"/>
            <g class="donkey-pencil">
              <path d="M82 57l13-5 8 2" fill="none" stroke="#695a50" stroke-width="4"/>
              <path d="M96 56l14-12" fill="none" stroke="#a96c79" stroke-width="3"/>
              <path d="M96 56l2-2" fill="none" stroke="#eed5b3" stroke-width="1.5"/>
            </g>
          </g>
          <g class="donkey-rest-coffee">
            <path d="M98 47h19v10c0 5-3 7-9 7s-10-2-10-7zM117 49h3c5 0 5 8-3 8" fill="#f2d3bd" stroke="#9d7768" stroke-width="2" stroke-linejoin="round"/>
            <path d="M103 43c-2-3 3-4 1-7m7 7c-2-3 3-4 1-7" fill="none" stroke="#a98d7b" stroke-width="1.6" stroke-linecap="round"/>
          </g>
          <g class="donkey-rest-phone">
            <rect x="101" y="37" width="18" height="27" rx="3" fill="#8b7770" stroke="#665c55" stroke-width="2"/>
            <rect x="104" y="41" width="12" height="17" rx="1" fill="#b9d4d1"/><circle cx="110" cy="61" r="1" fill="#f2e6dc"/>
          </g>
          <g class="donkey-rest-stretch" fill="none" stroke-linecap="round" stroke-linejoin="round">
            <g class="donkey-stretch-hoof">
              <path d="M63 56q16 6 24-6l9-9" stroke="#665950" stroke-width="6.5"/>
              <path d="M64 55q16 5 23-6l8-7" stroke="#b6a194" stroke-width="3.5"/>
            </g>
            <path d="M100 31l2-4m5 9 5-1m-4 7 4 2" stroke="#edb067" stroke-width="2"/>
          </g>
          <g class="donkey-sleep-props" fill="none" stroke="#8da8ce" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round">
            <path d="M100 29h7l-7 7h7m6-19h8l-8 8h8"/>
            <path d="M119 37a11 11 0 0 0 13 14 10 10 0 1 1-13-14z" fill="#f2d487" stroke="#c2a15b" stroke-width="1.3"/>
          </g>
        </svg>
"""#

    static func image(_ mood: DonkeyMood) -> NSImage? {
        let pose: DonkeyPose
        switch mood {
        case .neutral: pose = .neutral
        case .work: pose = .typingUp
        case .rest: pose = .resting
        case .sleep: pose = .sleep
        }
        return image(pose: pose)
    }

    // SVG parsing is relatively expensive. Cache these few local, display-only
    // frames once instead of reparsing on every animation tick or hover.
    private static let frames: [DonkeyPose: NSImage] = Dictionary(uniqueKeysWithValues:
        DonkeyPose.allCases.compactMap { pose in render(pose).map { (pose, $0) } })

    static func image(pose: DonkeyPose) -> NSImage? { frames[pose] }

    // Reuse the mascot's own face and laptop in the edge handle.
    static let dockHead = dockPart(from: .neutral, group: "donkey-bob", removing: 4, viewBox: "49 2 44 59")
    static let dockLaptop = dockPart(from: .packed, group: "donkey-work-props", removing: 0, viewBox: "88 35 40 30")

    private static func dockPart(from pose: DonkeyPose, group: String, removing leading: Int, viewBox: String) -> NSImage? {
        guard let document = drawing(pose),
              let root = document.rootElement(),
              let part = root.children?.compactMap({ $0 as? XMLElement }).first(where: {
                  $0.attribute(forName: "class")?.stringValue == group
              }) else { return nil }
        part.children?.prefix(leading).forEach { $0.detach() }
        if group == "donkey-bob" {
            part.children?.compactMap { $0 as? XMLElement }.filter {
                $0.attribute(forName: "class")?.stringValue == "donkey-hoof"
            }.forEach { $0.detach() }
        }
        root.children?.filter { $0 !== part }.forEach { $0.detach() }
        let size = viewBox.split(separator: " ")
        root.attribute(forName: "viewBox")?.stringValue = viewBox
        root.attribute(forName: "width")?.stringValue = String(size[2])
        root.attribute(forName: "height")?.stringValue = String(size[3])
        return NSImage(data: document.xmlData)
    }

    private static func render(_ pose: DonkeyPose) -> NSImage? {
        drawing(pose).flatMap { NSImage(data: $0.xmlData) }
    }

    private static func drawing(_ pose: DonkeyPose) -> XMLDocument? {
        guard let document = try? XMLDocument(xmlString: source, options: []) else { return nil }
        let all = ["donkey-face-neutral", "donkey-face-work", "donkey-work-props", "donkey-work-worry", "donkey-work-notes",
                   "donkey-face-rest", "donkey-rest-props", "donkey-rest-coffee", "donkey-rest-phone", "donkey-rest-stretch",
                   "donkey-face-sleep", "donkey-sleep-props"]
        let visible: Set<String>
        switch pose {
        case .neutral: visible = ["donkey-face-neutral"]
        case .typingUp, .typingDown, .lookLeft, .lookRight: visible = ["donkey-face-work", "donkey-work-props"]
        case .worried: visible = ["donkey-face-work", "donkey-work-props", "donkey-work-worry"]
        case .writingUp, .writingDown: visible = ["donkey-face-work", "donkey-work-notes"]
        case .resting: visible = ["donkey-face-rest", "donkey-rest-props"]
        case .coffee: visible = ["donkey-face-rest", "donkey-rest-coffee"]
        case .phone: visible = ["donkey-face-rest", "donkey-rest-phone"]
        case .stretchUp, .stretchDown: visible = ["donkey-face-rest", "donkey-rest-stretch"]
        case .sleep: visible = ["donkey-face-sleep", "donkey-sleep-props"]
        case .packed: visible = ["donkey-face-neutral", "donkey-work-props"]
        }
        for name in all where !visible.contains(name) {
            // AppKit's SVG renderer ignores CSS display/visibility on some
            // systems, so remove the unused expression and props explicitly.
            guard let nodes = try? document.nodes(forXPath: "//*[@class='\(name)']") else { return nil }
            nodes.forEach { $0.detach() }
        }
        if pose == .sleep || pose == .packed {
            guard let nodes = try? document.nodes(forXPath: "//*[@class='donkey-table']") else { return nil }
            nodes.forEach { $0.detach() }
        }
        if pose == .packed,
           let props = (try? document.nodes(forXPath: "//*[@class='donkey-work-props']"))?.first {
            props.children?.compactMap { $0 as? XMLElement }.dropFirst(3).forEach { $0.detach() }
        }
        switch pose {
        case .writingUp, .writingDown, .stretchUp, .stretchDown:
            (try? document.nodes(forXPath: "//*[@class='donkey-hoof']"))?.forEach { $0.detach() }
        default: break
        }
        let movingPart: (String, Int)?
        switch pose {
        case .typingDown: movingPart = ("donkey-hoof", 2)
        case .writingDown: movingPart = ("donkey-pencil", 2)
        case .stretchUp: movingPart = ("donkey-stretch-hoof", -4)
        default: movingPart = nil
        }
        if let (part, distance) = movingPart,
           let node = (try? document.nodes(forXPath: "//*[@class='\(part)']"))?.first as? XMLElement,
           let transform = XMLNode.attribute(withName: "transform", stringValue: "translate(0 \(distance))") as? XMLNode {
            node.addAttribute(transform)
        }
        if pose == .lookLeft || pose == .lookRight,
           let face = (try? document.nodes(forXPath: "//*[local-name()='g' and @class='donkey-face-work']"))?.first as? XMLElement {
            let dx = pose == .lookLeft ? -2 : 2
            if let transform = XMLNode.attribute(withName: "transform", stringValue: "translate(\(dx) 0)") as? XMLNode {
                face.addAttribute(transform)
            }
        }
        return document
    }
}

struct PetSkinArtwork: View {
    let pose: DonkeyPose
    let skin: PetSkin?
    var allowAnimation = false
    var variantTime: TimeInterval?
    var stage: String?
    var interval: TimeInterval = 8
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let art = skin?.image(for: stage ?? pose.skinKey, reduceMotion: reduceMotion, at: variantTime, interval: interval) {
            if allowAnimation, !reduceMotion, let animation = art.animation {
                AnimatedPetImage(image: animation).clipped().allowsHitTesting(false)
            } else {
                Image(nsImage: art.still).resizable().aspectRatio(contentMode: .fit)
            }
        } else {
            DonkeyPoseArtwork(pose: pose)
        }
    }
}

private struct PetDockBadge: View {
    let edge: PetDockEdge
    var skin: PetSkin?
    var palette: PetPalette?
    var onExpand: (() -> Void)?
    var onDrag: (CGSize) -> Void = { _ in }
    var onDragEnd: () -> Void = {}

    private var artwork: some View {
        let layout = edge.isHorizontal ? AnyLayout(HStackLayout(spacing: 1)) : AnyLayout(VStackLayout(spacing: -1))
        return layout {
            if let art = skin?.image(for: "docked", reduceMotion: true) {
                Image(nsImage: art.still).resizable().aspectRatio(contentMode: .fit)
                    .frame(width: edge.isHorizontal ? 44 : 28, height: 26)
            } else if let head = DonkeyArtwork.dockHead, let laptop = DonkeyArtwork.dockLaptop {
                Image(nsImage: head).resizable().aspectRatio(contentMode: .fit).frame(width: 22, height: 26)
                Image(nsImage: laptop).resizable().aspectRatio(contentMode: .fit).frame(width: 21, height: 12)
            }
        }
        .accessibilityHidden(true)
    }

    private var arrow: some View {
        Image(systemName: edge.expandChevron)
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.primary)
            .frame(width: 22, height: 20)
            .background(.primary.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
    }

    private var badge: some View {
        let layout = edge.isHorizontal ? AnyLayout(HStackLayout(spacing: 3)) : AnyLayout(VStackLayout(spacing: 3))
        return layout {
            artwork
            arrow.accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            let shape = RoundedRectangle(cornerRadius: 8)
            if let palette { shape.fill(PetPalette.color(palette.surface)) }
            else { shape.fill(.regularMaterial) }
        }
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder((palette.map { PetPalette.color($0.accent) } ?? .primary).opacity(0.35)))
    }

    var body: some View {
        if let onExpand {
            Button(action: onExpand) { badge.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .accessibilityLabel(petText("显示桌宠", "Show Floating Pet"))
                .accessibilityIdentifier("floating.expandDocked")
                .help(petText("点击显示桌宠，拖动调整位置", "Click to show the floating pet or drag to move it"))
                .overlay(PetMouseCapture(click: onExpand, drag: onDrag, endDrag: onDragEnd))
        } else {
            badge
        }
    }
}

private func easeProgress(_ elapsed: TimeInterval, after start: TimeInterval = 0, duration: TimeInterval) -> Double {
    let amount = min(max((elapsed - start) / duration, 0), 1)
    return amount * amount * (3 - 2 * amount)
}

/// The desktop and GIF share one set of poses and frame positions.
/// Unpacking plays the same artwork backwards from the handle.
struct PetEdgeArtwork: View {
    let edge: PetDockEdge
    let pose: DonkeyPose
    let elapsed: TimeInterval
    let mascotCenter: CGPoint
    let handleCenter: CGPoint
    var skin: PetSkin?
    var palette: PetPalette?

    var body: some View {
        let pack = easeProgress(elapsed, duration: 0.23)
        let slide = easeProgress(elapsed, after: 0.23, duration: 0.39)
        let badge = easeProgress(elapsed, after: 0.42, duration: 0.20)
        let outset = edge.towardEdge(12)
        let size = edge.handle(in: .zero).size
        ZStack {
            PetSkinArtwork(pose: pose, skin: skin)
                .frame(width: 88, height: 46)
                .position(mascotCenter)
                .opacity(1 - pack)
            PetSkinArtwork(pose: skin?.poses["idle"] != nil && skin?.poses["pack"] == nil ? pose : .packed, skin: skin)
                .frame(width: 88, height: 46)
                .scaleEffect(1 - 0.45 * slide)
                .rotationEffect(.degrees(-5 * sin(.pi * slide)))
                .position(x: mascotCenter.x + (handleCenter.x + outset.width - mascotCenter.x) * slide,
                          y: mascotCenter.y + (handleCenter.y + outset.height - mascotCenter.y) * slide - 4 * sin(.pi * slide))
                .opacity(pack * (1 - badge))
            PetDockBadge(edge: edge, skin: skin, palette: palette)
                .frame(width: size.width, height: size.height)
                .position(handleCenter)
                .opacity(badge)
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct PetTuckingScene: View {
    let motion: PetTuck
    let skin: PetSkin?
    let palette: PetPalette?

    var body: some View {
        TimelineView(.animation) { timeline in
            GeometryReader { geometry in
                let bounds = CGRect(origin: .zero, size: geometry.size)
                let handle = motion.edge.handle(in: bounds)
                // SwiftUI y increases down; the panel's y increases up.
                PetEdgeArtwork(edge: motion.edge, pose: motion.pose,
                               elapsed: timeline.date.timeIntervalSince(motion.start),
                               mascotCenter: CGPoint(x: bounds.midX, y: 27),
                               handleCenter: CGPoint(x: handle.midX, y: bounds.height - handle.midY), skin: skin, palette: palette)
            }
        }
    }
}

private struct FloatingPetView: View {
    @ObservedObject var model: FloatingPetModel
    let onExpand: (Bool) -> Void
    let onDrag: (CGSize) -> Void
    let onDragEnd: () -> Void
    var onHover: (Bool) -> Void = { _ in }
    var onDockClick: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    private var palette: PetPalette? { model.palettes[(model.colorMode ?? colorScheme) == .dark ? "dark" : "light"] }
    private var primaryAction: PetPrimaryAction {
        PetPrimaryAction.resolve(status: model.status, isTrackingEnabled: model.isTrackingEnabled,
                                 canEnableTracking: model.canEnableTracking)
    }
    private var primaryActionAvailable: Bool {
        switch primaryAction {
        case .pause, .resume, .endPause: return model.onTogglePause != nil
        case .enableTracking: return model.onEnableTracking != nil
        case .openSettings: return model.onOpenSettings != nil
        case .unavailable: return false
        }
    }
    private let coral = Color(red: 0.95, green: 0.56, blue: 0.49)

    private var expandedHeader: some View {
        HStack(spacing: 4) {
            if !model.petOnRight { petButton.frame(width: 112) }
            VStack(alignment: .leading, spacing: 2) {
                Text(model.status.text).font(.system(size: 10, weight: .semibold))
                    .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 3) {
                    Button(model.showNumbers ? petText("隐藏金额", "Hide $") : petText("显示金额", "Show $")) { model.onPrivacyChange?(!model.showNumbers, nil) }
                        .disabled(!model.privacyAvailable || model.onPrivacyChange == nil || (model.privacyBusy && !model.showNumbers))
                        .padding(.horizontal, 4).padding(.vertical, 2)
                        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                        .help(petText("同步所有已连接界面的金额显示", "Sync pay visibility across connected views"))
                        .accessibilityLabel(model.showNumbers ? petText("隐藏金额", "Hide pay") : petText("显示金额", "Show pay"))
                        .accessibilityIdentifier("floating.toggleAmounts")
                    Button(model.showTime ? petText("隐藏工时", "Hide h") : petText("显示工时", "Show h")) { model.onPrivacyChange?(nil, !model.showTime) }
                        .disabled(!model.privacyAvailable || model.onPrivacyChange == nil || (model.privacyBusy && !model.showTime))
                        .padding(.horizontal, 4).padding(.vertical, 2)
                        .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
                        .help(petText("同步所有已连接界面的工时显示", "Sync hours visibility across connected views"))
                        .accessibilityLabel(model.showTime ? petText("隐藏工时", "Hide hours") : petText("显示工时", "Show hours"))
                        .accessibilityIdentifier("floating.toggleHours")
                }.font(.system(size: 9.5)).buttonStyle(.plain)
            }
            if model.petOnRight { petButton.frame(width: 112) }
        }.padding(.horizontal, 8).padding(.top, 4)
    }

    private var expandedDetails: some View {
        let rateChange = model.visibleRateChange
        let workChange = model.visibleWorkChange
        return VStack(alignment: .leading, spacing: 3) {
            metric(petText("实际时薪", "Effective rate"), value: model.actualRate, reveal: model.showNumbers,
                   comparison: rateChange, baseline: petText("较理论时薪", "Compared with the theoretical rate"))
            metric(petText("理论时薪", "Theoretical rate"), value: model.theoreticalRate, reveal: model.showNumbers)
            metric(petText("实际工时", "Hours worked"), value: model.workHours, reveal: model.showTime,
                   comparison: workChange, baseline: petText("较每日标准工时", "Compared with standard daily hours"))
            metric(petText("每日标准工时", "Standard hours"), value: model.standardHours, reveal: model.showTime)
            HStack(spacing: 4) {
                Button(model.isBusy ? petText("处理中…", "Working…") : primaryAction.compactTitle) {
                    guard !model.isBusy && primaryActionAvailable else { return }
                    switch primaryAction {
                    case .pause, .resume, .endPause: model.onTogglePause?()
                    case .enableTracking: model.onEnableTracking?()
                    case .openSettings: model.onOpenSettings?()
                    case .unavailable: break
                    }
                }
                .disabled(model.isBusy || !primaryActionAvailable)
                .accessibilityLabel(primaryAction.title)
                .accessibilityIdentifier("floating.primaryAction")
                .help(primaryAction.help)
                Button(petText("打开", "Open")) { model.onOpenDashboard?() }
                    .accessibilityLabel(petText("打开仪表盘", "Open dashboard"))
                    .help(petText("打开仪表盘", "Open dashboard"))
                    .disabled(model.onOpenDashboard == nil)
                Button(petText("隐藏", "Hide")) { model.closeDetails(); model.onHide?() }
                    .disabled(model.onHide == nil)
                if rateChange != nil || workChange != nil {
                    Spacer(minLength: 4)
                    Text(petText("较理论基准", "vs baseline"))
                        .font(.system(size: 9)).foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
            }.font(.system(size: 10)).controlSize(.small).padding(.top, 2)
    }
    .padding(.horizontal, 9).padding(.top, model.petOnBottom ? 6 : 0).padding(.bottom, 6)
    .transition(.opacity)
    }

    private var expandedContent: some View {
        VStack(spacing: 3) {
            if model.petOnBottom {
                expandedDetails
                Spacer(minLength: 0)
                expandedHeader
                Color.clear.frame(height: 31)
            } else {
                expandedHeader
                expandedDetails
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var card: some View {
        let shape = RoundedRectangle(cornerRadius: 16)
        let accent = palette.map { PetPalette.color($0.accent) } ?? coral
        return Group {
            if let palette { shape.fill(PetPalette.color(palette.surface)) }
            else { shape.fill(.regularMaterial) }
        }.overlay(shape.stroke(accent.opacity(0.45), lineWidth: 1))
    }

    var body: some View {
        VStack(spacing: 0) {
            if let edge = model.dockEdge {
                PetDockBadge(edge: edge, skin: model.skin, palette: palette, onExpand: onDockClick, onDrag: onDrag, onDragEnd: onDragEnd)
            } else if let tuck = model.tucking, !reduceMotion {
                PetTuckingScene(motion: tuck, skin: model.skin, palette: palette)
            } else if let reveal = model.revealing, !reduceMotion {
                TimelineView(.animation) { timeline in
                    let elapsed = timeline.date.timeIntervalSince(reveal.start)
                    let progress = easeProgress(elapsed, after: 0.20, duration: PetEdgeMotion.revealDuration - 0.20)
                    let pose = DonkeyPose.forTime(timeline.date.timeIntervalSince1970,
                                                  mood: model.status.mood, reducedMotion: false, interval: model.actionInterval)
                    petButton.padding(.top, 4)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .opacity(progress)
                        .overlay {
                            GeometryReader { geometry in
                                PetEdgeArtwork(edge: reveal.edge, pose: pose,
                                    elapsed: max(0, 1 - elapsed / PetEdgeMotion.revealDuration) * PetEdgeMotion.tuckDuration,
                                    mascotCenter: CGPoint(x: geometry.size.width / 2, y: 27),
                                    handleCenter: reveal.handleCenter, skin: model.skin, palette: palette)
                            }
                        }
                        .allowsHitTesting(false)
                }
            } else if model.detailsOpen {
                expandedContent.background { card }
            } else {
                petButton.padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // Use the whole window as the hover target. Rounded corners shrink
        // the hit area and can repeatedly trigger enter/exit during resize.
        .contentShape(Rectangle())
        .foregroundStyle(palette.map { PetPalette.color($0.text) } ?? Color.primary)
        .environment(\.colorScheme, model.colorMode ?? colorScheme)
        .onHover(perform: onHover)
        .onExitCommand { model.closeDetails(); onExpand(false) }
    }

    private func toggleDetails() {
        model.detailsOpen.toggle()
        onExpand(model.detailsOpen)
    }

    private var petButtonHint: String {
        if model.detailsOpen && model.revealedFromEdge {
            return petText("点击收起详情，移开鼠标后缩回屏幕边缘", "Click to close details. Move the pointer away to tuck at the edge.")
        }
        return model.detailsOpen
            ? petText("点击收起详情，或拖动调整位置", "Click to close details or drag to move.")
            : petText("点击查看详情，或拖动调整位置", "Click to see details or drag to move.")
    }

    private var petButton: some View {
        let mood = model.status.mood
        let state = DonkeyPose.forTime(0, mood: mood, reducedMotion: true).skinKey
        let stage = model.workStage.flatMap { model.skin?.poses[$0] != nil ? $0 : nil }
        let hasVariants = stage != nil || !(model.skin?.variants[state]?.isEmpty ?? true)
        let drawsDefaultPoses = model.skin?.poses["idle"] == nil && (mood == .work || mood == .rest)
        return Button(action: toggleDetails) {
            VStack(spacing: 1) {
                TimelineView(.animation(minimumInterval: mood == .rest && !hasVariants ? 1 : 0.5,
                                        paused: reduceMotion || !(drawsDefaultPoses || hasVariants))) { context in
                    let playback = PetPlayback(seconds: context.date.timeIntervalSince1970, mood: mood,
                                               stage: stage, reducedMotion: reduceMotion, interval: model.actionInterval)
                    let pose = DonkeyPose.forTime(playback.time, mood: mood, reducedMotion: reduceMotion, interval: model.actionInterval)
                    PetSkinArtwork(pose: pose, skin: model.skin, allowAnimation: true,
                                   variantTime: playback.time, stage: playback.stage, interval: model.actionInterval)
                        .frame(width: 88, height: 46)
                        .opacity(model.revealing == nil || reduceMotion ? 1 : 0)
                }
                .fixedSize()
                if !model.detailsOpen {
                    Text(model.status.text).font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background { Capsule().fill(.ultraThinMaterial) }
                }
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(petText("桌宠，", "Desktop pet, ") + model.status.text)
        .accessibilityHint(petButtonHint)
        .help(petButtonHint)
        .overlay(PetMouseCapture(click: toggleDetails, drag: onDrag, endDrag: onDragEnd))
    }

    private func comparisonColor(_ tone: PetPrivacyDisplay.Comparison.Tone) -> Color {
        switch tone {
        case .favorable:
            return (model.colorMode ?? colorScheme) == .dark ? Color(red: 0.64, green: 0.83, blue: 0.66) : Color(red: 0.22, green: 0.43, blue: 0.27)
        case .unfavorable:
            return (model.colorMode ?? colorScheme) == .dark ? Color(red: 1, green: 0.62, blue: 0.55) : Color(red: 0.69, green: 0.22, blue: 0.17)
        case .neutral: return .secondary
        }
    }

    private func metric(_ title: String, value: String?, reveal: Bool,
                        comparison: PetPrivacyDisplay.Comparison? = nil, baseline: String? = nil) -> some View {
        HStack(spacing: 4) {
            Text(title).foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            if let comparison, let baseline {
                Text(comparison.text)
                    .font(.system(size: 9, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(comparisonColor(comparison.tone))
                    .lineLimit(1)
                    .help(baseline)
                    .accessibilityLabel(Text(baseline + " " + comparison.text))
            }
            Text(PetPrivacyDisplay.value(value, reveal: reveal, status: model.status))
                .fontWeight(.medium).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.8)
        }.font(.system(size: 10.5))
    }
}
