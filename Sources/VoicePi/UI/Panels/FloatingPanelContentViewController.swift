import AppKit
import QuartzCore

@MainActor
final class FloatingPanelContentViewController: NSViewController {
    typealias Phase = FloatingPanelController.Phase

    var panelSizeDidChange: ((CGFloat, CGFloat) -> Void)?

    private let rootView = AppearanceAwareView()
    private let blurView = PanelSurfaceView()
    private let stackView = NSStackView()
    private let textStackView = NSStackView()
    private let modeSwitchContainer = NSStackView()
    private let waveformView = WaveformBarsView(frame: .zero)
    private let refiningIndicatorView = RefiningDotsView(frame: .zero)
    private let transcriptLabel = NSTextField(labelWithString: "")
    private let sourcePreviewLabel = NSTextField(labelWithString: "")
    private let modeCapsules: [ModeSwitchCapsuleView] = [
        ModeSwitchCapsuleView(title: "Disabled"),
        ModeSwitchCapsuleView(title: "Refinement"),
        ModeSwitchCapsuleView(title: "Translate")
    ]
    private let transcriptFadeMask = CAGradientLayer()
    private var heightConstraint: NSLayoutConstraint?
    private var bannerLayoutConstraints: [NSLayoutConstraint] = []
    private var modeSwitchLayoutConstraints: [NSLayoutConstraint] = []

    private static let transcriptUpdateTimingFunction = CAMediaTimingFunction(controlPoints: 0.22, 1, 0.36, 1)

    private(set) var preferredPanelWidth: CGFloat = FloatingPanelSupport.compactBannerWidth
    private(set) var preferredPanelHeight: CGFloat = FloatingPanelSupport.compactBannerHeight
    private var phase: Phase = .recording
    private var isPanelVisible = false
    private var isBatchingPresentationUpdates = false
    private var sourcePreview: String?
    private var sizingState = FloatingPanelSizingState()
    private var transcriptPresentationState = FloatingPanelTranscriptPresentationState()
    private var cachedMeasuredText: String?
    private var cachedMeasuredWidth: CGFloat = 0
    private let recordingIndicatorSpacing: CGFloat = FloatingPanelSupport.recordingIndicatorSpacing
    private let refiningIndicatorSpacing: CGFloat = FloatingPanelSupport.refiningIndicatorSpacing
    private let transcriptFadeWidth: CGFloat = 28
    private let transcriptUpdateAnimationKey = "voicepi.transcriptUpdate"

    override func viewDidLayout() {
        super.viewDidLayout()
        updateTranscriptFadeMask()
    }

