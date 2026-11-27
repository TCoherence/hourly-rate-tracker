import AppKit
import SwiftUI

private func petText(_ chinese: String, _ english: String) -> String {
    let language = Locale.preferredLanguages.first?.lowercased() ?? "en"
    return language.hasPrefix("zh") ? chinese : english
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
    static func value(_ value: String?, reveal: Bool, status: PetTrackingStatus) -> String {
        if status == .unknown { return "—" }
        return reveal ? (value ?? "—") : "***"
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

@MainActor final class FloatingPetModel: ObservableObject {
    @Published var status: PetTrackingStatus = .unknown
    @Published var actualRate: String?
    @Published var theoreticalRate: String?
    @Published var workHours: String?
    @Published var standardHours: String?
    @Published var isBusy = false
    @Published var isTrackingEnabled = false
    @Published var canEnableTracking = false
    // These deliberately start hidden and are never persisted. Browser privacy
    // settings belong to a different storage container and are not assumed.
    @Published var showNumbers = false
    @Published var showTime = false
    @Published fileprivate var hovered = false
    @Published fileprivate var pinned = false
    @Published fileprivate var bob = false
    @Published fileprivate var petOnRight = false
    fileprivate var dragging = false
    var onTogglePause: (() -> Void)?
    var onEnableTracking: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onOpenDashboard: (() -> Void)?
    var onHide: (() -> Void)?

    func resetPrivacy() { showNumbers = false; showTime = false; hovered = false; pinned = false }
}

private final class PetPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor final class FloatingPetWindowController: NSWindowController {
    private let model: FloatingPetModel
    private let collapsed = NSSize(width: 128, height: 84)
    private let expanded = NSSize(width: 228, height: 140)
    private var dragOrigin: NSPoint?

    init(model: FloatingPetModel) {
        self.model = model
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
            onDragEnd: { [weak self] in self?.finishDrag() }))
        if !panel.setFrameUsingName("HourlyRateFloatingPet"), let screen = NSScreen.main {
            let bounds = screen.visibleFrame
            panel.setFrameOrigin(NSPoint(x: bounds.maxX - collapsed.width - 24,
                                         y: bounds.midY - collapsed.height / 2))
        }
        constrainToScreen()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func showWindow(_ sender: Any?) {
        // Reopening an overlay on a shared screen must not reveal values.
        model.resetPrivacy()
        resize(false)
        constrainToScreen()
        super.showWindow(sender)
    }

    private func resize(_ open: Bool) {
        guard let panel = window else { return }
        // The closed pet floats directly on the desktop; only the expanded
        // controls have a card and window shadow.
        panel.hasShadow = open
        let old = panel.frame, size = open ? expanded : collapsed
        guard old.size != size else { return }
        // Keep the animal under the pointer when the wider card opens. At the
        // right screen edge put it on the right instead of shifting it away.
        let leftPetCenter: CGFloat = 41, rightPetCenter: CGFloat = 187
        let center = old.minX + (open ? collapsed.width / 2 : (model.petOnRight ? rightPetCenter : leftPetCenter))
        if open, let screen = panel.screen ?? NSScreen.main {
            model.petOnRight = center - leftPetCenter + expanded.width > screen.visibleFrame.maxX
        }
        let x = center - (open ? (model.petOnRight ? rightPetCenter : leftPetCenter) : collapsed.width / 2)
        panel.setFrame(NSRect(x: x, y: old.maxY - size.height,
                              width: size.width, height: size.height), display: true)
        constrainToScreen()
    }

    private func drag(_ value: CGSize) {
        guard let panel = window else { return }
        if dragOrigin == nil {
            dragOrigin = panel.frame.origin
            model.dragging = true
        }
        guard let origin = dragOrigin else { return }
        panel.setFrameOrigin(NSPoint(x: origin.x + value.width, y: origin.y + value.height))
    }

    private func finishDrag() {
        dragOrigin = nil
        constrainToScreen()
        window?.saveFrame(usingName: "HourlyRateFloatingPet")
        model.dragging = false
        if let panel = window {
            model.hovered = panel.frame.contains(NSEvent.mouseLocation)
            resize(model.hovered || model.pinned)
        }
    }

    private func constrainToScreen() {
        guard let panel = window else { return }
        // Pick the display containing most of the window; recover to the main
        // display when a previously attached monitor is no longer present.
        let frame = panel.frame
        let screen = NSScreen.screens.max { a, b in
            let aa = a.visibleFrame.intersection(frame), bb = b.visibleFrame.intersection(frame)
            return max(0, aa.width) * max(0, aa.height) < max(0, bb.width) * max(0, bb.height)
        } ?? NSScreen.main
        guard let bounds = screen?.visibleFrame else { return }
        let x = min(max(frame.minX, bounds.minX), max(bounds.minX, bounds.maxX - frame.width))
        let y = min(max(frame.minY, bounds.minY), max(bounds.minY, bounds.maxY - frame.height))
        if x != frame.minX || y != frame.minY { panel.setFrameOrigin(NSPoint(x: x, y: y)) }
    }
}

enum DonkeyMood: Equatable { case neutral, work, rest, sleep }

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
          <g class="donkey-sleep-props" fill="none" stroke="#8da8ce" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round">
            <path d="M100 29h7l-7 7h7m6-19h8l-8 8h8"/>
            <path d="M119 37a11 11 0 0 0 13 14 10 10 0 1 1-13-14z" fill="#f2d487" stroke="#c2a15b" stroke-width="1.3"/>
          </g>
        </svg>
"""#

    static func image(_ mood: DonkeyMood) -> NSImage? {
        guard let document = try? XMLDocument(xmlString: source, options: []) else { return nil }
        let hidden: [String]
        switch mood {
        case .neutral: hidden = ["donkey-face-work", "donkey-work-props", "donkey-face-rest", "donkey-rest-props", "donkey-face-sleep", "donkey-sleep-props"]
        case .work: hidden = ["donkey-face-neutral", "donkey-face-rest", "donkey-rest-props", "donkey-face-sleep", "donkey-sleep-props"]
        case .rest: hidden = ["donkey-face-neutral", "donkey-face-work", "donkey-work-props", "donkey-face-sleep", "donkey-sleep-props"]
        case .sleep: hidden = ["donkey-face-neutral", "donkey-face-work", "donkey-work-props", "donkey-face-rest", "donkey-rest-props", "donkey-table"]
        }
        for name in hidden {
            // AppKit's SVG renderer ignores CSS display/visibility on some
            // systems, so remove the unused expression and props explicitly.
            guard let nodes = try? document.nodes(forXPath: "//*[@class='\(name)']") else { return nil }
            nodes.forEach { $0.detach() }
        }
        return NSImage(data: document.xmlData)
    }
}

private struct FloatingPetView: View {
    @ObservedObject var model: FloatingPetModel
    let onExpand: (Bool) -> Void
    let onDrag: (CGSize) -> Void
    let onDragEnd: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var isOpen: Bool { model.hovered || model.pinned }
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

    var body: some View {
        VStack(spacing: isOpen ? 3 : 0) {
            if isOpen {
                HStack(spacing: 4) {
                    if !model.petOnRight { petButton }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.status.text).font(.system(size: 10, weight: .semibold))
                            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                        HStack(spacing: 3) {
                            Button(model.showNumbers ? petText("隐藏金额", "Hide pay") : petText("显示金额", "Show pay")) { model.showNumbers.toggle() }
                                .help(petText("浮窗独立控制时薪显示", "Show or hide rates in this floating window"))
                                .accessibilityIdentifier("floating.toggleAmounts")
                            Button(model.showTime ? petText("隐藏工时", "Hide hours") : petText("显示工时", "Show hours")) { model.showTime.toggle() }
                                .help(petText("浮窗独立控制工时显示", "Show or hide hours in this floating window"))
                                .accessibilityIdentifier("floating.toggleHours")
                        }.font(.system(size: 9.5)).controlSize(.small)
                    }
                    if model.petOnRight { petButton }
                }.padding(.horizontal, 8).padding(.top, 4)
                VStack(alignment: .leading, spacing: 3) {
                    metric(petText("实际时薪", "Effective rate"), value: model.actualRate, reveal: model.showNumbers)
                    metric(petText("理论时薪", "Theoretical rate"), value: model.theoreticalRate, reveal: model.showNumbers)
                    metric(petText("实际工时", "Hours worked"), value: model.workHours, reveal: model.showTime)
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
                        Button(petText("隐藏", "Hide")) { model.resetPrivacy(); model.onHide?() }
                            .disabled(model.onHide == nil)
                    }.font(.system(size: 10)).controlSize(.small).padding(.top, 2)
                }
                .padding(.horizontal, 9).padding(.bottom, 6)
                .transition(.opacity)
            } else {
                petButton
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background {
            if isOpen {
                RoundedRectangle(cornerRadius: 16).fill(.regularMaterial)
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(coral.opacity(0.45), lineWidth: 1))
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 18))
        .onHover { inside in
            guard !model.dragging else { return }
            model.hovered = inside
            onExpand(isOpen)
        }
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) { model.bob = true }
        }
        .onExitCommand { model.pinned = false; model.hovered = false; onExpand(false) }
    }

    private var petButton: some View {
        Button(action: { model.pinned.toggle(); onExpand(isOpen) }) {
            VStack(spacing: 1) {
                if let image = DonkeyArtwork.image(model.status.mood) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fit)
                        .frame(width: isOpen ? 66 : 110, height: isOpen ? 34 : 58)
                        .offset(y: model.bob && !reduceMotion && (model.status == .recording || model.status == .paused || model.status == .nightPaused) ? -1.5 : 0)
                }
                if !isOpen {
                    Text(model.status.text).font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background { Capsule().fill(.ultraThinMaterial) }
                }
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(petText("工作小驴，", "Work donkey, ") + model.status.text)
        .accessibilityHint(model.pinned ? petText("按下取消固定，移开鼠标后收起；可拖动调整位置", "Press to unpin; move the pointer away to collapse. Drag to move.") : petText("按下固定详情，可拖动调整位置", "Press to pin details; drag to move"))
        .help(petText("点击固定或取消固定；拖动小驴移动浮窗", "Click to pin or unpin; drag the donkey to move"))
        .overlay(PetMouseCapture(click: { model.pinned.toggle(); onExpand(isOpen) },
                                 drag: onDrag, endDrag: onDragEnd))
    }

    private func metric(_ title: String, value: String?, reveal: Bool) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Text(PetPrivacyDisplay.value(value, reveal: reveal, status: model.status))
                .fontWeight(.medium).monospacedDigit()
        }.font(.system(size: 10.5))
    }
}
