import AppKit
import QuartzCore

@MainActor
final class FloatingPanelController: NSWindowController {
    enum Phase {
        case recording
        case refining
        case modeSwitch
    }

    private enum PresentationStyle {
        case banner
        case hud
    }

    private static let hideTimingFunction = CAMediaTimingFunction(controlPoints: 0.35, 0.0, 0.8, 1.0)
    private static let showTimingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.2, 1.0)
    private static let resizeTimingFunction = CAMediaTimingFunction(controlPoints: 0.25, 1, 0.5, 1)

    private let minWidth: CGFloat = 260
    private let maxWidth: CGFloat = 660
    private let bottomInset: CGFloat = 44

    private let contentController = FloatingPanelContentViewController()
    private var presentationStyle: PresentationStyle = .banner
    private var autoHideTask: Task<Void, Never>?
    private var presentationGeneration: UInt64 = 0
    private(set) var isModeSwitchAutoHideScheduled = false

    var presentationGenerationForTesting: UInt64 {
        presentationGeneration
    }

    init() {
        let panel = NSPanel(
            contentRect: NSRect(
                x: 0,
                y: 0,
                width: FloatingPanelSupport.compactBannerWidth,
                height: FloatingPanelSupport.compactBannerHeight
            ),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .ignoresCycle
        ]
        panel.ignoresMouseEvents = true
        panel.animationBehavior = .none
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = false

        super.init(window: panel)

        panel.contentViewController = contentController
        contentController.panelSizeDidChange = { [weak self] width, height in
            self?.animatePanelFrame(toWidth: width, height: height)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func showRecording(
        transcript: String = "",
        sourcePreviewText: String? = nil
    ) {
        presentationGeneration &+= 1
        contentController.loadViewIfNeeded()
        autoHideTask?.cancel()
        presentationStyle = .banner
        contentController.configureBannerPresentation(
            phase: .recording,
            transcript: transcript,
            sourcePreview: sourcePreviewText,
            audioLevel: 0.02
        )
        presentIfNeeded()
    }

    func updateLive(transcript: String, level: CGFloat) {
        contentController.updateTranscript(transcript)
        contentController.updateAudioLevel(level)
    }

    func updateAudioLevel(_ level: CGFloat) {
        contentController.updateAudioLevel(level)
    }

    func showRefining(
        transcript: String,
        sourcePreviewText: String? = nil
    ) {
        presentationGeneration &+= 1
        contentController.loadViewIfNeeded()
        autoHideTask?.cancel()
        presentationStyle = .banner
        contentController.configureBannerPresentation(
            phase: .refining,
            transcript: transcript,
            sourcePreview: sourcePreviewText,
            audioLevel: 0.02
        )
        presentIfNeeded()
    }

    func showModeSwitch(
        modeTitle: String,
        refinementPromptTitle: String? = nil,
        autoHideDelayNanoseconds: UInt64? = 1_100_000_000
    ) {
        presentationGeneration &+= 1
        contentController.loadViewIfNeeded()
        autoHideTask?.cancel()
        autoHideTask = nil
        isModeSwitchAutoHideScheduled = false
        presentationStyle = .hud
        contentController.configureModeSwitchPresentation(
            title: modeTitle,
            refinementPromptTitle: refinementPromptTitle
        )
        presentIfNeeded()

        guard let autoHideDelayNanoseconds else {
            return
        }

        isModeSwitchAutoHideScheduled = true
        autoHideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: autoHideDelayNanoseconds)
            guard !Task.isCancelled, let self else { return }
            self.hide()
        }
    }

    func hide(immediately: Bool = false, completion: (() -> Void)? = nil) {
        presentationGeneration &+= 1
        let expectedGeneration = presentationGeneration
        autoHideTask?.cancel()
        autoHideTask = nil
        isModeSwitchAutoHideScheduled = false
        contentController.setPanelVisible(false)

        guard let panel = window, panel.isVisible else {
            completion?()
            return
        }

        if immediately {
            panel.orderOut(nil)
            panel.alphaValue = 1
            contentController.resetForNextSession()
            completion?()
            return
        }

        let originalFrame = panel.frame
        let scaledWidth = originalFrame.width * 0.95
        let scaledHeight = originalFrame.height * 0.95
        let targetFrame = NSRect(
            x: originalFrame.midX - scaledWidth / 2,
            y: originalFrame.midY - scaledHeight / 2,
            width: scaledWidth,
            height: scaledHeight
        )

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.22
            context.timingFunction = Self.hideTimingFunction
            panel.animator().alphaValue = 0
            panel.animator().setFrame(targetFrame, display: true)
        } completionHandler: { [weak self] in
            // AppKit runs animation completions on the main thread, but the API is not main-actor annotated.
            MainActor.assumeIsolated {
                guard let self, self.presentationGeneration == expectedGeneration else {
                    completion?()
                    return
                }

                panel.orderOut(nil)
                panel.alphaValue = 1
                panel.setFrame(originalFrame, display: false)
                self.contentController.resetForNextSession()
                completion?()
            }
        }
    }

    func reset() {
        presentationGeneration &+= 1
        contentController.loadViewIfNeeded()
        autoHideTask?.cancel()
        autoHideTask = nil
        isModeSwitchAutoHideScheduled = false
        contentController.resetForNextSession()
        presentationStyle = .banner
    }

    func applyInterfaceTheme(_ theme: InterfaceTheme) {
        window?.appearance = theme.appearance
    }

    private func presentIfNeeded() {
        guard let panel = window else { return }

        let width = clampedWidth(contentController.preferredPanelWidth)
        let targetFrame = frameForCurrentScreen(
            width: width,
            height: contentController.preferredPanelHeight
        )
        if RuntimeEnvironment.isRunningTests {
            panel.setFrame(targetFrame, display: false)
            panel.orderOut(nil)
            panel.alphaValue = 1
            contentController.setPanelVisible(false)
            return
        }

        contentController.setPanelVisible(true)
        if panel.isVisible {
            panel.alphaValue = 1
            panel.orderFrontRegardless()
            panel.setFrame(targetFrame, display: true)
            return
        }

        panel.alphaValue = 0
        panel.setFrame(targetFrame.insetBy(dx: -10, dy: -6), display: false)
        panel.contentView?.layoutSubtreeIfNeeded()
        panel.orderFrontRegardless()

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.35
            context.timingFunction = Self.showTimingFunction
            panel.animator().alphaValue = 1
            panel.animator().setFrame(targetFrame, display: true)
        }
    }

    private func animatePanelFrame(toWidth width: CGFloat, height: CGFloat) {
        guard let panel = window else { return }

        let targetFrame = frameForCurrentScreen(
            width: clampedWidth(width),
            height: height
        )

        guard panel.isVisible else {
            panel.setFrame(targetFrame, display: true)
            return
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            context.timingFunction = Self.resizeTimingFunction
            panel.animator().setFrame(targetFrame, display: true)
        }
    }

    private func clampedWidth(_ width: CGFloat) -> CGFloat {
        max(minWidth, min(maxWidth, width))
    }

    private func frameForCurrentScreen(width: CGFloat, height: CGFloat) -> NSRect {
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        switch presentationStyle {
        case .banner:
            return NSRect(
                x: round(visibleFrame.midX - width / 2),
                y: round(visibleFrame.minY + bottomInset),
                width: width,
                height: height
            )
        case .hud:
            return NSRect(
                x: round(visibleFrame.midX - width / 2),
                y: round(visibleFrame.midY - height / 2),
                width: width,
                height: height
            )
        }
    }
}