    override func loadView() {
        view = rootView
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        rootView.onAppearanceChange = { [weak self] in
            self?.syncAppearance()
        }
        rootView.wantsLayer = true
        rootView.layer?.masksToBounds = false

        blurView.translatesAutoresizingMaskIntoConstraints = false
        blurView.layer?.cornerRadius = 28
        blurView.layer?.masksToBounds = true

        transcriptFadeMask.startPoint = CGPoint(x: 0, y: 0.5)
        transcriptFadeMask.endPoint = CGPoint(x: 1, y: 0.5)
        transcriptFadeMask.colors = [
            NSColor.clear.cgColor,
            NSColor.white.cgColor,
            NSColor.white.cgColor
        ]

        transcriptLabel.translatesAutoresizingMaskIntoConstraints = false
        transcriptLabel.font = .systemFont(ofSize: 15, weight: .medium)
        transcriptLabel.textColor = NSColor.white.withAlphaComponent(0.96)
        transcriptLabel.lineBreakMode = .byTruncatingHead
        transcriptLabel.maximumNumberOfLines = 1
        transcriptLabel.wantsLayer = true
        transcriptLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        transcriptLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

        sourcePreviewLabel.translatesAutoresizingMaskIntoConstraints = false
        sourcePreviewLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
        sourcePreviewLabel.textColor = NSColor.white.withAlphaComponent(0.62)
        sourcePreviewLabel.lineBreakMode = .byTruncatingTail
        sourcePreviewLabel.maximumNumberOfLines = 1
        sourcePreviewLabel.isHidden = true
        sourcePreviewLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        sourcePreviewLabel.setContentHuggingPriority(.defaultLow, for: .horizontal)

        textStackView.translatesAutoresizingMaskIntoConstraints = false
        textStackView.orientation = .vertical
        textStackView.spacing = 1
        textStackView.alignment = .leading
        textStackView.detachesHiddenViews = true
        textStackView.addArrangedSubview(transcriptLabel)
        textStackView.addArrangedSubview(sourcePreviewLabel)

        waveformView.translatesAutoresizingMaskIntoConstraints = false
        waveformView.identifier = NSUserInterfaceItemIdentifier("voicepi-recording-waveform")
        waveformView.setContentHuggingPriority(.required, for: .horizontal)
        waveformView.setContentCompressionResistancePriority(.required, for: .horizontal)

        refiningIndicatorView.translatesAutoresizingMaskIntoConstraints = false
        refiningIndicatorView.identifier = NSUserInterfaceItemIdentifier("voicepi-refining-indicator")
        refiningIndicatorView.isHidden = true
        refiningIndicatorView.setContentHuggingPriority(.required, for: .horizontal)
        refiningIndicatorView.setContentCompressionResistancePriority(.required, for: .horizontal)

        stackView.translatesAutoresizingMaskIntoConstraints = false
        stackView.orientation = .horizontal
        stackView.spacing = recordingIndicatorSpacing
        stackView.alignment = .centerY
        stackView.detachesHiddenViews = true
        stackView.edgeInsets = NSEdgeInsets(top: 12, left: 18, bottom: 12, right: 18)

        modeSwitchContainer.translatesAutoresizingMaskIntoConstraints = false
        modeSwitchContainer.orientation = .horizontal
        modeSwitchContainer.spacing = 12
        modeSwitchContainer.alignment = .centerY
        modeSwitchContainer.distribution = .fillEqually
        modeSwitchContainer.detachesHiddenViews = true
        modeSwitchContainer.edgeInsets = NSEdgeInsets(top: 18, left: 18, bottom: 18, right: 18)
        modeSwitchContainer.isHidden = true

        rootView.addSubview(blurView)
        blurView.addSubview(stackView)
        blurView.addSubview(modeSwitchContainer)

        stackView.addArrangedSubview(waveformView)
        stackView.addArrangedSubview(refiningIndicatorView)
        stackView.addArrangedSubview(textStackView)
        stackView.setCustomSpacing(recordingIndicatorSpacing, after: waveformView)
        stackView.setCustomSpacing(refiningIndicatorSpacing, after: refiningIndicatorView)
        modeCapsules.forEach(modeSwitchContainer.addArrangedSubview)

        NSLayoutConstraint.activate([
            blurView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            blurView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            blurView.topAnchor.constraint(equalTo: rootView.topAnchor),
            blurView.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),

            waveformView.widthAnchor.constraint(equalToConstant: 44),
            waveformView.heightAnchor.constraint(equalToConstant: 32),
            refiningIndicatorView.widthAnchor.constraint(equalToConstant: 44),
            refiningIndicatorView.heightAnchor.constraint(equalToConstant: 32),
        ])
        bannerLayoutConstraints = [
            stackView.leadingAnchor.constraint(equalTo: blurView.leadingAnchor),
            stackView.trailingAnchor.constraint(equalTo: blurView.trailingAnchor),
            stackView.topAnchor.constraint(equalTo: blurView.topAnchor),
            stackView.bottomAnchor.constraint(equalTo: blurView.bottomAnchor)
        ]
        modeSwitchLayoutConstraints = [
            modeSwitchContainer.leadingAnchor.constraint(equalTo: blurView.leadingAnchor),
            modeSwitchContainer.trailingAnchor.constraint(equalTo: blurView.trailingAnchor),
            modeSwitchContainer.topAnchor.constraint(equalTo: blurView.topAnchor),
            modeSwitchContainer.bottomAnchor.constraint(equalTo: blurView.bottomAnchor)
        ]
        NSLayoutConstraint.activate(bannerLayoutConstraints)

        let heightConstraint = rootView.heightAnchor.constraint(equalToConstant: FloatingPanelSupport.compactBannerHeight)
        heightConstraint.isActive = true
        self.heightConstraint = heightConstraint

