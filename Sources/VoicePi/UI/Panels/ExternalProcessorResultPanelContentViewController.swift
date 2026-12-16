import AppKit

@MainActor
final class ExternalProcessorResultPanelContentViewController: NSViewController {
    private let rootView = NSView()
    private let cardView = PanelSurfaceView()
    private let headerContainer = NSView()
    private let closeButton = NSButton(title: "", target: nil, action: nil)
    private let brandStack = NSStackView()
    private let appIconView = NSImageView()
    private let titleLabel = NSTextField(labelWithString: "")

    private let sourceRow = NSView()
    private let sourceIconView = NSImageView()
    private let sourceTextStack = NSStackView()
    private let originalSectionLabel = NSTextField(labelWithString: "")
    private let sourcePreviewLabel = NSTextField(wrappingLabelWithString: "")
    private let originalCopyButton = NSButton(title: "", target: nil, action: nil)

    private let resultContainer = NSView()
    private let resultHeader = NSView()
    private let resultHeaderSeparator = NSView()
    private let resultTitleStack = NSStackView()
    private let resultIconView = NSImageView()
    private let resultSectionLabel = NSTextField(labelWithString: "")
    private let resultStatusBadge = NSView()
    private let resultStatusLabel = NSTextField(labelWithString: "")
    private let resultCopyButton = NSButton(title: "", target: nil, action: nil)

    private let footerRow = NSView()
    private let hintLabel = NSTextField(labelWithString: "")
    private lazy var retryButton = StyledSettingsButton(
        title: "",
        role: .secondary,
        target: self,
        action: #selector(retryPressed)
    )
    private lazy var insertButton = StyledSettingsButton(
        title: "",
        role: .primary,
        target: self,
        action: #selector(insertPressed)
    )
    private let resultScrollView = NSScrollView()
    private let resultTextView = NSTextView()

    private var state: ExternalProcessorResultPanelPresentationState?
    private var lastLayoutContentSize: NSSize = .zero
    private var lastLayoutText: String?

    var onOriginalCopyRequested: (() -> Void)?
    var onResultCopyRequested: (() -> Void)?
    var onRetryRequested: (() -> Void)?
    var onInsertRequested: (() -> Void)?
    var onDismissRequested: (() -> Void)?

    override func loadView() {
        view = rootView
    }

    override func viewDidLoad() {
        super.viewDidLoad()

        rootView.wantsLayer = true
        rootView.layer?.cornerRadius = 28
        rootView.layer?.masksToBounds = true

        cardView.translatesAutoresizingMaskIntoConstraints = false
        cardView.layer?.cornerRadius = 28
        cardView.layer?.masksToBounds = true
        cardView.layer?.borderWidth = 1

        configureHeader()
        configureSourceRow()
        configureResultSection()
        configureFooter()
        configureTextView(resultTextView)
        configureScrollView(resultScrollView, textView: resultTextView)

        let contentStack = NSStackView(views: [
            headerContainer,
            sourceRow,
            resultContainer,
            footerRow
        ])
        contentStack.translatesAutoresizingMaskIntoConstraints = false
        contentStack.orientation = .vertical
        contentStack.alignment = .leading
        contentStack.spacing = 12

        rootView.addSubview(cardView)
        cardView.addSubview(contentStack)

        NSLayoutConstraint.activate([
            cardView.leadingAnchor.constraint(equalTo: rootView.leadingAnchor),
            cardView.trailingAnchor.constraint(equalTo: rootView.trailingAnchor),
            cardView.topAnchor.constraint(equalTo: rootView.topAnchor),
            cardView.bottomAnchor.constraint(equalTo: rootView.bottomAnchor),

            contentStack.leadingAnchor.constraint(equalTo: cardView.leadingAnchor, constant: 22),
            contentStack.trailingAnchor.constraint(equalTo: cardView.trailingAnchor, constant: -22),
            contentStack.topAnchor.constraint(equalTo: cardView.topAnchor, constant: 18),
            contentStack.bottomAnchor.constraint(equalTo: cardView.bottomAnchor, constant: -18),

            headerContainer.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
            sourceRow.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
            resultContainer.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
            footerRow.widthAnchor.constraint(equalTo: contentStack.widthAnchor),
            sourceRow.heightAnchor.constraint(greaterThanOrEqualToConstant: 50),
            resultContainer.heightAnchor.constraint(greaterThanOrEqualToConstant: 190)
        ])

        setPayload(
            ExternalProcessorResultPanelPayload(
                resultText: "Preview result",
                originalText: "Preview original"
            )!
        )
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        updateResultTextLayout()
    }

