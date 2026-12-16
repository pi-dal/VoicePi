import AppKit
import QuartzCore

private final class ExternalProcessorResultPanelWindow: NSPanel {
    var onEscapePressed: (() -> Void)?
    var onConfirmPressed: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        onEscapePressed?()
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if handleKeyboardEvent(event) {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func keyDown(with event: NSEvent) {
        if handleKeyboardEvent(event) {
            return
        }
        super.keyDown(with: event)
    }

    private func handleKeyboardEvent(_ event: NSEvent) -> Bool {
        guard event.type == .keyDown else {
            return false
        }

        switch event.keyCode {
        case 53:
            onEscapePressed?()
            return true
        case 36, 76:
            var flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            flags.remove(.numericPad)
            guard flags.isEmpty else {
                return false
            }
            onConfirmPressed?()
            return true
        default:
            return false
        }
    }
}

@MainActor
final class ExternalProcessorResultPanelController: NSWindowController {
    private static let transitionTimingFunction = CAMediaTimingFunction(controlPoints: 0.25, 1, 0.5, 1)

    private let clipboardWriter: ClipboardWriting
    private let contentController = ExternalProcessorResultPanelContentViewController()
    private var presentationGeneration: UInt64 = 0
    nonisolated(unsafe) private var localKeyMonitor: Any?

    var onInsertRequested: ((String) -> Void)?
    var onCopyRequested: ((String) -> Void)?
    var onRetryRequested: (() -> Void)?
    var onDismissRequested: (() -> Void)?

    init(clipboardWriter: ClipboardWriting? = nil) {
        self.clipboardWriter = clipboardWriter ?? GeneralClipboardWriter()

        let initialFrame = ExternalProcessorResultPanelLayout.frame(
            for: NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        )
        let panel = ExternalProcessorResultPanelWindow(
            contentRect: initialFrame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: true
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
        panel.ignoresMouseEvents = false
        panel.animationBehavior = .none
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = false

        super.init(window: panel)

        panel.contentViewController = contentController
        panel.onEscapePressed = { [weak self] in
            self?.performDismiss()
        }
        panel.onConfirmPressed = { [weak self] in
            self?.performInsert()
        }
        contentController.onOriginalCopyRequested = { [weak self] in
            _ = self?.performCopyOriginal()
        }
        contentController.onResultCopyRequested = { [weak self] in
            _ = self?.performCopyResult()
        }
        contentController.onRetryRequested = { [weak self] in
            self?.performRetry()
        }
        contentController.onDismissRequested = { [weak self] in
            self?.performDismiss()
        }
        contentController.onInsertRequested = { [weak self] in
            self?.performInsert()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let localKeyMonitor {
            NSEvent.removeMonitor(localKeyMonitor)
        }
    }

    var displayedText: String {
        contentController.displayedText
    }

    func show(payload: ExternalProcessorResultPanelPayload) {
        presentationGeneration &+= 1
        let expectedGeneration = presentationGeneration
        contentController.loadViewIfNeeded()
        contentController.setPayload(payload)
        applyCurrentFrame(animated: window?.isVisible == true)

        guard let panel = window else { return }
        if RuntimeEnvironment.isRunningTests {
            panel.orderOut(nil)
            panel.alphaValue = 1
            return
        }
        installKeyMonitorIfNeeded()
        NSApp.activate(ignoringOtherApps: true)
        if panel.isVisible {
            panel.alphaValue = 1
            panel.makeKeyAndOrderFront(nil)
            return
        }

        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            context.timingFunction = Self.transitionTimingFunction
            panel.animator().alphaValue = 1
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.presentationGeneration == expectedGeneration else { return }
                panel.alphaValue = 1
            }
        }
    }

    func hide() {
        presentationGeneration &+= 1
        removeKeyMonitor()
        guard let panel = window, panel.isVisible else {
            return
        }

        panel.orderOut(nil)
        panel.alphaValue = 1
    }

    func performInsert() {
        onInsertRequested?(contentController.displayedText)
    }

    @discardableResult
    func performCopyOriginal() -> Bool {
        let originalText = contentController.originalTextForCopy
        let didCopy = clipboardWriter.write(string: originalText)
        if didCopy {
            onCopyRequested?(originalText)
        }
        return didCopy
    }

    @discardableResult
    func performCopyResult() -> Bool {
        let resultText = contentController.resultTextForCopy
        let didCopy = clipboardWriter.write(string: resultText)
        if didCopy {
            onCopyRequested?(resultText)
        }
        return didCopy
    }

    func performRetry() {
        onRetryRequested?()
    }

    func performDismiss() {
        hide()
        onDismissRequested?()
    }

    func applyInterfaceTheme(_ theme: InterfaceTheme) {
        window?.appearance = theme.appearance
        contentController.syncAppearance()
    }

    private func applyCurrentFrame(animated: Bool) {
        guard let panel = window else { return }

        let targetFrame = frameForCurrentScreen()
        guard animated, panel.isVisible else {
            panel.setFrame(targetFrame, display: true)
            return
        }

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            context.timingFunction = Self.transitionTimingFunction
            panel.animator().setFrame(targetFrame, display: true)
        }
    }

    private func frameForCurrentScreen() -> NSRect {
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return ExternalProcessorResultPanelLayout.frame(for: visibleFrame)
    }

    private func installKeyMonitorIfNeeded() {
        guard localKeyMonitor == nil else { return }
        localKeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            guard self.window?.isVisible == true, self.window?.isKeyWindow == true else {
                return event
            }
            if self.handleMonitoredKeyEvent(event) {
                return nil
            }
            return event
        }
    }

    private func removeKeyMonitor() {
        guard let localKeyMonitor else { return }
        NSEvent.removeMonitor(localKeyMonitor)
        self.localKeyMonitor = nil
    }

    private func handleMonitoredKeyEvent(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case 53:
            performDismiss()
            return true
        case 36, 76:
            var flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            flags.remove(.numericPad)
            guard flags.isEmpty else {
                return false
            }
            performInsert()
            return true
        default:
            return false
        }
    }
}