        setPhase(.recording)
        updateTranscript("")
        waveformView.update(level: 0.02)
    }

    func setPanelVisible(_ visible: Bool) {
        isPanelVisible = visible
        syncAnimationsForCurrentState()
    }

    func configureBannerPresentation(
        phase: Phase,
        transcript: String,
        sourcePreview: String?,
        audioLevel: CGFloat
    ) {
        isBatchingPresentationUpdates = true
        setPhase(phase)
        updateTranscript(transcript)
        updateSourcePreview(sourcePreview)
        updateAudioLevel(audioLevel)
        isBatchingPresentationUpdates = false
        recalculatePreferredWidth(notifyDelegate: false)
    }

    func configureModeSwitchPresentation(
        title: String,
        refinementPromptTitle: String?
    ) {
        isBatchingPresentationUpdates = true
        setPhase(.modeSwitch)
        updateModeSwitchTitle(title, refinementPromptTitle: refinementPromptTitle)
        isBatchingPresentationUpdates = false
        recalculatePreferredWidth(notifyDelegate: false)
    }

    func setPhase(_ phase: Phase) {
        self.phase = phase
        waveformView.isHidden = phase != .recording
        refiningIndicatorView.isHidden = phase != .refining
        syncAnimationsForCurrentState()
        applyLayout(for: phase)
        stackView.isHidden = phase == .modeSwitch
        modeSwitchContainer.isHidden = phase != .modeSwitch
        transcriptLabel.alignment = .left
        updateDisplayedText()
        syncAppearance()
    }

    func updateTranscript(_ transcript: String) {
        let update = transcriptPresentationState.prepareUpdate(
            for: .init(phase),
            transcript: transcript
        )
        setTranscriptText(
            update.displayedText,
            animated: shouldAnimateTranscriptUpdate(to: update.displayedText)
        )
        if update.requiresLayoutRecalculation {
            recalculatePreferredWidth()
        }
    }

    func updateModeSwitchTitle(_ title: String, refinementPromptTitle: String? = nil) {
        updateModeSelection(title, refinementPromptTitle: refinementPromptTitle)
        recalculatePreferredWidth()
    }

    func updateSourcePreview(_ sourcePreview: String?) {
        self.sourcePreview = sourcePreview?.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayedPreview = FloatingPanelSupport.displayedSourcePreview(self.sourcePreview)
        sourcePreviewLabel.stringValue = displayedPreview ?? ""
        sourcePreviewLabel.isHidden = displayedPreview == nil
        recalculatePreferredWidth()
    }

    func updateAudioLevel(_ level: CGFloat) {
        waveformView.update(level: level)
    }

    func resetForNextSession() {
        isPanelVisible = false
        sizingState = FloatingPanelSizingState()
        transcriptPresentationState.reset()
        cachedMeasuredText = nil
        cachedMeasuredWidth = 0
        phase = .recording
        sourcePreview = nil
        transcriptLabel.stringValue = ""
        sourcePreviewLabel.stringValue = ""
        sourcePreviewLabel.isHidden = true
        waveformView.isHidden = false
        waveformView.setAnimating(false)
        refiningIndicatorView.isHidden = true
        refiningIndicatorView.setAnimating(false)
        waveformView.update(level: 0.02)
        updateTranscriptFadeMask()
        recalculatePreferredWidth()
    }

    private func syncAnimationsForCurrentState() {
        let shouldAnimate = isPanelVisible && !RuntimeEnvironment.isRunningTests
        waveformView.setAnimating(shouldAnimate && phase == .recording)
        refiningIndicatorView.setAnimating(shouldAnimate && phase == .refining)
    }

    private func updateDisplayedText() {
        let currentText = transcriptLabel.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)

        switch phase {
        case .recording:
            let update = transcriptPresentationState.prepareDisplayedText(
                currentText.isEmpty || Self.isRefiningPlaceholder(currentText)
                    ? FloatingPanelSupport.displayedTranscript(for: .recording, transcript: "")
                    : currentText,
                for: .recording
            )
            setTranscriptText(update.displayedText, animated: false)
            if update.requiresLayoutRecalculation {
                recalculatePreferredWidth()
            }
        case .refining:
            let update = transcriptPresentationState.prepareDisplayedText(
                currentText.isEmpty
                    ? FloatingPanelSupport.displayedTranscript(for: .refining, transcript: "")
                    : currentText,
                for: .refining
            )
            setTranscriptText(update.displayedText, animated: false)
            if update.requiresLayoutRecalculation {
                recalculatePreferredWidth()
            }
        case .modeSwitch:
            _ = transcriptPresentationState.prepareDisplayedText(currentText, for: .modeSwitch)
            updateModeSelection(currentText.isEmpty ? "Disabled" : currentText, refinementPromptTitle: nil)
            recalculatePreferredWidth()
        }
    }

    private func updateModeSelection(_ title: String, refinementPromptTitle: String?) {
        modeCapsules.forEach { capsule in
            if capsule.title == PostProcessingMode.refinement.title {
                capsule.setSubtitle(refinementPromptTitle ?? "Polish")
            }
            capsule.setSelected(capsule.title == title, animated: view.window?.isVisible == true)
        }
    }

    private func setTranscriptText(_ text: String, animated: Bool) {
        guard transcriptLabel.stringValue != text else {
            updateTranscriptFadeMask()
            return
        }

        if animated {
            animateTranscriptUpdate()
        }

        transcriptLabel.stringValue = text
        updateTranscriptFadeMask()
    }

    private static func isRefiningPlaceholder(_ text: String) -> Bool {
        FloatingPanelTranscriptPresentationState.isRefiningPlaceholder(text)
    }

    private func recalculatePreferredWidth(notifyDelegate: Bool = true) {
        guard !isBatchingPresentationUpdates else { return }

        let transcript = effectiveTranscriptForSizing()
        let measuredWidth: CGFloat?
        if phase == .modeSwitch {
            measuredWidth = nil
        } else if phase == .recording,
                  let locked = sizingState.lockedRecordingWidth,
                  locked >= FloatingPanelSupport.maximumBannerWidth {
            measuredWidth = nil
        } else {
            measuredWidth = measuredTranscriptWidth(for: transcript)
        }

        let preferredSize = sizingState.preferredSize(
            for: phase,
            transcript: transcript,
            sourcePreview: sourcePreview,
            measuredTextWidth: measuredWidth
        )
        let previousWidth = preferredPanelWidth
        let previousHeight = preferredPanelHeight
        preferredPanelWidth = preferredSize.width
        preferredPanelHeight = preferredSize.height
        heightConstraint?.constant = preferredPanelHeight
        guard notifyDelegate,
              previousWidth != preferredPanelWidth || previousHeight != preferredPanelHeight else {
            return
        }
        panelSizeDidChange?(preferredPanelWidth, preferredPanelHeight)
    }

    private func applyLayout(for phase: Phase) {
        if phase == .modeSwitch {
            NSLayoutConstraint.deactivate(bannerLayoutConstraints)
            NSLayoutConstraint.activate(modeSwitchLayoutConstraints)
        } else {
            NSLayoutConstraint.deactivate(modeSwitchLayoutConstraints)
            NSLayoutConstraint.activate(bannerLayoutConstraints)
        }
    }

    private func shouldAnimateTranscriptUpdate(to text: String) -> Bool {
        phase == .recording && transcriptNeedsFade(for: text)
    }

    private func animateTranscriptUpdate() {
        guard view.window?.isVisible == true, let layer = transcriptLabel.layer else { return }

        layer.removeAnimation(forKey: transcriptUpdateAnimationKey)

        let opacity = CABasicAnimation(keyPath: "opacity")
        opacity.fromValue = 0.78
        opacity.toValue = 1

        let translation = CABasicAnimation(keyPath: "transform.translation.x")
        translation.fromValue = 5
        translation.toValue = 0

        let group = CAAnimationGroup()
        group.animations = [opacity, translation]
        group.duration = 0.14
        group.timingFunction = Self.transcriptUpdateTimingFunction

        layer.add(group, forKey: transcriptUpdateAnimationKey)
    }

    private func updateTranscriptFadeMask() {
        guard let layer = transcriptLabel.layer else { return }

        let bounds = transcriptLabel.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }
        guard transcriptNeedsFade() else {
            layer.mask = nil
            return
        }

        let fadeFraction = max(0.08, min(0.22, transcriptFadeWidth / bounds.width))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        transcriptFadeMask.frame = bounds
        transcriptFadeMask.locations = [0, NSNumber(value: Double(fadeFraction)), 1]
        layer.mask = transcriptFadeMask
        CATransaction.commit()
    }

    private func transcriptNeedsFade(for text: String? = nil) -> Bool {
        measuredTranscriptWidth(for: text) > maximumVisibleTranscriptWidth(for: phase)
    }

    private func effectiveTranscriptForSizing() -> String {
        let transcript = transcriptLabel.stringValue
        if transcript.isEmpty {
            return FloatingPanelSupport.displayedTranscript(for: phase, transcript: transcript)
        }
        return transcript
    }

    private func maximumVisibleTranscriptWidth(for phase: Phase) -> CGFloat {
        FloatingPanelSupport.maximumVisibleTranscriptWidth(for: phase)
    }

    private func measuredTranscriptWidth(for text: String? = nil) -> CGFloat {
        let target = text ?? transcriptLabel.stringValue
        if cachedMeasuredText == target {
            return cachedMeasuredWidth
        }
        let width = FloatingPanelSupport.measuredTranscriptWidth(
            for: target,
            font: transcriptLabel.font ?? .systemFont(ofSize: 15, weight: .medium)
        )
        cachedMeasuredText = target
        cachedMeasuredWidth = width
        return width
    }

    private func syncAppearance() {
        let palette = FloatingPanelPalette(appearance: view.effectiveAppearance, phase: phase)
        blurView.layer?.backgroundColor = palette.backgroundColor.cgColor
        blurView.layer?.borderWidth = 1
        blurView.layer?.borderColor = palette.borderColor.cgColor
        transcriptLabel.textColor = palette.textColor
        sourcePreviewLabel.textColor = palette.textColor.withAlphaComponent(0.62)
        waveformView.applyAppearance(barColor: palette.waveformColor)
        refiningIndicatorView.applyAppearance(dotColor: palette.waveformColor)
        modeCapsules.forEach { $0.applyPalette(palette) }
    }
}