    func setPayload(_ payload: ExternalProcessorResultPanelPayload) {
        state = ExternalProcessorResultPanelPresentationState(payload: payload)
        syncState()
    }

    func syncAppearance() {
        cardView.appearance = view.window?.appearance
        let appearance = view.window?.effectiveAppearance ?? view.effectiveAppearance
        let cardChrome = PanelTheme.surfaceChrome(for: appearance, style: .card)
        let rowChrome = PanelTheme.surfaceChrome(for: appearance, style: .row)
        let pillChrome = PanelTheme.surfaceChrome(for: appearance, style: .pill)
        let titleColor = PanelTheme.titleText(for: appearance)
        let subtitleColor = PanelTheme.subtitleText(for: appearance)

        cardView.layer?.backgroundColor = cardChrome.background.cgColor
        cardView.layer?.borderColor = cardChrome.border.cgColor
        resultContainer.layer?.backgroundColor = rowChrome.background.cgColor
        resultContainer.layer?.borderColor = rowChrome.border.cgColor
        resultHeaderSeparator.layer?.backgroundColor = rowChrome.border.cgColor
        resultStatusBadge.layer?.backgroundColor = pillChrome.background.cgColor
        resultStatusBadge.layer?.borderColor = pillChrome.border.cgColor

        [titleLabel, originalSectionLabel, resultSectionLabel].forEach {
            $0.textColor = titleColor
        }
        sourceIconView.contentTintColor = subtitleColor
        resultIconView.contentTintColor = subtitleColor
        hintLabel.textColor = subtitleColor
        sourcePreviewLabel.textColor = subtitleColor
        resultTextView.textColor = titleColor
        resultTextView.font = .systemFont(ofSize: 14, weight: .regular)
        resultTextView.backgroundColor = .clear
        resultStatusLabel.textColor = PanelTheme.accent(for: appearance)
        [closeButton, originalCopyButton, resultCopyButton].forEach {
            $0.contentTintColor = subtitleColor
        }
    }

    var displayedText: String {
        state?.resultDisplayText ?? ""
    }

    var originalTextForCopy: String {
        state?.originalCopyText ?? ""
    }

    var resultTextForCopy: String {
        state?.resultCopyText ?? ""
    }

    private func syncState() {
        guard let state else { return }
        titleLabel.stringValue = state.titleText
        originalSectionLabel.stringValue = state.originalSectionTitle
        resultSectionLabel.stringValue = state.resultSectionTitle
        hintLabel.stringValue = state.interactionHintText
        sourcePreviewLabel.stringValue = state.originalPreviewText
        resultTextView.string = state.resultDisplayText
        originalCopyButton.toolTip = state.originalCopyButtonTitle
        resultCopyButton.toolTip = state.resultCopyButtonTitle
        retryButton.title = state.retryButtonTitle
        insertButton.title = state.insertButtonTitle
        retryButton.applyAppearance(isSelected: false)
        insertButton.applyAppearance(isSelected: false)
        resultStatusLabel.stringValue = state.resultStatusText
        resultStatusBadge.isHidden = state.resultStatusText.isEmpty
        resultCopyButton.isEnabled = !state.resultCopyText.isEmpty
        originalCopyButton.isEnabled = !state.originalCopyText.isEmpty
        updateResultTextLayout()
    }

    private func configureTextView(_ textView: NSTextView) {
        textView.isEditable = false
        textView.isSelectable = true
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.drawsBackground = false
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: 120)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainerInset = NSSize(width: 2, height: 4)
        textView.textContainer?.lineFragmentPadding = 0
        textView.font = .systemFont(ofSize: 14, weight: .regular)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.frame = NSRect(x: 0, y: 0, width: 1, height: 120)
    }

    private func configureScrollView(_ scrollView: NSScrollView, textView: NSTextView) {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.autohidesScrollers = true
        scrollView.documentView = textView
    }

    private func configureIconButton(_ button: NSButton, symbolName: String, action: Selector) {
        button.translatesAutoresizingMaskIntoConstraints = false
        button.target = self
        button.action = action
        button.isBordered = false
        button.bezelStyle = .regularSquare
        button.title = ""
        button.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleProportionallyDown
    }

    private func configureFooterButton(_ button: NSButton, action: Selector) {
        button.translatesAutoresizingMaskIntoConstraints = false
        button.target = self
        button.action = action
    }

    private func configureHeader() {
        headerContainer.translatesAutoresizingMaskIntoConstraints = false

        configureIconButton(closeButton, symbolName: "xmark", action: #selector(closePressed))

        brandStack.translatesAutoresizingMaskIntoConstraints = false
        brandStack.orientation = .horizontal
        brandStack.alignment = .centerY
        brandStack.spacing = 6

        appIconView.translatesAutoresizingMaskIntoConstraints = false
        appIconView.image = VoicePiBrandIcon.appIconImage()
        appIconView.imageScaling = .scaleProportionallyUpOrDown

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)

        headerContainer.addSubview(closeButton)
        brandStack.addArrangedSubview(appIconView)
        brandStack.addArrangedSubview(titleLabel)
        headerContainer.addSubview(brandStack)

        NSLayoutConstraint.activate([
            headerContainer.heightAnchor.constraint(equalToConstant: 34),
            closeButton.trailingAnchor.constraint(equalTo: headerContainer.trailingAnchor),
            closeButton.centerYAnchor.constraint(equalTo: headerContainer.centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 22),
            closeButton.heightAnchor.constraint(equalToConstant: 22),
            brandStack.centerXAnchor.constraint(equalTo: headerContainer.centerXAnchor),
            brandStack.centerYAnchor.constraint(equalTo: headerContainer.centerYAnchor),
            appIconView.widthAnchor.constraint(equalToConstant: 18),
            appIconView.heightAnchor.constraint(equalToConstant: 18)
        ])
    }

    private func configureSourceRow() {
        sourceRow.translatesAutoresizingMaskIntoConstraints = false

        sourceIconView.translatesAutoresizingMaskIntoConstraints = false
        sourceIconView.image = NSImage(systemSymbolName: "text.quote", accessibilityDescription: "Source")
        sourceIconView.imageScaling = .scaleProportionallyDown

        sourceTextStack.translatesAutoresizingMaskIntoConstraints = false
        sourceTextStack.orientation = .vertical
        sourceTextStack.alignment = .leading
        sourceTextStack.spacing = 2

        originalSectionLabel.translatesAutoresizingMaskIntoConstraints = false
        originalSectionLabel.font = .systemFont(ofSize: 13, weight: .semibold)

        sourcePreviewLabel.translatesAutoresizingMaskIntoConstraints = false
        sourcePreviewLabel.font = .systemFont(ofSize: 13, weight: .regular)
        sourcePreviewLabel.maximumNumberOfLines = 2
        sourcePreviewLabel.lineBreakMode = .byTruncatingTail

        configureIconButton(originalCopyButton, symbolName: "doc.on.doc", action: #selector(copyOriginalPressed))

        sourceTextStack.addArrangedSubview(originalSectionLabel)
        sourceTextStack.addArrangedSubview(sourcePreviewLabel)
        sourceRow.addSubview(sourceIconView)
        sourceRow.addSubview(sourceTextStack)
        sourceRow.addSubview(originalCopyButton)

        NSLayoutConstraint.activate([
            sourceIconView.leadingAnchor.constraint(equalTo: sourceRow.leadingAnchor, constant: 2),
            sourceIconView.topAnchor.constraint(equalTo: sourceRow.topAnchor, constant: 8),
            sourceIconView.widthAnchor.constraint(equalToConstant: 14),
            sourceIconView.heightAnchor.constraint(equalToConstant: 14),

            originalCopyButton.trailingAnchor.constraint(equalTo: sourceRow.trailingAnchor, constant: -1),
            originalCopyButton.topAnchor.constraint(equalTo: sourceRow.topAnchor, constant: 6),
            originalCopyButton.widthAnchor.constraint(equalToConstant: 22),
            originalCopyButton.heightAnchor.constraint(equalToConstant: 22),

            sourceTextStack.leadingAnchor.constraint(equalTo: sourceIconView.trailingAnchor, constant: 10),
            sourceTextStack.trailingAnchor.constraint(equalTo: originalCopyButton.leadingAnchor, constant: -12),
            sourceTextStack.topAnchor.constraint(equalTo: sourceRow.topAnchor, constant: 6),
            sourceTextStack.bottomAnchor.constraint(equalTo: sourceRow.bottomAnchor, constant: -6)
        ])
    }

    private func configureResultSection() {
        resultContainer.translatesAutoresizingMaskIntoConstraints = false
        resultContainer.wantsLayer = true
        resultContainer.layer?.cornerRadius = 14
        resultContainer.layer?.masksToBounds = true
        resultContainer.layer?.borderWidth = 1

        resultHeader.translatesAutoresizingMaskIntoConstraints = false
        resultHeaderSeparator.translatesAutoresizingMaskIntoConstraints = false
        resultHeaderSeparator.wantsLayer = true

        resultIconView.translatesAutoresizingMaskIntoConstraints = false
        resultIconView.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "Result")
        resultIconView.imageScaling = .scaleProportionallyDown

        resultSectionLabel.translatesAutoresizingMaskIntoConstraints = false
        resultSectionLabel.font = .systemFont(ofSize: 14, weight: .semibold)

        resultTitleStack.translatesAutoresizingMaskIntoConstraints = false
        resultTitleStack.orientation = .horizontal
        resultTitleStack.alignment = .centerY
        resultTitleStack.spacing = 6
        resultTitleStack.addArrangedSubview(resultIconView)
        resultTitleStack.addArrangedSubview(resultSectionLabel)

        resultStatusBadge.translatesAutoresizingMaskIntoConstraints = false
        resultStatusBadge.wantsLayer = true
        resultStatusBadge.layer?.cornerRadius = 8
        resultStatusBadge.layer?.masksToBounds = true
        resultStatusBadge.layer?.borderWidth = 1

        resultStatusLabel.translatesAutoresizingMaskIntoConstraints = false
        resultStatusLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        resultStatusBadge.addSubview(resultStatusLabel)

        configureIconButton(resultCopyButton, symbolName: "doc.on.doc", action: #selector(copyResultPressed))

        resultContainer.addSubview(resultHeader)
        resultHeader.addSubview(resultTitleStack)
        resultHeader.addSubview(resultStatusBadge)
        resultHeader.addSubview(resultCopyButton)
        resultHeader.addSubview(resultHeaderSeparator)
        resultContainer.addSubview(resultScrollView)

        NSLayoutConstraint.activate([
            resultHeader.leadingAnchor.constraint(equalTo: resultContainer.leadingAnchor),
            resultHeader.trailingAnchor.constraint(equalTo: resultContainer.trailingAnchor),
            resultHeader.topAnchor.constraint(equalTo: resultContainer.topAnchor),
            resultHeader.heightAnchor.constraint(equalToConstant: 42),

            resultTitleStack.leadingAnchor.constraint(equalTo: resultHeader.leadingAnchor, constant: 14),
            resultTitleStack.centerYAnchor.constraint(equalTo: resultHeader.centerYAnchor),
            resultIconView.widthAnchor.constraint(equalToConstant: 14),
            resultIconView.heightAnchor.constraint(equalToConstant: 14),

            resultStatusBadge.leadingAnchor.constraint(equalTo: resultTitleStack.trailingAnchor, constant: 8),
            resultStatusBadge.centerYAnchor.constraint(equalTo: resultHeader.centerYAnchor),

            resultStatusLabel.leadingAnchor.constraint(equalTo: resultStatusBadge.leadingAnchor, constant: 8),
            resultStatusLabel.trailingAnchor.constraint(equalTo: resultStatusBadge.trailingAnchor, constant: -8),
            resultStatusLabel.topAnchor.constraint(equalTo: resultStatusBadge.topAnchor, constant: 3),
            resultStatusLabel.bottomAnchor.constraint(equalTo: resultStatusBadge.bottomAnchor, constant: -3),

            resultCopyButton.trailingAnchor.constraint(equalTo: resultHeader.trailingAnchor, constant: -10),
            resultCopyButton.centerYAnchor.constraint(equalTo: resultHeader.centerYAnchor),
            resultCopyButton.widthAnchor.constraint(equalToConstant: 22),
            resultCopyButton.heightAnchor.constraint(equalToConstant: 22),

            resultHeaderSeparator.leadingAnchor.constraint(equalTo: resultHeader.leadingAnchor),
            resultHeaderSeparator.trailingAnchor.constraint(equalTo: resultHeader.trailingAnchor),
            resultHeaderSeparator.bottomAnchor.constraint(equalTo: resultHeader.bottomAnchor),
            resultHeaderSeparator.heightAnchor.constraint(equalToConstant: 1),

            resultScrollView.leadingAnchor.constraint(equalTo: resultContainer.leadingAnchor, constant: 12),
            resultScrollView.trailingAnchor.constraint(equalTo: resultContainer.trailingAnchor, constant: -12),
            resultScrollView.topAnchor.constraint(equalTo: resultHeader.bottomAnchor, constant: 8),
            resultScrollView.bottomAnchor.constraint(equalTo: resultContainer.bottomAnchor, constant: -12)
        ])
    }

    private func configureFooter() {
        footerRow.translatesAutoresizingMaskIntoConstraints = false

        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        hintLabel.font = .systemFont(ofSize: 11.5, weight: .medium)
        hintLabel.lineBreakMode = .byTruncatingTail
        hintLabel.maximumNumberOfLines = 1

        configureFooterButton(retryButton, action: #selector(retryPressed))
        configureFooterButton(insertButton, action: #selector(insertPressed))

        let actionStack = NSStackView(views: [retryButton, insertButton])
        actionStack.translatesAutoresizingMaskIntoConstraints = false
        actionStack.orientation = .horizontal
        actionStack.alignment = .centerY
        actionStack.spacing = 10

        footerRow.addSubview(hintLabel)
        footerRow.addSubview(actionStack)

        NSLayoutConstraint.activate([
            actionStack.trailingAnchor.constraint(equalTo: footerRow.trailingAnchor),
            actionStack.centerYAnchor.constraint(equalTo: footerRow.centerYAnchor),

            hintLabel.leadingAnchor.constraint(equalTo: footerRow.leadingAnchor),
            hintLabel.trailingAnchor.constraint(lessThanOrEqualTo: actionStack.leadingAnchor, constant: -10),
            hintLabel.centerYAnchor.constraint(equalTo: footerRow.centerYAnchor),
            footerRow.heightAnchor.constraint(equalToConstant: 30)
        ])
    }

    private func updateResultTextLayout() {
        guard let textContainer = resultTextView.textContainer else { return }

        let contentSize = resultScrollView.contentSize
        let currentText = resultTextView.string
        guard contentSize != lastLayoutContentSize || currentText != lastLayoutText else {
            return
        }
        lastLayoutContentSize = contentSize
        lastLayoutText = currentText

        let textWidth = max(0, contentSize.width - resultTextView.textContainerInset.width * 2)
        textContainer.containerSize = NSSize(width: textWidth, height: .greatestFiniteMagnitude)
        textContainer.widthTracksTextView = true
        resultTextView.maxSize = NSSize(width: contentSize.width, height: .greatestFiniteMagnitude)

        guard let layoutManager = resultTextView.layoutManager else { return }
        let usedRect = layoutManager.usedRect(for: textContainer)
        let height = max(contentSize.height, usedRect.height + resultTextView.textContainerInset.height * 2)
        resultTextView.frame = NSRect(x: 0, y: 0, width: max(contentSize.width, 1), height: height)
    }

    @objc
    private func copyOriginalPressed() {
        onOriginalCopyRequested?()
    }

    @objc
    private func copyResultPressed() {
        onResultCopyRequested?()
    }

    @objc
    private func retryPressed() {
        onRetryRequested?()
    }

    @objc
    private func insertPressed() {
        onInsertRequested?()
    }

    @objc
    private func closePressed() {
        onDismissRequested?()
    }
}
